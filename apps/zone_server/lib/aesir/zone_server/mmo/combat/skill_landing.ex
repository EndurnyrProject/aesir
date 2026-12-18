defmodule Aesir.ZoneServer.Mmo.Combat.SkillLanding do
  @moduledoc """
  When a skill hit dealt in person takes effect, relative to its push.

  A skill hit is calculated and shown at cast. A targeted hit is pushed first,
  then Devotion decides from the cell the target was pushed to, then the hit
  lands: at once (a delay of 0) or after the attacker's attack motion through
  `DelayedHit`. An immediate hit (a ground skill's, a skill unit's,
  Self-Destruction's) lands before its push, unless its target holds Devotion:
  its effects then run for nothing before the push, and the forward to the
  Crusader, or the plain damage when the link broke, follows the push.

  The skill pipelines describe a hit with `pending/2` and settle it with
  `settle/3` once its push was requested. `land` is the hit's landing:
  `land.(damage, hit_info, target_state, attacker)` returns `{delivery, coma?}`.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.EquipComa
  alias Aesir.ZoneServer.Mmo.Combat.EquipDrain
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Unit.Ref

  @typedoc """
  A hit waiting for its push: whom it strikes, its prepared damage and hit
  information (prepared with `defer_devotion?: true`), the skill and delivery,
  whether it is immediate, its landing function and the attacker at cast.
  """
  @type pending :: %{
          required(:target_type) => atom(),
          required(:target_pid) => pid(),
          required(:target) => Combatant.t(),
          required(:target_state) => struct(),
          required(:damage) => non_neg_integer(),
          required(:hit_info) => map(),
          required(:source) => term(),
          required(:skill_id) => pos_integer(),
          required(:delivery) => term(),
          required(:immediate?) => boolean(),
          required(:land) => (non_neg_integer(), map(), struct(), Combatant.t() ->
                                {term(), boolean()}),
          required(:attacker) => Combatant.t()
        }

  @doc """
  A connected hit's description: `taken` is what the target takes, the total
  and the class come from the prepared hit (the total before Devotion).
  """
  @spec connected_hit(integer(), map(), integer(), boolean()) :: map()
  def connected_hit(taken, hit_info, divisions, immediate?) do
    %{
      hit?: true,
      damage: DamageShared.settled_total(hit_info, taken),
      taken: taken,
      divisions: divisions,
      class: DamageShared.hit_class(hit_info, taken, immediate?)
    }
  end

  @doc """
  Attaches the hit's landing to `hit`. An immediate hit on a target without a
  Devotion link lands here, before its push.
  """
  @spec pending(map(), pending()) :: map()
  def pending(hit, p) do
    hit = if EquipDrain.eligible?(p), do: Map.put(hit, :drain_target, p.target), else: hit
    prepare_landing(hit, p)
  end

  defp prepare_landing(hit, %{immediate?: true} = p) do
    if DamageApplication.devotion_deferred?(p.target_type, p.target.unit_id, p.hit_info, p.source) do
      forwarded = DamageApplication.forwarded(Map.delete(p.hit_info, :defer_devotion?), p.damage)
      {delivery, coma?} = p.land.(0, forwarded, p.target_state, p.attacker)

      Map.merge(hit, %{
        pending: Map.put(p, :mode, :forward_only),
        coma?: coma?,
        delivery: delivery,
        taken: 0
      })
    else
      {delivery, coma?} =
        p.land.(p.damage, Map.delete(p.hit_info, :defer_devotion?), p.target_state, p.attacker)

      Map.merge(hit, %{pending: nil, coma?: coma?, delivery: delivery})
    end
  end

  defp prepare_landing(hit, p), do: Map.put(hit, :pending, Map.put(p, :mode, :land))

  @doc """
  Settles a `pending/2` hit after its push (`push` is `Knockback.skill/5`'s
  result): Devotion decides from the pushed cell, then the hit lands now or
  after `attacker`'s attack motion. A hit that landed or was settled reports
  its `delivery` and `coma?`; `taken` and `survives?` are the target's.
  A Homunculus's `delayed_counter` runs in its owner's session only if
  the scheduled hit connects and delivery succeeds.
  """
  @spec settle(Combatant.t(), map(), term(), DelayedHit.counter() | nil) :: map()
  def settle(attacker, hit, push, delayed_counter \\ nil) do
    case settle_delivery(attacker, hit, push, delayed_counter) do
      %{drain_target: target, damage: damage} = settled ->
        EquipDrain.on_hit(attacker, target, damage)
        Map.delete(settled, :drain_target)

      settled ->
        settled
    end
  end

  defp settle_delivery(attacker, %{pending: %{} = p} = hit, push, delayed_counter) do
    cell =
      case push do
        {:ok, {_x, _y} = cell} -> cell
        _not_pushed -> nil
      end

    {damage, hit_info} =
      DamageApplication.forward_devotion(
        p.target_type,
        p.target.unit_id,
        p.damage,
        p.hit_info,
        p.source,
        cell
      )

    class = DamageShared.hit_class(hit_info, damage, p.immediate?)

    p =
      case {delayed_counter, class, attacker.unit_type} do
        {counter, :hit, :homunculus} when is_function(counter, 1) -> Map.put(p, :counter, counter)
        _other -> p
      end

    delivery = settle_hit(p.mode, attacker, p, {damage, hit_info}, cell)

    hit
    |> Map.merge(%{
      pending: nil,
      taken: damage,
      class: class,
      survives?: damage == 0 or survives?(p.target_state, damage)
    })
    |> put_delivery(delivery)
  end

  defp settle_delivery(_attacker, hit, _push, _counter), do: hit

  @doc """
  Rolls a missed hit's coma (`roll`, given both combatants) when the hit would
  have landed: now, or after `attacker`'s attack motion against both sides as
  they are then, leaving the target at 1 HP for the batch's later landings.
  `opts` are `DelayedHit.delay/2`'s. Returns the coma decision of a miss
  settled now, else false.
  """
  @spec land_miss(Combatant.t(), Combatant.t(), pid(), keyword(), (Combatant.t(), Combatant.t() ->
                                                                     boolean())) ::
          boolean()
  def land_miss(attacker, target, target_pid, opts, roll) do
    case DelayedHit.delay(attacker, opts) do
      0 ->
        roll.(attacker, target)

      delay ->
        impact = DelayedHit.capture(attacker, target.position, target, target_pid)

        DelayedHit.schedule(%DelayedHit.Landing{
          at: impact.started_at + delay,
          caster: {attacker.unit_type, attacker.unit_id},
          impact: impact,
          land: fn caster, target_state ->
            coma? =
              roll.(
                caster.__struct__.to_combatant(caster),
                target_state.__struct__.to_combatant(target_state)
              )

            if coma?, do: DelayedHit.record_remaining(impact.target, 1)
            caster
          end
        })

        false
    end
  end

  @doc """
  Notes what a delivered landing left its target with (1 HP after a coma), for
  a later landing of the same batch (`DelayedHit.record_remaining/2`).
  """
  @spec note_remaining(Ref.t(), struct(), non_neg_integer(), boolean()) :: :ok
  def note_remaining(ref, target_state, damage, coma?) do
    case DelayedHit.hp(target_state) do
      nil -> :ok
      _hp when coma? -> DelayedHit.record_remaining(ref, 1)
      hp -> DelayedHit.record_remaining(ref, hp - damage)
    end
  end

  @doc "Rebuilds a hit's proc spec from both sides as they are at landing."
  @spec refresh_proc(map(), Combatant.t(), Combatant.t(), struct()) :: map()
  def refresh_proc(%{proc: proc} = hit_info, attacker, target, target_state) do
    opts = proc |> Map.take([:divisions, :skill_id, :immediate?, :arrow_attack?]) |> Map.to_list()

    Map.put(
      hit_info,
      :proc,
      EquipProcDispatch.spec(attacker, target, target_state, proc.attack_flag, opts)
    )
  end

  def refresh_proc(hit_info, _attacker, _target, _target_state), do: hit_info

  defp survives?(target_state, damage) do
    case DelayedHit.hp(target_state) do
      hp when is_integer(hp) -> hp > damage
      nil -> false
    end
  end

  defp put_delivery(hit, :unchanged), do: hit

  defp put_delivery(hit, {:landed, delivery, coma?}),
    do: Map.merge(hit, %{delivery: delivery, coma?: coma?, survives?: hit.survives? or coma?})

  defp put_delivery(hit, {:coma, coma?}),
    do: Map.merge(hit, %{coma?: coma?, survives?: hit.survives? or coma?})

  defp settle_hit(:forward_only, _attacker, _p, {_damage, %{devotion_rerouted?: true}}, _cell),
    do: :unchanged

  # Out of the Crusader's range, the devotee takes the hit, without effects:
  # they already ran when it was dealt for nothing. It still connects, even for
  # nothing (it interrupts a cast), and the attacker's coma rolls on it.
  defp settle_hit(:forward_only, attacker, p, {damage, hit_info}, _cell) do
    coma? = EquipComa.trigger?(attacker, p.target)

    plain =
      hit_info
      |> Map.drop([:proc, :notify_on_survive])
      |> Map.merge(%{coma?: coma?, connected?: true})

    _ =
      DamageApplication.apply_unit_damage(
        p.target_type,
        p.target_pid,
        p.target.unit_id,
        damage,
        plain,
        p.source
      )

    {:coma, coma?}
  end

  defp settle_hit(:land, attacker, p, {damage, hit_info}, cell) do
    case DelayedHit.delay(attacker, skill_id: p.skill_id, delivery: p.delivery) do
      0 ->
        {delivery, coma?} = p.land.(damage, hit_info, p.target_state, attacker)
        {:landed, delivery, coma?}

      delay ->
        impact = DelayedHit.capture(attacker, cell || p.target.position, p.target, p.target_pid)

        DelayedHit.schedule(%DelayedHit.Landing{
          at: impact.started_at + delay,
          caster: {attacker.unit_type, attacker.unit_id},
          impact: impact,
          land: fn caster, target_state ->
            live = caster.__struct__.to_combatant(caster)
            result = p.land.(damage, hit_info, target_state, live)

            case {result, p} do
              {{:ok, _coma?}, %{counter: counter}} -> {:counter, counter}
              _other -> caster
            end
          end
        })

        :unchanged
    end
  end
end
