defmodule Aesir.ZoneServer.Mmo.Combat.DamageApplication do
  @moduledoc """
  Delivers already-calculated damage (and heals) to the owning unit session.

  The shared tail of every attack path: runs the hit through the pre-damage
  status absorption hook, decides the damage the target returns to the
  attacker, routes the final damage to the target's session by unit type, runs
  the victim's post-damage hook, and broadcasts combat packets to nearby
  players. Keeps the attack paths free of concrete
  session-module knowledge.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageDisplay
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Devotion
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.MagicMirror
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Resource
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Counter Instinct, the skill a final weapon stage counter is dealt as.
  @counter_skill_id 390

  @doc """
  Resolves pre-delivery equipment and status damage modifiers for one hit.

  Skill magic damage is reduced by the target's equipment first, then the
  target's damage statuses run in their fixed stage order. On siege ground,
  eligibility precedes mutable hooks and absorption precedes the map rate.
  Devotion then forwards a skill hit's settled amount even when it is zero;
  a normal swing forwards only positive damage. Raw costs
  and status ticks do not acquire an attack's map rate.

  Attack paths that render damage must call this before constructing their
  packet, then pass the returned hit information to `apply_unit_damage/6`.
  Preparation records completion and, on ground, the distinct equipment
  pre-status basis and settled status-return basis. It also decides the damage
  the target returns to the attacker (Reflect Shield, melee-return equipment)
  and schedules it from the target's session, as the hit is calculated. This keeps visible damage
  and HP loss identical without consuming modifiers such as Lex Aeterna twice.

  A valid Devotion link delivers the devotee's settled damage to the Crusader
  with `redirected: true`, bypassing the Crusader's own statuses, map rates and
  return damage, and returns `0` for the devotee with `devotion_rerouted?: true`
  in the hit information, since the hit still connected. A stale link is torn down and
  the hit lands normally. Pre-renewal Gloria Domini (skill 367) and Gravitation
  Field (skill 484) are never rerouted: they strike the devotee directly.
  Reflected hits and self-damage are never rerouted.

  A spell, which its target may reflect, is prepared with
  `prepare_reflectable/6` instead.
  """
  @spec prepare_unit_damage(
          :player | :mob | :homunculus | :skill_unit,
          integer(),
          integer(),
          map(),
          integer() | Ref.t() | nil
        ) :: {integer(), map()}
  def prepare_unit_damage(
        :mob,
        target_id,
        damage,
        %{infinite_defense: _} = hit_info,
        attacker_id
      ),
      do: settle_infinite_defense(target_id, damage, hit_info, attacker_id)

  def prepare_unit_damage(target_type, target_id, damage, hit_info, attacker_id) do
    case ground_target(target_type, target_id, hit_info) do
      {:ok, target} ->
        prepare_ground_damage(target_type, target_id, damage, hit_info, attacker_id, target)

      :not_ground ->
        prepare_ordinary_damage(target_type, target_id, damage, hit_info, attacker_id)
    end
  end

  @doc """
  Prepares one spell on the target it was aimed at, like `prepare_unit_damage/5`,
  deciding on the way whether the target reflects it.

  The spell first takes everything on its target: equipment magic reduction,
  damage statuses and the siege rate. `on_settled` runs once with what is left,
  before the target can reflect or catch it. Only an amount above zero can be
  reflected; Magic Rod and Devotion then see a spell that was not.

    * `{:deliver, damage, hit_info}` - the spell stays on its target. A target
      with full magic immunity gets 0 damage and `immune?: true`: the spell shows
      as a miss and is never delivered.
    * `{:reflect, kind, damage, hit_info}` - what the target's defenses left
      goes back to the caster. Equipment takes priority over Magic Mirror,
      then Kaite can spend a charge. `hit_info` no longer names the
      original pair and comes from its new caster itself, a placed field's hit
      included; `prepare_reflected/4` finishes it.

  Only a hit coming from its caster itself meets the equipment and the immune
  miss. `hit_info` carries the caster's combatant in its `:proc`, and
  `reflectable?: false` for a hit nothing may reflect.
  """
  @spec prepare_reflectable(
          Unit.unit_type(),
          integer(),
          non_neg_integer(),
          map(),
          Ref.t(),
          on_settled :: (non_neg_integer() -> term())
        ) ::
          {:deliver, non_neg_integer(), map()}
          | {:reflect, kind :: :equipment | :magic_mirror | :kaite, non_neg_integer(), map()}
  def prepare_reflectable(target_type, target_id, damage, hit_info, attacker, on_settled) do
    {settled, finish} = settle_spell(target_type, target_id, damage, hit_info, attacker)
    on_settled.(settled)

    case resolve_reflection(target_type, target_id, settled, hit_info) do
      {:reflect, kind} ->
        {:reflect, kind, settled, reflected(hit_info)}

      :miss ->
        {:deliver, 0, Map.put(hit_info, :immune?, true)}

      :hit ->
        {damage, prepared_hit} = finish.()
        {:deliver, damage, prepared_hit}
    end
  end

  defp settle_spell(target_type, target_id, damage, hit_info, attacker) do
    case ground_target(target_type, target_id, hit_info) do
      {:ok, target} ->
        {settled, settled_hit} =
          settle_ground_damage(target_type, target_id, damage, hit_info, attacker, target)

        {settled,
         fn -> finish_ground_damage(target_type, target_id, settled, settled_hit, attacker) end}

      :not_ground ->
        {raw, settled, settled_hit} =
          settle_ordinary_damage(target_type, target_id, damage, hit_info, attacker)

        {settled,
         fn ->
           finish_ordinary_damage(target_type, target_id, {raw, settled}, settled_hit, attacker)
         end}
    end
  end

  defp resolve_reflection(type, id, settled, hit_info) do
    hit = Map.put(hit_info, :damage, settled)

    cond do
      settled == 0 -> resolve_equipment(type, id, hit)
      hit[:reflected] -> :hit
      hit[:reflectable?] == false -> :hit
      StatusStorage.has_status?(type, id, :sc_deadly_defeasance) -> :hit
      StatusStorage.has_status?(type, id, :sc_kyomu) -> resolve_status(type, id, hit)
      true -> resolve_mirrors(type, id, hit)
    end
  end

  defp resolve_mirrors(type, id, hit) do
    case resolve_equipment(type, id, hit) do
      :reflect ->
        {:reflect, :equipment}

      :miss ->
        :miss

      :hit ->
        if MagicMirror.reflect?(type, id),
          do: {:reflect, :magic_mirror},
          else: resolve_status(type, id, hit)
    end
  end

  # Only a spell coming from its caster itself can be reflected by equipment or
  # shown as a miss on an immune target; a placed field's hit does neither.
  defp resolve_equipment(target_type, target_id, %{from_caster?: true} = hit_info) do
    case target_snapshot(target_type, target_id) do
      {:ok, {module, state, _pid}} ->
        state |> module.to_combatant() |> MagicDefense.resolve(hit_info)

      _gone ->
        :hit
    end
  end

  defp resolve_equipment(_target_type, _target_id, _hit_info), do: :hit

  defp resolve_status(target_type, target_id, %{proc: %{attacker: caster}} = hit_info) do
    case StatusInterpreter.reflect_magic(target_type, target_id, caster, hit_info) do
      :reflect -> {:reflect, :kaite}
      :continue -> :hit
    end
  end

  defp reflected(hit_info),
    do:
      hit_info
      |> Map.drop([:proc, :defer_devotion?])
      |> Map.merge(%{reflected: true, from_caster?: true})

  @doc """
  Prepares a reflected spell for the caster it returns to. Its amount is already
  final, so the caster's magic reduction, damage statuses and siege rate never
  touch it; only the caster's Magic Rod can still catch it.
  """
  @spec prepare_reflected(Unit.unit_type(), integer(), non_neg_integer(), map()) ::
          {non_neg_integer(), map()}
  def prepare_reflected(caster_type, caster_id, damage, hit_info) do
    intercept_magic(
      caster_type,
      caster_id,
      damage,
      Map.put(hit_info, :pre_delivery_prepared?, true)
    )
  end

  # A hit flagged `bypass_reductions` (pre-renewal Gravitation Field and Gloria
  # Domini) keeps its full amount: no magic reduction, no absorbing status.
  defp prepare_ordinary_damage(
         target_type,
         target_id,
         damage,
         %{bypass_reductions: true} = hit_info,
         attacker_id
       ) do
    on_settled(hit_info, damage)
    return_damage(target_type, target_id, {damage, damage}, hit_info, attacker_id)

    case reroute_to_crusader(target_type, target_id, damage, hit_info, attacker_id) do
      {:rerouted, _delivery} -> {0, forwarded(hit_info, damage)}
      kept -> {damage, hit_info |> kept_hit(kept) |> Map.put(:pre_delivery_prepared?, true)}
    end
  end

  defp prepare_ordinary_damage(target_type, target_id, damage, hit_info, attacker_id) do
    {raw, settled, hit_info} =
      settle_ordinary_damage(target_type, target_id, damage, hit_info, attacker_id)

    finish_ordinary_damage(target_type, target_id, {raw, settled}, hit_info, attacker_id)
  end

  defp settle_ordinary_damage(target_type, target_id, damage, hit_info, attacker_id) do
    raw = reduce_magic_damage(damage, target_type, target_id, hit_info)
    {settled, hit_info} = absorb_unit_damage(raw, target_type, target_id, hit_info, attacker_id)
    {raw, settled, hit_info}
  end

  defp finish_ordinary_damage(target_type, target_id, {raw, settled}, hit_info, attacker_id) do
    {settled, hit_info} = intercept_magic(target_type, target_id, settled, hit_info)
    weapon = final_weapon_hit(settled, target_type, target_id, hit_info, attacker_id)
    settled = settle_misc_part(weapon, target_type, target_id, hit_info, attacker_id, nil)
    on_settled(hit_info, settled)
    return_damage(target_type, target_id, {raw, settled}, hit_info, attacker_id)

    case reroute_to_crusader(target_type, target_id, settled, hit_info, attacker_id) do
      {:rerouted, _delivery} -> {0, forwarded(hit_info, settled)}
      kept -> {settled, hit_info |> kept_hit(kept) |> Map.put(:pre_delivery_prepared?, true)}
    end
  end

  @doc """
  The equipment vanish step of a hit, carried as `:on_settled` in its hit info:
  rolls the attacker's HP and SP vanish once more than 1 damage was left of it.
  """
  @spec roll_vanish(Combatant.t(), Combatant.t(), pid(), BattleFlags.flag()) ::
          (non_neg_integer() -> :ok)
  def roll_vanish(attacker, target, target_pid, attack_flag) do
    fn settled ->
      if settled > 1,
        do: EquipVanish.after_hit(attacker, target, target_pid, attack_flag),
        else: :ok
    end
  end

  # The attack path's `:on_settled` runs once with what the target's statuses and
  # the siege rate left of the hit, before Devotion can take it.
  defp on_settled(%{on_settled: fun}, settled), do: fun.(settled)
  defp on_settled(_hit_info, _settled), do: :ok

  @doc """
  Marks a hit `forwarded` to the Crusader: the devotee takes nothing, but the
  hit still connected, so its additional effects apply to the devotee as if
  the damage had landed. The forwarded amount is kept for the counter stage of
  an immediate hit.
  """
  @spec forwarded(map(), non_neg_integer()) :: map()
  def forwarded(hit_info, forwarded) do
    hit_info
    |> Map.merge(%{
      pre_delivery_prepared?: true,
      devotion_rerouted?: true,
      devotion_damage: forwarded
    })
    |> drop_immediate_coma()
  end

  # An immediate hit never strikes the devotee at all, so only the Crusader
  # rolls coma; a delayed hit still lands on the devotee for nothing and keeps
  # the devotee's own decision.
  defp drop_immediate_coma(%{proc: %{immediate?: true}} = hit_info),
    do: Map.put(hit_info, :coma?, false)

  defp drop_immediate_coma(hit_info), do: hit_info

  # A `bypass_reductions` hit skips every absorbing status and magic
  # reduction, but its target is still validated and the siege rate applies.
  # Its returns, like any misc hit's, start from the rated damage.
  defp prepare_ground_damage(
         target_type,
         target_id,
         damage,
         %{bypass_reductions: true} = hit_info,
         attacker,
         target
       ) do
    case Rules.validate_target(resolve_attacker(attacker), target, hit_info) do
      :ok ->
        rate = Rules.damage_rate(hit_info)
        settled = Rules.apply_rate(damage, rate, hit_info)

        prepared_hit =
          Map.merge(hit_info, %{
            pre_delivery_prepared?: true,
            ground_damage_rate: rate,
            equipment_return_basis: settled
          })

        finish_ground_hit(target_type, target_id, settled, prepared_hit, attacker)

      {:error, reason} ->
        {0, Map.merge(hit_info, %{pre_delivery_prepared?: true, settlement_error: reason})}
    end
  end

  defp prepare_ground_damage(
         target_type,
         target_id,
         damage,
         hit_info,
         attacker,
         target
       ) do
    {settled, prepared_hit} =
      settle_ground_damage(target_type, target_id, damage, hit_info, attacker, target)

    finish_ground_damage(target_type, target_id, settled, prepared_hit, attacker)
  end

  defp settle_ground_damage(target_type, target_id, damage, hit_info, attacker, target) do
    {absorbed, prepared_hit} =
      absorb_ground_hit(target_type, target_id, damage, hit_info, attacker, target)

    {Rules.apply_rate(absorbed, Rules.damage_rate(hit_info), hit_info), prepared_hit}
  end

  defp finish_ground_damage(target_type, target_id, settled, hit_info, attacker) do
    {settled, prepared_hit} =
      if Map.has_key?(hit_info, :settlement_error),
        do: {settled, hit_info},
        else: intercept_magic(target_type, target_id, settled, hit_info)

    settled =
      settled
      |> final_weapon_hit(target_type, target_id, prepared_hit, attacker)
      |> settle_misc_part(
        target_type,
        target_id,
        prepared_hit,
        attacker,
        Rules.damage_rate(hit_info)
      )

    prepared_hit = misc_return_basis(prepared_hit, settled)
    finish_ground_hit(target_type, target_id, settled, prepared_hit, attacker)
  end

  # A misc hit's equipment return starts from the rated damage; a weapon
  # hit's from the damage before the rate.
  defp misc_return_basis(%{dmg_type: :misc, equipment_return_basis: _} = hit_info, settled),
    do: %{hit_info | equipment_return_basis: settled}

  defp misc_return_basis(hit_info, _settled), do: hit_info

  defp absorb_ground_swing(target_type, target_id, swing, hit_info, attacker, target) do
    case Rules.validate_target(resolve_attacker(attacker), target, hit_info) do
      :ok ->
        rate = Rules.damage_rate(hit_info)

        absorb_swing(swing, target_type, target_id, hit_info, attacker, rate)
        |> after_swing_step(fn {settled, hit_info} ->
          {settled,
           Map.merge(hit_info, %{
             pre_delivery_prepared?: true,
             ground_damage_rate: rate,
             equipment_return_basis: swing.raw_total
           })}
        end)

      {:error, reason} ->
        {settle_components(swing, 0),
         Map.merge(hit_info, %{pre_delivery_prepared?: true, settlement_error: reason})}
    end
  end

  defp absorb_ground_hit(target_type, target_id, damage, hit_info, attacker, target) do
    case Rules.validate_target(resolve_attacker(attacker), target, hit_info) do
      :ok ->
        equipment_basis = reduce_magic_damage(damage, target_type, target_id, hit_info)

        {absorbed, hit_info} =
          absorb_unit_damage(equipment_basis, target_type, target_id, hit_info, attacker)

        {absorbed,
         Map.merge(hit_info, %{
           pre_delivery_prepared?: true,
           ground_damage_rate: Rules.damage_rate(hit_info),
           equipment_return_basis: equipment_basis
         })}

      {:error, reason} ->
        {0,
         Map.merge(hit_info, %{
           pre_delivery_prepared?: true,
           settlement_error: reason
         })}
    end
  end

  defp finish_ground_hit(target_type, target_id, settled, hit_info, attacker) do
    on_settled(hit_info, settled)
    prepared_hit = Map.put(hit_info, :status_return_basis, settled)
    raw = Map.get(hit_info, :equipment_return_basis, settled)
    return_damage(target_type, target_id, {raw, settled}, prepared_hit, attacker)

    case reroute_to_crusader(target_type, target_id, settled, prepared_hit, attacker) do
      {:rerouted, _delivery} -> {0, forwarded(prepared_hit, settled)}
      kept -> {settled, kept_hit(prepared_hit, kept)}
    end
  end

  defp intercept_magic(target_type, target_id, damage, hit_info) do
    case StatusInterpreter.intercept_magic(target_type, target_id, hit_info) do
      :miss -> {0, Map.put(hit_info, :magic_rod_miss?, true)}
      :continue -> {damage, hit_info}
    end
  end

  defp reduce_magic_damage(damage, target_type, target_id, hit_info) do
    if Map.get(hit_info, :dmg_type) == :magic and is_integer(Map.get(hit_info, :skill_id)),
      do: MagicDefense.reduce(damage, target_type, target_id),
      else: damage
  end

  @doc """
  Marks `hit_info` as an infinite-defense weapon contact when the calculated
  `result` is one (`DamageCalculator.damage_result/0` `:plant`).

  A marked hit on a monster skips the damage arithmetic statuses, the
  attacker's damage statuses, the siege map rate and every damage return: only
  the blocking statuses run, against a single point of damage, and any of them
  leaving nothing (Kyrie Eleison absorbing the point included) makes the whole
  contact deal nothing. Only Safety Wall, Pneuma and Basilica make it a block.
  A contact on the Emperium on siege ground must also be a valid siege attack.
  """
  @spec mark_infinite_defense(map(), map()) :: map()
  def mark_infinite_defense(hit_info, %{plant: plant}),
    do: Map.put(hit_info, :infinite_defense, plant)

  def mark_infinite_defense(hit_info, _result), do: hit_info

  defp settle_infinite_defense(target_id, damage, hit_info, attacker) do
    blocker_hit = Map.put(hit_info, :attacker, absorb_attacker(attacker))

    {damage, hit_info} =
      case StatusInterpreter.block_hit(:mob, target_id, blocker_hit) do
        {0, :block} -> {0, Map.put(hit_info, :blocked?, true)}
        {0, {:evaded, reserved}} -> {0, evaded(:mob, target_id, reserved, hit_info, hit_info)}
        {0, _stopped} -> {0, hit_info}
        {_point, :hit} -> {damage, hit_info}
      end

    {damage, hit_info} = emperium_siege_check(target_id, damage, hit_info, attacker)
    on_settled(hit_info, damage)
    {damage, Map.put(hit_info, :pre_delivery_prepared?, true)}
  end

  defp emperium_siege_check(
         target_id,
         damage,
         %{infinite_defense: :emperium} = hit_info,
         attacker
       )
       when damage > 0 do
    with {:ok, target} <- ground_target(:mob, target_id, hit_info),
         {:error, reason} <- Rules.validate_target(resolve_attacker(attacker), target, hit_info) do
      {0, Map.put(hit_info, :settlement_error, reason)}
    else
      _valid_or_off_ground -> {damage, hit_info}
    end
  end

  defp emperium_siege_check(_target_id, damage, hit_info, _attacker), do: {damage, hit_info}

  @typedoc "Settled damage, either already delivered or waiting to be released at impact."
  @type swing_result ::
          {HandedAttack.t(),
           delivery_result()
           | {:in_flight, DelayedHit.Impact.t(),
              (struct() -> {HandedAttack.t(), delivery_result()})}}

  @typedoc "A hand was evaded; the swing is waiting for that hand's block turn."
  @type suspended_swing ::
          {:suspended, pid(), reference(),
           (-> swing_result() | suspended_swing() | :target_unavailable)}

  @doc """
  Continues an ordinary swing once, in its attacker's session. Monitor the holder pid
  and resume on its DOWN or its `{:combat, {:swing_resume, token}}`, whichever is
  handled first. The off-hand retains its calculated damage but reads current statuses;
  if evaded too, it returns a second suspension before settlement and delivery.
  A missing, replaced or dead holder returns `:target_unavailable` instead of delivering.
  """
  @spec resume_swing(suspended_swing()) ::
          swing_result() | suspended_swing() | :target_unavailable
  def resume_swing({:suspended, _holder, _token, resume}), do: resume.()

  @doc """
  Settles and delivers one already-calculated ordinary weapon swing.

  The target's damage statuses run once per hand, right hand first, and on
  siege ground each hand then receives its own map rate and minimum. Devotion
  then forwards the settled sum when it is above zero. A `:race_vanish` in the
  hit info (`EquipVanish.normal_attack_override/3`) first replaces a settled sum
  above zero, uncut by the statuses and the rate; as SP damage it takes the
  target's SP and nothing else, though Devotion still forwards it as HP damage.
  The returned swing
  retains its raw total, its settled components sum to the one
  delivered HP mutation (zero for a devotee), and `stages` holds the hit's
  `EquipProcDispatch.hit_event/2` (nil for a swing that dealt nothing raw).
  """
  @spec apply_weapon_swing(
          :player | :mob | :homunculus | :skill_unit,
          pid(),
          integer(),
          HandedAttack.t(),
          map(),
          integer() | Ref.t() | nil
        ) :: swing_result() | suspended_swing()
  def apply_weapon_swing(
        target_type,
        target_pid,
        target_id,
        %HandedAttack{raw_total: raw_total} = swing,
        hit_info,
        attacker
      )
      when raw_total > 0 do
    hit_info = Map.put(hit_info, :components, component_metadata(swing))
    settle_weapon_swing(target_type, target_pid, target_id, swing, hit_info, attacker)
  end

  def apply_weapon_swing(
        target_type,
        target_pid,
        target_id,
        %HandedAttack{} = swing,
        hit_info,
        attacker
      ) do
    {settle_components(swing, 0),
     swing_coma(target_type, target_pid, target_id, hit_info, attacker)}
  end

  # A swing that dealt nothing raw is a miss, which still lands its coma.
  defp swing_coma(target_type, target_pid, target_id, %{coma?: true} = hit_info, attacker) do
    coma_hit =
      hit_info
      |> Map.delete(:proc)
      |> Map.put(:pre_delivery_prepared?, true)

    apply_unit_damage(target_type, target_pid, target_id, 0, coma_hit, attacker)
  end

  defp swing_coma(_target_type, _target_pid, _target_id, _hit_info, _attacker), do: :ok

  @doc """
  Rolls and delivers the equipment coma of an attack that reaches `target`
  without dealing anything (a miss, a perfect dodge), sourced
  as `source`. The coma leaves the target at 1 HP and 1 SP and is active
  damage, but the miss schedules no attacked event and no equipment procs.
  Returns whether the coma triggered.
  """
  @spec apply_missed_coma(Combatant.t(), Combatant.t(), pid(), integer() | Ref.t()) ::
          boolean()
  def apply_missed_coma(attacker, %Combatant{unit_type: target_type} = target, target_pid, source)
      when target_type in [:player, :mob, :homunculus] do
    coma? = EquipComa.trigger?(attacker, target)

    if coma? do
      coma_hit = %{coma?: true, div: 1, pre_delivery_prepared?: true}
      apply_unit_damage(target_type, target_pid, target.unit_id, 0, coma_hit, source)
    end

    coma?
  end

  def apply_missed_coma(_attacker, _target, _target_pid, _source), do: false

  defp settle_weapon_swing(
         :mob,
         target_pid,
         target_id,
         swing,
         %{infinite_defense: _} = hit_info,
         attacker
       ) do
    {damage, prepared_hit} =
      settle_infinite_defense(target_id, swing.raw_total, hit_info, attacker)

    settled = swing |> settle_components(damage) |> apply_race_vanish(prepared_hit)

    release_swing(
      settled,
      :mob,
      target_pid,
      target_id,
      component_total(settled),
      prepared_hit,
      attacker
    )
  end

  defp settle_weapon_swing(target_type, target_pid, target_id, swing, hit_info, attacker) do
    case ground_target(target_type, target_id, hit_info) do
      {:ok, target} ->
        absorb_ground_swing(target_type, target_id, swing, hit_info, attacker, target)
        |> after_swing_step(
          &deliver_settled_swing(&1, target_type, target_pid, target_id, swing, attacker)
        )

      :not_ground ->
        absorb_swing(swing, target_type, target_id, hit_info, attacker, nil)
        |> after_swing_step(
          &deliver_settled_swing(&1, target_type, target_pid, target_id, swing, attacker)
        )
    end
  end

  # The race-gated vanish replaces the swing here: after everything that reads
  # the settled damage, before Devotion takes what is left of it.
  defp deliver_settled_swing(
         {settled, hit_info},
         target_type,
         target_pid,
         target_id,
         swing,
         attacker
       ) do
    settled = final_weapon_swing(settled, target_type, target_id, hit_info, attacker)
    settled_damage = component_total(settled)
    on_settled(hit_info, settled_damage)

    return_damage(
      target_type,
      target_id,
      {swing.raw_total, settled_damage},
      hit_info,
      attacker
    )

    settled = apply_race_vanish(settled, hit_info)
    final_damage = component_total(settled)
    prepared_hit = prepared_swing_hit(hit_info, final_damage)

    case reroute_to_crusader(target_type, target_id, final_damage, prepared_hit, attacker) do
      {:rerouted, delivery}
      when not is_map_key(hit_info, :swing_impact) and
             not is_map_key(hit_info, :ground_damage_rate) ->
        rerouted_hit = forwarded(prepared_hit, final_damage)
        unless settled.sp_damage?, do: dispatch_swing_procs(delivery, rerouted_hit, 0)
        {with_stages(forwarded_swing(settled), rerouted_hit, 0), delivery}

      {:rerouted, _delivery} ->
        release_swing(
          forwarded_swing(settled),
          target_type,
          target_pid,
          target_id,
          0,
          forwarded(prepared_hit, final_damage),
          attacker
        )

      _kept ->
        release_swing(
          settled,
          target_type,
          target_pid,
          target_id,
          final_damage,
          prepared_hit,
          attacker
        )
    end
  end

  defp prepared_swing_hit(%{ground_damage_rate: _rate} = hit_info, damage),
    do: Map.merge(hit_info, %{pre_delivery_prepared?: true, status_return_basis: damage})

  defp prepared_swing_hit(hit_info, _damage),
    do: Map.put(hit_info, :pre_delivery_prepared?, true)

  # A swing its target's defenses left nothing of is not replaced.
  defp apply_race_vanish(settled, %{race_vanish: {resource, amount}}) do
    if component_total(settled) > 0 do
      %{
        settled
        | primary: %{settled.primary | damage: amount},
          secondary: nil,
          sp_damage?: resource == :sp
      }
    else
      settled
    end
  end

  defp apply_race_vanish(settled, _hit_info), do: settled

  defp forwarded_swing(settled) do
    settle_components(%{settled | forwarded_primary: settled.primary.damage}, 0)
  end

  defp release_swing(swing, type, pid, id, damage, %{settlement_error: _} = info, source),
    do: deliver_swing(swing, type, pid, id, damage, info, source)

  defp release_swing(swing, type, pid, id, damage, %{swing_impact: impact} = info, source) do
    info = Map.delete(info, :swing_impact)

    land = fn live_target ->
      proc =
        EquipProcDispatch.spec(
          info.proc.attacker,
          info.proc.target,
          live_target,
          info.proc.attack_flag
        )

      prepared =
        info |> Map.put(:proc, proc) |> Map.put(:coma?, fresh_coma?(source, type, live_target))

      deliver_swing(swing, type, pid, id, damage, prepared, source)
    end

    {with_stages(swing, info, damage), {:in_flight, impact, land}}
  end

  defp release_swing(swing, type, pid, id, damage, info, source),
    do: deliver_swing(swing, type, pid, id, damage, info, source)

  # SP damage only takes SP: no coma, additional effects or procs. The target's
  # statuses still answer the hit, which took no HP.
  defp deliver_swing(
         %HandedAttack{sp_damage?: true} = swing,
         type,
         _pid,
         id,
         damage,
         info,
         source
       ) do
    Resource.drain_sp({type, id}, damage)
    dispatch_after_damage_taken(type, id, 0, info, source)
    {with_stages(swing, info, damage), :ok}
  end

  defp deliver_swing(swing, type, pid, id, damage, info, source) do
    delivery = apply_unit_damage(type, pid, id, damage, info, source)
    dispatch_swing_procs(delivery, info, damage)
    {with_stages(swing, info, damage), delivery}
  end

  # The settled swing carries its hit's stages for the attack path's on-hit effects.
  defp with_stages(swing, hit_info, damage),
    do: %{swing | stages: EquipProcDispatch.hit_event(hit_info, damage)}

  # A normal swing always resolves in its attacker's own session, so the
  # attacker's procs sent here queue behind the rest of the swing's effects,
  # exactly as if the attack path dispatched them last.
  defp dispatch_swing_procs(delivery, hit_info, damage),
    do: EquipProcDispatch.dispatch_delivered(delivery, hit_info, damage)

  @doc """
  Sends a settled hit's survival notice (`:notify_on_survive`, attached by the
  attack path) to the attacker's session. The target's own damage handler
  calls it only once the hit left the target alive, at the point its
  additional effects belong; the attacker's session applies them itself.
  """
  @spec notify_survival(map()) :: :ok
  def notify_survival(%{notify_on_survive: {pid, module, payload}}),
    do: Skill.notify(pid, module, payload)

  def notify_survival(_metadata), do: :ok

  @doc """
  Tells the monster behind a hit how much of it `tank` took: a player or an
  owned unit with its owner's character id. The target's own damage handler
  calls it once it accepted the hit and before any death it causes, with the
  whole settled `damage`, overkill included. The monster records participation
  in its own session (`MobSession.record_tanked/4`).

  Only a hit dealt without a skill is tanked: a normal attack, except the one
  Devotion forwards to the Crusader, and the two skill hits that lose their
  skill, one Devotion forwards to the Crusader and an instant one that ended a
  link out of range. These two count even when they dealt nothing.
  """
  @spec notify_tanked(
          map(),
          Ref.t() | integer() | nil,
          tank :: {Ref.t(), owner_id :: integer()},
          non_neg_integer()
        ) :: :ok
  def notify_tanked(hit_info, {:mob, mob_id}, {tank, owner_id}, damage) do
    with true <- tanked?(hit_info, damage),
         {:ok, {_module, _state, pid}} <- UnitRegistry.get_unit(:mob, mob_id) do
      MobSession.record_tanked(pid, tank, owner_id, damage)
    else
      _untanked_or_gone -> :ok
    end
  end

  def notify_tanked(_hit_info, _attacker, _tank, _damage), do: :ok

  defp tanked?(%{redirected: true} = hit_info, _damage),
    do: is_integer(Map.get(hit_info, :skill_id))

  defp tanked?(%{link_ended?: true}, _damage), do: true
  defp tanked?(%{basic_attack?: true}, damage), do: damage > 0
  defp tanked?(_hit_info, _damage), do: false

  @doc """
  Applies damage to a living unit's session.

  Callers without a packet may pass an ordinary hit and the modifier hook runs
  here. Packet-producing paths pass hit information returned by
  `prepare_unit_damage/5`, which prevents applying the same modifier twice.
  """
  @type delivery_result :: :ok | {:error, atom()}

  @spec apply_unit_damage(
          :player | :mob | :homunculus | :skill_unit,
          pid(),
          integer(),
          integer(),
          map(),
          integer() | Ref.t() | nil
        ) :: delivery_result()
  def apply_unit_damage(target_type, target_pid, target_id, damage, hit_info, attacker) do
    {final_damage, hit_info} =
      prepare_delivery(target_type, target_id, damage, hit_info, attacker)

    hit_info =
      hit_info
      |> stamp_landing(target_type)
      |> stamp_killing_hit(final_damage, target_type, target_id)
      |> attach_proc_event(final_damage)
      |> capture_damage_broken(target_type, target_id)
      |> stamp_walk_delay(final_damage, target_type, target_id)

    delivery =
      deliver_unit_damage(target_type, target_pid, target_id, final_damage, hit_info, attacker)

    after_damage_taken(delivery, target_type, target_id, final_damage, hit_info, attacker)
    delivery
  end

  # A delayed hit does not land on an invincible player, which its session checks
  # when the hit arrives (`HealthHandler`); one dealt at once does.
  defp stamp_landing(hit_info, :player),
    do: if(DelayedHit.landing?(), do: Map.put(hit_info, :landing?, true), else: hit_info)

  defp stamp_landing(hit_info, _target_type), do: hit_info

  # When a killing hit was dealt, as a status generation: a revival answering
  # it ends the statuses started before, not the effects the attack starts next.
  defp stamp_killing_hit(%{proc: %{target_hp: hp}} = hit_info, damage, type, id)
       when is_integer(hp) and hp <= damage,
       do: Map.put(hit_info, :dealt_at, StatusStorage.next_generation(type, id))

  defp stamp_killing_hit(hit_info, _damage, _type, _id), do: hit_info

  # The settled hit's equipment-proc event rides to the recipient's own handler
  # as `:proc_event`; the attack path dispatches the attacker's side itself.
  defp attach_proc_event(%{settlement_error: _} = hit_info, _damage),
    do: Map.delete(hit_info, :proc)

  defp attach_proc_event(%{proc: _} = hit_info, damage) do
    event = EquipProcDispatch.hit_event(hit_info, damage)
    hit_info |> Map.delete(:proc) |> Map.put(:proc_event, event)
  end

  defp attach_proc_event(hit_info, _damage), do: hit_info

  # The recipient's damage-broken statuses as the hit is dealt, before the attack
  # path runs its additional effects; see `StatusInterpreter.damage_broken_snapshot/2`.
  defp capture_damage_broken(hit_info, target_type, target_id)
       when target_type in [:player, :mob, :homunculus],
       do:
         Map.put_new_lazy(hit_info, :damage_broken, fn ->
           StatusInterpreter.damage_broken_snapshot(target_type, target_id)
         end)

  defp capture_damage_broken(hit_info, _target_type, _target_id), do: hit_info

  # Whether the hit asks the target's own handler to stop it walking, decided
  # on the settled damage before its HP clamps it, and on the target's endure
  # time as the hit is dealt, before the attack's own effects may set it.
  defp stamp_walk_delay(hit_info, damage, target_type, target_id) do
    walk_delay? =
      DamageShared.walk_delay?(hit_info, damage) and
        not Endure.tick_active?(target_type, target_id)

    Map.put(hit_info, :walk_delay?, walk_delay?)
  end

  @doc "Builds the Homunculus damage message a skill stages for settlement by its owner."
  @spec local_damage_effect(Ref.t(), integer(), map(), Ref.t() | nil) :: tuple()
  def local_damage_effect({:homunculus, world_gid} = target_ref, damage, hit_info, attacker)
      when is_integer(damage) and damage >= 0 do
    if Ref.valid?(target_ref) and (is_nil(attacker) or Ref.valid?(attacker)) do
      {final_damage, hit_info} =
        prepare_delivery(:homunculus, world_gid, damage, hit_info, attacker)

      hit_info =
        hit_info
        |> capture_damage_broken(:homunculus, world_gid)
        |> stamp_walk_delay(final_damage, :homunculus, world_gid)

      {:homunculus, {:apply_damage, world_gid, final_damage, hit_info, attacker}}
    else
      raise ArgumentError, "invalid typed Homunculus damage effect"
    end
  end

  @doc "Builds the Homunculus heal message a skill stages for settlement by its owner."
  @spec local_heal_effect(Ref.t(), heal_amount(), Ref.t() | nil) :: tuple()
  def local_heal_effect({:homunculus, _world_gid} = target_ref, amount, source) do
    if Ref.valid?(target_ref) and (is_nil(source) or Ref.valid?(source)) do
      {:homunculus, {:apply_heal, elem(target_ref, 1), amount, source}}
    else
      raise ArgumentError, "invalid typed Homunculus heal effect"
    end
  end

  @doc """
  Applies damage to a targetable skill-unit cell (e.g. Ice Wall).

  Both `{:ok, cell}` and `{:destroyed, cell}` count as a delivered hit.
  """
  @spec damage_skill_unit(pid(), integer(), integer(), {atom(), integer()} | nil) ::
          :ok | {:error, atom()}
  def damage_skill_unit(manager_pid, target_id, damage, source) do
    case SkillUnitManager.damage_targetable_cell(manager_pid, target_id, damage, source) do
      {:ok, _cell} -> :ok
      {:destroyed, _cell} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Applies signed passive SP drain through the player's session.
  """
  @spec apply_sp_heal(:player, integer(), integer()) :: :ok
  def apply_sp_heal(:player, unit_id, amount) do
    PlayerEvents.notify(unit_id, {:combat, {:restore_sp, amount}})
  end

  @doc "Applies nonlethal percentage HP/SP vanish through the target's owning session."
  @spec apply_vanish(
          Ref.t(),
          pid(),
          non_neg_integer(),
          non_neg_integer(),
          Ref.t()
        ) :: :ok
  def apply_vanish({:player, _id}, target_pid, hp_percent, sp_percent, source) do
    PlayerSession.apply_vanish(target_pid, hp_percent, sp_percent, source)
  end

  def apply_vanish({:mob, _id}, target_pid, hp_percent, _sp_percent, source) do
    MobSession.apply_vanish(target_pid, hp_percent, source)
  end

  def apply_vanish({:homunculus, gid}, owner_pid, hp_percent, sp_percent, source) do
    PlayerSession.vanish_homunculus(owner_pid, gid, hp_percent, sp_percent, source)
  end

  @typedoc """
  A heal as the recipient takes it: an integer is a final amount a unit in
  Frenzy refuses, `{:passive, amount}` one Frenzy does not stop (an HP drain),
  and `{:potion, hp, sp}` a thrown potion's final HP and SP, whose HP Frenzy
  refuses.
  """
  @type heal_amount ::
          non_neg_integer()
          | {:passive, integer()}
          | {:potion, non_neg_integer(), non_neg_integer()}

  @doc """
  Whether a unit refuses an ordinary heal: one in Frenzy takes no HP from it.
  """
  @spec heal_refused?(:player | :mob | :homunculus, integer()) :: boolean()
  def heal_refused?(unit_type, unit_id),
    do: StatusStorage.has_status?(unit_type, unit_id, :sc_berserk)

  @doc """
  Heals a living unit with an amount that is already final; the recipient adds
  no rate of its own (see `heal_amount/0`).

  For `:player` this notifies the player's session; an offline player is a
  silent no-op. For `:mob` this resolves the
  target's session pid via `UnitRegistry` and calls `MobSession.heal/2`; a
  target that no longer exists is a silent no-op.
  """

  @spec apply_heal(
          :player | :mob | :homunculus,
          integer(),
          heal_amount(),
          integer() | Ref.t() | nil
        ) :: :ok
  def apply_heal(:player, unit_id, amount, source_id) do
    PlayerEvents.notify(
      unit_id,
      {:combat, {:apply_heal, amount, source_id}}
    )
  end

  def apply_heal(:mob, unit_id, amount, _source_id) when is_integer(amount) do
    case UnitRegistry.get_unit(:mob, unit_id) do
      {:ok, {_module, _state, pid}} -> MobSession.heal(pid, amount)
      {:error, :not_found} -> :ok
    end
  end

  def apply_heal(:homunculus, unit_id, amount, source) do
    case UnitRegistry.get_unit(:homunculus, unit_id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        GenServer.cast(pid, {:homunculus, {:apply_heal, unit_id, amount, typed_source(source)}})

      {:error, :not_found} ->
        :ok
    end
  end

  @doc """
  Resolves the session module owning units of the given type.
  """
  @spec unit_session(:player | :mob) :: module()
  def unit_session(:mob), do: MobSession
  def unit_session(:player), do: PlayerSession

  @doc """
  Broadcasts a combat packet to players near the target. Works for both
  combatant structs and map-based target stats (both carry position/map_name).
  """
  @spec broadcast_nearby(map(), struct()) :: :ok
  def broadcast_nearby(target, packet) do
    {x, y} = target.position
    packet = DamageDisplay.finalize(packet, Map.get(target, :unit_type))
    Broadcast.to_in_range(target.map_name, x, y, Config.view_range(), packet)
  end

  # Redirects damage aimed at a devoted player to its Crusader. Runs entirely
  # against StatusStorage and the spatial index (no session calls), so the
  # decision is safe inside the attacker's own process. A skill forwards even
  # zero damage; a normal swing needs positive damage. Only non-reflected,
  # non-redirected damage from a distinct attacker is eligible;
  # self-damage (Grand Cross) carries `attacker_id == target_id` and is skipped.
  defp reroute_to_crusader(type, target_id, damage, hit_info, attacker, cell \\ nil)

  defp reroute_to_crusader(
         _type,
         _target_id,
         _damage,
         %{defer_devotion?: true},
         _attacker,
         _cell
       ),
       do: :not_rerouted

  defp reroute_to_crusader(:player, target_id, damage, hit_info, attacker, cell)
       when not is_nil(attacker) do
    if devotion_eligible?(target_id, damage, hit_info, attacker),
      do: dispatch_reroute(target_id, damage, hit_info, attacker, cell),
      else: :not_rerouted
  end

  defp reroute_to_crusader(_target_type, _target_id, _damage, _hit_info, _attacker_id, _cell),
    do: :not_rerouted

  defp devotion_eligible?(target_id, damage, hit_info, attacker) do
    skill? = is_integer(hit_info[:skill_id]) and hit_info[:skill_id] > 0
    (damage > 0 or skill?) and attacker_id(attacker) != target_id and reroutable?(hit_info)
  end

  @doc """
  Whether a skill hit prepared with `defer_devotion?: true` meets a Devotion
  link on its target, in any range: its damage waits for the push, after which
  `forward_devotion/6` decides it.
  """
  @spec devotion_deferred?(atom(), integer(), map(), integer() | Ref.t() | nil) :: boolean()
  def devotion_deferred?(:player, target_id, hit_info, attacker) when not is_nil(attacker) do
    devotion_eligible?(target_id, 1, Map.delete(hit_info, :defer_devotion?), attacker) and
      StatusStorage.has_status?(:player, target_id, :sc_devotion)
  end

  def devotion_deferred?(_target_type, _target_id, _hit_info, _attacker), do: false

  @doc """
  Forwards a skill hit prepared with `defer_devotion?: true`, once its push was
  requested, from the target's cell after the push (`cell`, nil when it was
  not pushed). A Crusader in range of that cell takes `damage` at once and the
  devotee's share is 0, with the hit marked forwarded; a link out of range ends
  and the devotee keeps the hit.
  """
  @spec forward_devotion(
          atom(),
          integer(),
          non_neg_integer(),
          map(),
          integer() | Ref.t() | nil,
          {integer(), integer()} | nil
        ) :: {non_neg_integer(), map()}
  def forward_devotion(target_type, target_id, damage, hit_info, attacker, cell) do
    hit_info = Map.delete(hit_info, :defer_devotion?)

    case reroute_to_crusader(target_type, target_id, damage, hit_info, attacker, cell) do
      {:rerouted, _delivery} -> {0, forwarded(hit_info, damage)}
      kept -> {damage, kept_hit(hit_info, kept)}
    end
  end

  # An instant skill hit that ended its target's Devotion link is dealt as a hit
  # of no skill (`notify_tanked/4`); one with attack motion keeps its skill.
  defp kept_hit(%{proc: %{immediate?: true}} = hit_info, :link_ended),
    do: Map.put(hit_info, :link_ended?, true)

  defp kept_hit(hit_info, _kept), do: hit_info

  @doc """
  Records a Plagiarism copy of a skill hit on a player when it is dealt, if it
  deals damage and leaves the target's HP before it (`target_state`) above it.
  The delivery then records nothing more.
  """
  @spec record_skill_copy(atom(), pid(), map(), integer(), term()) :: map()
  def record_skill_copy(
        :player,
        target_pid,
        %{skill_id: skill_id, skill_level: skill_level} = hit_info,
        damage,
        target_state
      )
      when is_integer(skill_id) and is_integer(skill_level) do
    hp =
      case target_state do
        %{stats: %{current_state: %{hp: hp}}} -> hp
        _unknown -> nil
      end

    if damage > 0 and is_integer(hp) and damage < hp,
      do: PlayerSession.record_skill_hit(target_pid, skill_id, skill_level)

    Map.put(hit_info, :copy_recorded?, true)
  end

  def record_skill_copy(_target_type, _target_pid, hit_info, _damage, _target_state),
    do: hit_info

  defp dispatch_reroute(target_id, damage, hit_info, attacker_id, cell) do
    case redirect_target(target_id, cell) do
      {:ok, crusader_id} ->
        stand_protected_player(target_id, damage, hit_info)
        {:rerouted, redirect_damage(crusader_id, damage, hit_info, attacker_id)}

      :stale ->
        Devotion.teardown(target_id)
        :link_ended

      :none ->
        :not_rerouted
    end
  end

  # A swing or a skill with attack motion stands the protected player now,
  # not when the zero-damage impact arrives. An instant skill skips that step.
  defp stand_protected_player(id, damage, hit) do
    with true <- damage > 0,
         true <- hit[:basic_attack?] == true or match?(%{proc: %{immediate?: false}}, hit),
         {:ok, pid} <- UnitRegistry.get_player_pid(id) do
      PlayerSession.stand_on_damage(pid)
    end
  end

  defp redirect_target(target_id, nil), do: Devotion.redirect_target(target_id)
  defp redirect_target(target_id, cell), do: Devotion.redirect_target(target_id, cell)

  defp reroutable?(hit_info) do
    not Map.get(hit_info, :reflected, false) and
      not Map.get(hit_info, :redirected, false) and
      Map.get(hit_info, :skill_id) not in devotion_bypass_skill_ids() and
      not Catalog.flag?(hit_info[:skill_id], :ignore_devotion)
  end

  defp devotion_bypass_skill_ids do
    case GameMode.mode() do
      :pre_renewal -> [367, 484]
      :renewal -> []
    end
  end

  # Applies the full computed damage to the Crusader through the async apply
  # path. `redirected: true` exempts it from the reflect hook and re-redirect;
  # `pre_delivery_prepared?: true` skips the Crusader's own absorb. Its
  # damage-taken reductions and before-hooks are never on this path to begin
  # with. A Crusader that vanished between the pull-check and here is a rare
  # race: the hit is dropped (the devotee already takes zero) and the tick
  # self-heals the link.
  defp redirect_damage(crusader_id, damage, hit_info, attacker_id) do
    case TargetResolver.resolve(:player, crusader_id) do
      {:ok, crusader_pid, crusader_state, :player} ->
        redirected_info =
          hit_info
          |> Map.drop([:proc, :proc_event, :swing_impact])
          |> Map.put(:redirected, true)
          |> Map.put(:pre_delivery_prepared?, true)
          |> Map.put(:coma?, fresh_coma?(attacker_id, :player, crusader_state))

        apply_unit_damage(
          :player,
          crusader_pid,
          crusader_id,
          damage,
          redirected_info,
          attacker_id
        )

      {:error, _reason} ->
        :ok
    end
  end

  defp ground_target(target_type, target_id, hit_info) do
    with true <- attack_hit?(hit_info),
         {:ok, {module, state, _pid}} <- target_snapshot(target_type, target_id),
         %{map_name: map_name} when is_binary(map_name) <- state,
         true <- MapFlags.gvg2?(map_name) do
      {:ok, module.to_combatant(state)}
    else
      _ -> :not_ground
    end
  end

  defp target_snapshot(:skill_unit, target_id) do
    with {:ok, pid, state, :skill_unit} <- TargetResolver.resolve(:skill_unit, target_id) do
      {:ok, {state.__struct__, state, pid}}
    end
  end

  defp target_snapshot(target_type, target_id), do: UnitRegistry.get_unit(target_type, target_id)

  defp attack_hit?(%{skill_id: skill_id}) when is_integer(skill_id), do: true
  defp attack_hit?(%{basic_attack?: true}), do: true

  defp attack_hit?(%{dmg_type: :physical, is_short: is_short}) when is_boolean(is_short),
    do: true

  defp attack_hit?(_hit_info), do: false

  defp resolve_attacker(nil), do: %{}

  defp resolve_attacker(attacker) do
    {type, id} = typed_attacker(attacker)

    case UnitRegistry.get_unit(type, id) do
      {:ok, {module, state, _pid}} -> module.to_combatant(state)
      {:error, :not_found} -> %{}
    end
  end

  # Classic Soul Destroyer's INT part settles after the weapon part as its own
  # misc hit: the target's damage statuses (Lex Aeterna ends here), then the
  # siege rate when the target stands on siege ground (`rate`), and joins the
  # weapon damage. A block it meets does not mark the weapon hit.
  defp settle_misc_part(
         weapon,
         target_type,
         target_id,
         %{misc_part: misc} = hit_info,
         attacker,
         rate
       )
       when is_integer(misc) do
    misc_hit = hit_info |> Map.delete(:misc_part) |> Map.put(:dmg_type, :misc)
    {settled, _misc_hit} = absorb_unit_damage(misc, target_type, target_id, misc_hit, attacker)
    weapon + if(rate, do: Rules.apply_rate(settled, rate, misc_hit), else: settled)
  end

  defp settle_misc_part(weapon, _target_type, _target_id, _hit_info, _attacker, _rate), do: weapon

  # Status absorb hooks see the hit's source as `hit_info.attacker` (a typed
  # unit ref, or nil when unknown), e.g. Basilica letting only bosses through.
  # A hit a blocking status stopped is marked `blocked?: true`. A hit the Cicada
  # step evaded settles at 0 unblocked: a miss that is not active damage and
  # carries no skill knockback; see evaded/5.
  defp absorb_unit_damage(damage, :skill_unit, _target_id, hit_info, _attacker),
    do: {damage, hit_info}

  defp absorb_unit_damage(damage, target_type, target_id, hit_info, attacker) when damage > 0 do
    absorb_hit = Map.put(hit_info, :attacker, absorb_attacker(attacker))

    case StatusInterpreter.absorb_hit(target_type, target_id, damage, absorb_hit) do
      {absorbed, :block} ->
        {absorbed, Map.put(hit_info, :blocked?, true)}

      {0, {:evaded, reserved}} ->
        {0, evaded(target_type, target_id, reserved, hit_info, hit_info)}

      {absorbed, _connected_or_miss} ->
        {absorbed, hit_info}
    end
  end

  defp absorb_unit_damage(damage, _target_type, _target_id, hit_info, _attacker),
    do: {damage, hit_info}

  # A swing runs the target's damage statuses once per hand, right hand first,
  # so each hand spends its own status charges and rolls its own blockers; a
  # siege `rate` then applies to each hand. When both hands dealt raw damage
  # and the right still deals more than 1, a stopped left hand deals 1. A
  # swing left with nothing takes the class of the last hand a blocker
  # classified: a Guard on the left makes it a miss after a Safety Wall on the
  # right, a Safety Wall on the left a block after a Guard on the right. An
  # evaded hand counts as unclassified.
  defp absorb_swing(swing, target_type, target_id, hit_info, attacker, rate) do
    absorb_hit = Map.merge(hit_info, %{attacker: absorb_attacker(attacker), swing: make_ref()})
    wait? = target_type == :player and secondary_damage(swing) > 0

    right = absorb_hand(swing.primary.damage, target_type, target_id, absorb_hit, wait?)
    parked? = match?({:suspended, _, _, _}, right)

    after_swing_step(right, fn right ->
      secondary_damage(swing)
      |> absorb_hand(target_type, target_id, absorb_hit, parked?)
      |> after_swing_step(&finish_hands(right, &1, swing, hit_info, rate))
    end)
  end

  defp after_swing_step({:suspended, pid, token, resume}, next),
    do: {:suspended, pid, token, fn -> after_swing_step(resume.(), next) end}

  defp after_swing_step(:target_unavailable, _next), do: :target_unavailable
  defp after_swing_step(result, next), do: next.(result)

  defp finish_hands(
         {right, right_class, right_effect},
         {left, left_class, left_effect},
         swing,
         hit_info,
         rate
       ) do
    settled =
      %{
        swing
        | primary: %{swing.primary | damage: right},
          evasion_effects: Enum.reject([right_effect, left_effect], &is_nil/1)
      }
      |> Map.update!(:secondary, &settle_secondary(&1, left))
      |> rate_components(rate)
      |> keep_left_hand(swing)

    class = if left_class == :hit, do: right_class, else: left_class

    if component_total(settled) == 0 and class == :block,
      do: {settled, Map.put(hit_info, :blocked?, true)},
      else: {settled, hit_info}
  end

  defp absorb_hand(damage, target_type, target_id, hit, wait?)
       when damage > 0 and target_type != :skill_unit do
    case StatusInterpreter.absorb_hit(target_type, target_id, damage, hit) do
      {0, {:evaded, reserved}} ->
        effect = evasion_effect(hit)

        target_type
        |> Cicada.block(target_id, reserved, hit, block_procs(hit), wait?)
        |> evaded_hand(target_id, reserved, effect)

      {settled, class} ->
        {settled, class, nil}
    end
  end

  defp absorb_hand(damage, _target_type, _target_id, _hit, _wait?), do: {damage, :hit, nil}

  defp evasion_effect(%{on_swing_evasion: select}), do: select.()
  defp evasion_effect(_hit), do: nil

  defp evaded_hand(:ok, _id, _reservation, effect), do: {0, :hit, effect}

  defp evaded_hand({:await, pid, token}, id, reservation, effect),
    do: {:suspended, pid, token, fn -> resume_hand(id, pid, reservation, effect) end}

  defp resume_hand(id, pid, reservation, effect) do
    with {:ok, {_module, holder, ^pid}} <- UnitRegistry.get_unit(:player, id),
         true <- Process.alive?(pid) and Unit.living?(holder) do
      {0, :hit, effect}
    else
      _unavailable ->
        :ok = Cicada.release(id, reservation)
        :target_unavailable
    end
  end

  # The settlement of a hit (or one hand of a swing) the Cicada step evaded,
  # right after its own stages and before the next hand's, returning `result`:
  # the block-level procs of the attacker's side run here, then the block goes
  # to the holder's session ahead of the hit's delivery (`Cicada.block/5`),
  # which runs its side of the counter stage, the push and the spend.
  defp evaded(target_type, target_id, reservation, hit_info, result) do
    :ok = Cicada.block(target_type, target_id, reservation, hit_info, block_procs(hit_info))
    result
  end

  # The block's additional-effect stage, then, while the attacker lives, the
  # attacker's side of its counter stage, which the holder runs: the event and
  # the attack autobonuses rolled, or nil when the attacker is dead or the hit
  # carries no proc spec.
  defp block_procs(%{proc: proc} = hit_info) do
    alive? = attacker_alive?(proc.attacker)
    event = EquipProcDispatch.block_event(hit_info, alive?)

    OnHitEffects.after_hit(proc.attacker, proc.target, event,
      attack_flag: proc.attack_flag,
      skill_id: Map.get(proc, :skill_id)
    )

    if alive?,
      do: {event, EquipProcDispatch.attack_autobonuses(proc.attacker, proc.target, event)}
  end

  defp block_procs(_hit_info), do: nil

  defp attacker_alive?(%{unit_type: type, unit_id: id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} -> Unit.living?(state)
      {:error, :not_found} -> false
    end
  end

  defp secondary_damage(%HandedAttack{secondary: nil}), do: 0
  defp secondary_damage(%HandedAttack{secondary: secondary}), do: secondary.damage

  defp keep_left_hand(
         %{primary: %{damage: right}, secondary: %{damage: left} = secondary} = settled,
         %HandedAttack{primary: %{damage: raw_right}, secondary: %{damage: raw_left}}
       )
       when raw_right > 0 and raw_left > 0 and right > 1 and left < 1,
       do: %{settled | secondary: %{secondary | damage: 1}}

  defp keep_left_hand(settled, _swing), do: settled

  # The holder's final weapon stage (Counter Instinct) over a weapon hit's
  # settled damage, after the siege map rate and before Devotion. A cut hit's
  # owed part is dealt back to the attacker at once.
  defp final_weapon_hit(damage, target_type, target_id, hit_info, attacker)
       when damage > 0 and target_type in [:player, :mob, :homunculus] do
    with {_type, _id} = attacker_ref <- absorb_attacker(attacker),
         true <- weapon_attack?(hit_info) do
      stage_hit = Map.put(hit_info, :attacker, attacker_ref)

      {settled, owed} =
        StatusInterpreter.final_weapon_hit(target_type, target_id, damage, stage_hit)

      counter_attacker(owed, attacker_ref, {target_type, target_id}, hit_info)
      settled
    else
      _not_staged -> damage
    end
  end

  defp final_weapon_hit(damage, _target_type, _target_id, _hit_info, _attacker), do: damage

  # A dual-wield swing's stage sees only its right-hand part.
  defp final_weapon_swing(swing, target_type, target_id, hit_info, attacker) do
    primary =
      final_weapon_hit(swing.primary.damage, target_type, target_id, hit_info, attacker)

    %{swing | primary: %{swing.primary | damage: primary}}
  end

  defp weapon_attack?(hit_info) do
    Map.get(hit_info, :dmg_type) == :physical and
      not Map.get(hit_info, :reflected, false) and
      not Map.get(hit_info, :redirected, false) and
      not Map.get(hit_info, :bypass_reductions, false) and
      not Map.get(hit_info, :status_tick?, false) and
      not Map.has_key?(hit_info, :infinite_defense)
  end

  # The counter is a fixed hit the holder deals its attacker as the weapon hit
  # is calculated: shown on the attacker, then dealt without the attacker's
  # damage statuses, map rate or returned-damage reduction, with the holder's
  # own coma roll.
  defp counter_attacker(0, _attacker, _holder, _hit_info), do: :ok

  defp counter_attacker(owed, {_type, attacker_id} = attacker, {_, holder_id} = holder, hit_info) do
    case TargetResolver.resolve(attacker) do
      {:ok, pid, state, type} ->
        state
        |> state.__struct__.to_combatant()
        |> broadcast_nearby(
          PacketFactory.build_counter_damage_packet(holder_id, attacker_id, owed)
        )

        counter_hit = %{
          reflected: true,
          skill_id: @counter_skill_id,
          dmg_type: :misc,
          div: Map.get(hit_info, :div, 1),
          pre_delivery_prepared?: true,
          coma?: reflected_coma?(holder, type, state)
        }

        apply_unit_damage(type, pid, attacker_id, owed, counter_hit, holder)

      {:error, _reason} ->
        :ok
    end
  end

  defp absorb_attacker(attacker_id) when is_integer(attacker_id), do: {:player, attacker_id}

  defp absorb_attacker({_unit_type, _unit_id} = ref),
    do: if(Ref.valid?(ref), do: ref, else: nil)

  defp absorb_attacker(_attacker), do: nil

  defp component_metadata(%HandedAttack{} = swing) do
    primary = {:primary, swing.primary.damage, swing.primary_element}

    case swing.secondary do
      nil -> [primary]
      secondary -> [primary, {:secondary, secondary.damage, swing.primary_element}]
    end
  end

  defp settle_components(%HandedAttack{raw_total: raw_total} = swing, final_damage)
       when raw_total > 0 do
    secondary_damage =
      case swing.secondary do
        nil -> 0
        secondary -> div(final_damage * secondary.damage, raw_total)
      end

    %{
      swing
      | primary: %{swing.primary | damage: final_damage - secondary_damage},
        secondary: settle_secondary(swing.secondary, secondary_damage)
    }
  end

  defp settle_components(%HandedAttack{} = swing, _final_damage) do
    %{
      swing
      | primary: %{swing.primary | damage: 0},
        secondary: settle_secondary(swing.secondary, 0)
    }
  end

  defp rate_components(swing, nil), do: swing

  defp rate_components(swing, rate) do
    %{
      swing
      | primary: rate_component(swing.primary, rate),
        secondary: rate_component(swing.secondary, rate)
    }
  end

  defp rate_component(nil, _rate), do: nil

  defp rate_component(component, rate),
    do: %{component | damage: Rules.apply_rate(component.damage, rate, %{})}

  defp component_total(%{primary: primary, secondary: nil}), do: primary.damage
  defp component_total(swing), do: swing.primary.damage + swing.secondary.damage

  defp settle_secondary(nil, _damage), do: nil
  defp settle_secondary(secondary, damage), do: %{secondary | damage: damage}

  # Runs every victim post-delivery hook once for positive damage, on the hit's
  # settled damage on siege ground and on the damage it dealt elsewhere.
  # Individual statuses own their hit-shape filters.
  defp after_damage_taken({:error, _reason}, _type, _id, _damage, _hit_info, _attacker),
    do: :ok

  defp after_damage_taken(
         _delivery,
         target_type,
         target_id,
         _damage,
         %{ground_damage_rate: _rate, status_return_basis: basis} = hit_info,
         attacker
       )
       when basis > 0,
       do: dispatch_after_damage_taken(target_type, target_id, basis, hit_info, attacker)

  defp after_damage_taken(_delivery, _type, _id, _damage, %{ground_damage_rate: _}, _attacker),
    do: :ok

  defp after_damage_taken(_delivery, target_type, target_id, damage, hit_info, attacker)
       when damage > 0,
       do: dispatch_after_damage_taken(target_type, target_id, damage, hit_info, attacker)

  defp after_damage_taken(_delivery, _target_type, _target_id, _damage, _hit_info, _attacker),
    do: :ok

  defp dispatch_after_damage_taken(target_type, target_id, damage, hit_info, attacker) do
    delivered_hit = Map.merge(hit_info, %{damage: damage, attacker: typed_attacker(attacker)})
    StatusInterpreter.after_damage_taken(target_type, target_id, delivered_hit)
  end

  # The damage a hit returns to its attacker (Reflect Shield, the target's
  # melee-return equipment), decided as the hit is calculated: the status
  # return reads the settled damage before Devotion, the equipment return the
  # damage before the target's damage statuses (a misc hit's: its settled
  # damage). On siege ground each return takes the map rate again. The
  # returned hit lands after the attacker's attack motion, from the session of
  # the unit that returns it.
  defp return_damage(target_type, target_id, bases, hit_info, attacker)
       when target_type in [:player, :mob, :homunculus] do
    with {_type, _id} = attacker_ref <- absorb_attacker(attacker),
         false <- Map.has_key?(hit_info, :settlement_error),
         returns = returns(target_type, target_id, bases, hit_info, attacker_ref),
         true <- returnable?(returns) do
      schedule_return(returns, attacker, {target_type, target_id}, hit_info)
    end

    :ok
  end

  defp return_damage(_target_type, _target_id, _bases, _hit_info, _attacker), do: :ok

  # The status return and the equipment return, each rated on siege ground.
  defp returns(target_type, target_id, {raw, settled}, hit_info, attacker_ref) do
    status_hit =
      hit_info
      |> Map.merge(%{damage: settled, attacker: attacker_ref})
      |> mark_trap_return(target_type, target_id)

    equipment_basis = if Map.get(hit_info, :dmg_type) == :misc, do: settled, else: raw

    status_return =
      if settled > 0,
        do: StatusInterpreter.damage_return(target_type, target_id, status_hit),
        else: 0

    equipment_return =
      equipment_damage_return(target_type, target_id, %{status_hit | damage: equipment_basis})

    case Map.get(hit_info, :ground_damage_rate) do
      nil -> [status_return, equipment_return]
      rate -> Enum.map([status_return, equipment_return], &Rules.apply_rate(&1, rate, hit_info))
    end
  end

  # The returned unit's `bReduceDamageReturn` cuts each return, which then
  # never exceeds the returning unit's maximum HP.
  defp schedule_return(returns, attacker, {reflector_type, reflector_id} = reflector, hit_info) do
    with {:ok, pid, attacker_state, attacker_type} <- TargetResolver.resolve(attacker),
         amount when amount > 0 <-
           returned_amount(returns, attacker_state, max_hp(reflector_type, reflector_id)) do
      target = attacker_state.__struct__.to_combatant(attacker_state)
      destination = {attacker_type, pid, target.unit_id}

      case DelayedHit.return_delay(target, reflector_type, Map.get(hit_info, :skill_id)) do
        0 ->
          land_return(destination, attacker_state, amount, reflector)

        delay ->
          schedule_returned_landing(destination, attacker, target, amount, reflector, delay)
      end
    end
  end

  # A returned hit lands from the returning unit's session; one gone by then
  # still lands it (`DelayedHit.orphan/1`).
  defp schedule_returned_landing(destination, attacker, target, amount, reflector, delay) do
    with %Combatant{} = returner <- resolve_attacker(reflector) do
      {_type, pid, _id} = destination
      impact = DelayedHit.capture(returner, target.position, target, pid)

      DelayedHit.schedule(%DelayedHit.Landing{
        at: impact.started_at + delay,
        caster: reflector,
        impact: impact,
        land: fn reflector_state, live_attacker ->
          land_return(destination, live_attacker, amount, reflector)
          reflector_state
        end,
        orphan: fn -> land_orphan_return(attacker, amount, reflector) end
      })
    end
  end

  defp max_hp(type, id) do
    case UnitRegistry.get_unit_info(type, id) do
      {:ok, %{stats: %{max_hp: max_hp}}} when is_integer(max_hp) and max_hp > 0 -> max_hp
      _unknown -> nil
    end
  end

  defp returned_amount(returns, attacker_state, max_hp) do
    reduction = returned_damage_rate(attacker_state)

    returns
    |> Enum.map(fn amount -> amount |> reduce_return(reduction) |> cap_return(max_hp) end)
    |> Enum.sum()
  end

  defp cap_return(amount, nil), do: amount
  defp cap_return(amount, max_hp), do: min(amount, max_hp)

  # Returned damage is a one-division battle hit whose attacker is the unit
  # that returned it. It reaches HP directly: the attacker's damage statuses
  # (Lex Aeterna, Kyrie Eleison) and the map rate never see it again.
  @returned_hit %{reflected: true, div: 1, pre_delivery_prepared?: true}

  defp land_return({type, pid, id}, attacker_state, amount, reflector) do
    coma? = reflected_coma?(reflector, type, attacker_state)
    hp = DelayedHit.hp(attacker_state)

    if is_integer(hp),
      do: DelayedHit.record_remaining({type, id}, if(coma?, do: 1, else: hp - amount))

    apply_unit_damage(type, pid, id, amount, Map.put(@returned_hit, :coma?, coma?), reflector)
  end

  # A returning unit gone before its return lands still lands it, on a
  # living attacker wherever it stands.
  defp land_orphan_return(attacker, amount, reflector) do
    with {:ok, pid, state, type} <- TargetResolver.resolve(attacker),
         :ok <- TargetResolver.ensure_targetable(state, type) do
      target = state.__struct__.to_combatant(state)
      land_return({type, pid, target.unit_id}, state, amount, reflector)
    end
  end

  # Nothing returns to a hit whose returns are all empty, as a zero return
  # never needs the unit it would have gone back to.
  defp returnable?(returns), do: Enum.any?(returns, &(&1 > 0))

  defp returned_damage_rate(%PlayerState{stats: %{modifiers: %{equipment: equip}}}),
    do: Map.get(equip, :reduce_damage_return, 0)

  defp returned_damage_rate(_attacker_state), do: 0

  # A forwarded or returned hit is its own battle hit: its source rolls its own
  # coma against its new victim. Only a player source carries coma bonuses,
  # and only a player, mob or homunculus victim takes a coma.
  defp fresh_coma?(source, victim_type, victim_state),
    do: owner_coma?(resolve_attacker(source), victim_type, victim_state)

  # A return whose reflector is gone by the time it lands is dealt by the
  # victim to itself: a player victim rolls its own coma bonuses.
  defp reflected_coma?(reflector, victim_type, victim_state) do
    case resolve_attacker(reflector) do
      %Combatant{} = owner ->
        owner_coma?(owner, victim_type, victim_state)

      _gone when victim_type == :player ->
        victim = victim_state.__struct__.to_combatant(victim_state)
        EquipComa.trigger?(victim, victim)

      _gone ->
        false
    end
  end

  defp owner_coma?(%Combatant{unit_type: :player} = owner, victim_type, victim_state)
       when victim_type in [:player, :mob, :homunculus],
       do: EquipComa.trigger?(owner, victim_state.__struct__.to_combatant(victim_state))

  defp owner_coma?(_owner, _victim_type, _victim_state), do: false

  @doc """
  Takes the returned unit's `bReduceDamageReturn` percent (at most 100) off one
  returned amount, which then keeps at least 1. The equipment return and the
  status return are separate returns, each reduced and floored on its own.
  """
  @spec reduce_return(integer(), integer()) :: integer()
  def reduce_return(amount, _rate) when amount <= 0, do: amount
  def reduce_return(amount, rate), do: max(amount - div(amount * min(100, rate), 100), 1)

  # Equipment-granted melee damage reflect (`bShortWeaponDamageReturn`): the
  # defender's gear returns a percent of the supplied basis to the attacker on
  # a short-range physical hit, or on a short-range trap hit (`trap_return?`,
  # which then keeps Reflect Shield out). Shares Reflect Shield's hit-shape
  # filter, so an already-reflected, redirected, ranged, or magic hit reflects
  # nothing. Only players carry equipment, so mobs and other unit types never
  # reflect here.
  defp equipment_damage_return(:player, target_id, hit_info) do
    if melee_reflectable?(hit_info) or Map.get(hit_info, :trap_return?, false) do
      div(hit_info.damage * short_weapon_return_percent(target_id), 100)
    else
      0
    end
  end

  defp equipment_damage_return(_target_type, _target_id, _hit_info), do: 0

  defp short_weapon_return_percent(target_id) do
    case UnitRegistry.get_unit_info(:player, target_id) do
      {:ok, %{equip_modifiers: equip}} -> max(Map.get(equip, :short_weapon_damage_return, 0), 0)
      _ -> 0
    end
  end

  # A short trap hit on a player whose equipment returns melee damage is
  # returned by that equipment alone; any other short misc hit is left to
  # Reflect Shield, and a long one returns nothing.
  # Only the original target returns: a redirected (Devotion) or already
  # reflected hit returns nothing.
  defp mark_trap_return(%{dmg_type: :misc} = hit_info, :player, target_id) do
    trap_return? =
      Map.get(hit_info, :is_short, false) == true and
        not Map.get(hit_info, :reflected, false) and
        not Map.get(hit_info, :redirected, false) and
        trap_skill?(hit_info.skill_id) and
        short_weapon_return_percent(target_id) > 0

    Map.put(hit_info, :trap_return?, trap_return?)
  end

  defp mark_trap_return(hit_info, _target_type, _target_id), do: hit_info

  defp trap_skill?(skill_id), do: match?({:ok, %{is_trap: true}}, Catalog.by_id(skill_id))

  defp melee_reflectable?(hit_info) do
    not Map.has_key?(hit_info, :infinite_defense) and
      Map.get(hit_info, :dmg_type) == :physical and
      Map.get(hit_info, :is_short, false) == true and
      not Map.get(hit_info, :reflected, false) and
      not Map.get(hit_info, :redirected, false)
  end

  defp prepare_delivery(
         _type,
         _id,
         damage,
         %{pre_delivery_prepared?: true} = hit_info,
         _attacker
       ),
       do: {damage, hit_info}

  defp prepare_delivery(target_type, target_id, damage, hit_info, attacker) do
    case ground_target(target_type, target_id, hit_info) do
      {:ok, target} ->
        prepare_ground_damage(target_type, target_id, damage, hit_info, attacker, target)

      :not_ground ->
        {absorbed, hit_info} =
          absorb_unit_damage(damage, target_type, target_id, hit_info, attacker)

        settled = final_weapon_hit(absorbed, target_type, target_id, hit_info, attacker)
        return_damage(target_type, target_id, {damage, settled}, hit_info, attacker)
        {settled, Map.put(hit_info, :pre_delivery_prepared?, true)}
    end
  end

  # The tick advances before its damage reaches the owner. During that gap a
  # transfer can change the world ID, but not the companion that owes the tick.
  defp identify_tick_target(%{status_tick?: true} = hit, gid, owner) do
    case UnitRegistry.get_unit(:homunculus, gid) do
      {:ok, {_, %{id: id}, ^owner}} when is_integer(id) and id > 0 ->
        Map.put(hit, :tick_homunculus_id, id)

      _ ->
        hit
    end
  end

  defp identify_tick_target(hit, _gid, _owner), do: hit

  defp deliver_unit_damage(
         _target_type,
         _target_pid,
         _target_id,
         _damage,
         %{settlement_error: reason},
         _attacker
       ),
       do: {:error, reason}

  defp deliver_unit_damage(
         target_type,
         target_pid,
         target_id,
         damage,
         %{coma?: true} = hit_info,
         attacker
       )
       when target_type in [:player, :mob, :homunculus] do
    deliver_coma(
      target_type,
      target_pid,
      target_id,
      Map.put(hit_info, :hit_damage, damage),
      attacker
    )
  end

  # The owner's own hits on its Homunculus cast to self like any other
  # sender's: the message settles after the current handler returns.
  defp deliver_unit_damage(:homunculus, target_pid, target_id, damage, hit_info, attacker) do
    hit_info = identify_tick_target(hit_info, target_id, target_pid)

    GenServer.cast(
      target_pid,
      {:homunculus, {:apply_damage, target_id, damage, hit_info, typed_attacker(attacker)}}
    )
  end

  defp deliver_unit_damage(:skill_unit, target_pid, target_id, damage, _hit_info, attacker) do
    damage_skill_unit(target_pid, target_id, damage, typed_source(attacker))
  end

  defp deliver_unit_damage(:mob, target_pid, _target_id, damage, hit_info, attacker) do
    mob_attacker = mob_attacker(attacker)

    note_kill_attack_type(
      target_pid,
      mob_attacker,
      kill_attack_type(hit_info),
      Map.get(hit_info, :skill_id)
    )

    MobSession.apply_damage(target_pid, damage, mob_attacker, hit_info)
  end

  defp deliver_unit_damage(
         :player,
         target_pid,
         _target_id,
         damage,
         %{skill_id: skill_id, skill_level: skill_level} = hit_info,
         attacker
       )
       when is_integer(skill_id) and is_integer(skill_level) do
    PlayerSession.apply_damage(target_pid, damage, typed_attacker(attacker), hit_info)

    if Map.get(hit_info, :copy_recorded?, false),
      do: :ok,
      else: PlayerSession.record_skill_hit(target_pid, skill_id, skill_level)
  end

  defp deliver_unit_damage(:player, target_pid, _target_id, damage, hit_info, attacker) do
    PlayerSession.apply_damage(target_pid, damage, typed_attacker(attacker), hit_info)
  end

  defp deliver_coma(
         :player,
         target_pid,
         _target_id,
         %{skill_id: skill_id, skill_level: skill_level} = hit_info,
         attacker
       )
       when is_integer(skill_id) and is_integer(skill_level) do
    PlayerSession.apply_coma(target_pid, typed_attacker(attacker), hit_info)

    if Map.get(hit_info, :copy_recorded?, false),
      do: :ok,
      else: PlayerSession.record_skill_hit(target_pid, skill_id, skill_level)
  end

  defp deliver_coma(:player, target_pid, _target_id, hit_info, attacker) do
    PlayerSession.apply_coma(target_pid, typed_attacker(attacker), hit_info)
  end

  defp deliver_coma(:mob, target_pid, _target_id, hit_info, attacker) do
    MobSession.apply_coma(target_pid, typed_attacker(attacker), hit_info)
  end

  defp deliver_coma(:homunculus, target_pid, target_id, hit_info, attacker) do
    GenServer.cast(target_pid, homunculus_coma(target_id, hit_info, attacker))
  end

  defp homunculus_coma(target_id, hit_info, attacker) do
    metadata = Map.take(hit_info, [:damage_broken, :walk_delay?, :hit_damage, :notify_on_survive])
    {:homunculus, {:apply_coma, target_id, typed_attacker(attacker), metadata}}
  end

  # Classifies a hit for the on-kill HP/SP gain equipment bonuses: a physical
  # hit is melee within melee range, ranged otherwise; magic is magic; every
  # other shape (misc skills, reflected damage) grants nothing.
  defp kill_attack_type(%{dmg_type: :magic}), do: :magic
  defp kill_attack_type(%{dmg_type: :physical, is_short: true}), do: :melee
  defp kill_attack_type(%{dmg_type: :physical}), do: :ranged
  defp kill_attack_type(_hit_info), do: :other

  # Records the classification on the target just before the paired damage, so
  # a lethal blow grants the killer's on-kill gain. Only gain-eligible attacks
  # from a real attacker are worth a message.
  defp note_kill_attack_type(_target_pid, nil, _bf, _skill_id), do: :ok
  defp note_kill_attack_type(_target_pid, _attacker, :other, _skill_id), do: :ok

  defp note_kill_attack_type(target_pid, attacker, bf, skill_id) do
    MobSession.note_hit_type(target_pid, attacker, bf, skill_id)
  end

  defp typed_attacker(nil), do: nil

  defp typed_attacker({_unit_type, _unit_id} = ref) do
    if Ref.valid?(ref), do: ref, else: raise(ArgumentError, "invalid attacker reference")
  end

  defp typed_attacker(attacker_id) when is_integer(attacker_id), do: {:player, attacker_id}

  defp typed_source(nil), do: nil
  defp typed_source({_unit_type, _unit_id} = source), do: typed_attacker(source)
  defp typed_source(source_id) when is_integer(source_id), do: {:player, source_id}

  defp mob_attacker({_unit_type, _unit_id} = attacker), do: typed_attacker(attacker)
  defp mob_attacker(attacker), do: attacker

  defp attacker_id({_unit_type, unit_id}), do: unit_id
  defp attacker_id(unit_id), do: unit_id
end
