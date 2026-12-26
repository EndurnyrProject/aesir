defmodule Aesir.ZoneServer.Mmo.Skill.Targeting do
  @moduledoc """
  Shared target relations for skills and combat.

  Existing callers may keep passing player and mob state maps. New relationship
  callers use typed combatants and unit references.

  Versus hostility is resolved in `validate_enemy/2`; a homunculus whose owner
  has vanished from the unit registry is treated as unaffiliated (party/guild
  0) for that single check.
  """

  import Bitwise

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombatTarget
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Root
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgBackstap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Concealment
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc """
  Where a skill's use on a target is checked: when the cast begins, when its
  cast bar completes, for a splash or ground-unit recipient after the skill went
  off, and when a ground unit is placed over the target.
  """
  @type skill_use_phase :: :cast_begin | :cast_end | :splash | :unit_place

  @typedoc """
  A unit checked for concealment: a combatant, or just its identity plus, for a
  caster, its boss `:class` and `:detector` mode (both default to neither).
  """
  @type concealment_unit ::
          Combatant.t()
          | %{
              required(:unit_type) => atom(),
              required(:unit_id) => term(),
              optional(:class) => MobMode.class(),
              optional(:detector) => boolean()
            }

  @typedoc """
  A normal attacker checked by `attack_visible?/2`: a concealment unit, or just
  its boss `:class` and `:detector` mode.
  """
  @type viewer ::
          concealment_unit()
          | %{optional(:class) => MobMode.class(), optional(:detector) => boolean()}

  @typedoc """
  How a skill hit reached its recipient, deciding whether the hit re-checks the
  recipient's skill use (`validate_delivery/4`):

    * `:direct` - the caster's own unanimated hit (a single-target strike, an
      unanimated splash, a song): never re-checked.
    * `:unit` - the actual source is a placed ground unit or trap: every
      recipient is checked against the caster.
    * `{:splash, primary}` - an animated splash: every recipient but `primary`
      is checked against the caster when the skill has the Splash damage flag
      and is not an NPC skill.
    * `{:area, primary}` - an area attack resolved recipient by recipient: every
      recipient but `primary` is checked without a caster, and additionally
      against the caster when the skill has the Splash damage flag and keeps
      its splash animation.
  """
  @type delivery :: :direct | :unit | {:splash, Ref.t() | nil} | {:area, Ref.t() | nil}

  @emperium 1288
  @pressure 367
  @lex_aeterna 78
  @lex_divina 76
  @trick_dead 143
  @adaptation 304
  @gospel 369
  @chase_walk 389
  @freeze_immune_skills [88, 89, 539]
  @frost_nova 88
  @claymore_trap 123
  @free_body_states [0, 6, 7]

  @field_skills %{
    92 => :wz_quagmire,
    115 => :ht_skidtrap,
    116 => :ht_landmine,
    117 => :ht_anklesnare,
    118 => :ht_shockwave,
    119 => :ht_sandman,
    120 => :ht_flasher,
    121 => :ht_freezingtrap,
    122 => :ht_blastmine,
    @claymore_trap => :ht_claymoretrap,
    229 => :am_demonstration,
    369 => :pa_gospel,
    428 => :sg_sun_warm,
    429 => :sg_moon_warm,
    430 => :sg_star_warm,
    527 => :nj_tatamigaeshi,
    538 => :nj_suiton
  }

  @tatamigaeshi 527

  @doc """
  Whether an enemy check from the `caster` unit snapshot on `target` is refused
  by a combat ban of the caster's master or the attack immunity of the
  target's master. A player-owned monster answers to its owner.
  """
  @spec permission_refused?(PlayerState.t() | MobState.t(), Ref.t()) :: boolean()
  def permission_refused?(caster, target) do
    source = relationship_combatant(caster)
    CombatPermissions.blocked?(source, target) or CombatPermissions.immune?(source, target)
  end

  @doc """
  Whether the ground unit `group` may act on `ref` at all, before the unit's
  own target rules: never when its placer's master is banned from `ref`'s
  master, nor on another master's attack-immune player unless the unit reaches
  party members only. The placer itself is never immune to its own unit, though
  its ban still applies to itself. A placer that has left acts as its own master.
  """
  @spec unit_permitted?(Group.t(), Ref.t()) :: boolean()
  def unit_permitted?(%Group{caster_type: type, caster_id: id} = group, ref) do
    source = caster_master({type, id})

    not CombatPermissions.blocked?(source, ref) and
      (party_reach?(group) or not CombatPermissions.immune?(source, ref))
  end

  defp party_reach?(%Group{state: %{performance: %{reach: :party}}}), do: true
  defp party_reach?(%Group{}), do: false

  @doc """
  Validates that `target` is a living enemy of `attacker` that can be targeted:
  an invincible player cannot (`Unit.Player.Invincibility`).
  """
  @spec validate_enemy(map(), map()) :: :ok | {:error, atom()}
  def validate_enemy(attacker, target) do
    if alive?(target) and Invincibility.active?(target),
      do: {:error, :target_invincible},
      else: validate_enemy_relation(attacker, target)
  end

  @doc """
  Validates that `target` is a living enemy of `attacker`, invincible or not.

  For a skill's checks when its cast begins: an attack skill aimed at an
  invincible player still starts, and fails when it completes
  (`castend_refused?/2`).
  """
  @spec validate_enemy_relation(map(), map()) :: :ok | {:error, atom()}
  def validate_enemy_relation(attacker, target),
    do: validate_enemy_relation(attacker, target, false, :hit)

  @doc """
  Validates the enemy relationship without refusing a dead target.

  The reference's cast-end target checks never inspect the target's life, so an
  attack aimed at a dead player starts, pays its requirement and then ends
  without its effect. A dead monster or homunculus is off the map and never
  reaches this check.
  """
  @spec validate_enemy_relation_allow_dead(map(), map()) :: :ok | {:error, atom()}
  def validate_enemy_relation_allow_dead(attacker, target),
    do: validate_enemy_relation(attacker, target, true, :hit)

  @doc """
  Validates that `target` counts as an enemy of `attacker` for a skill that
  splits its damage among the enemies around its target. Like
  `validate_enemy_relation_allow_dead/2`, except that a castle Emperium counts
  for a guild without Guild Approval, which gates only the hit.
  """
  @spec validate_counted_enemy(map(), map()) :: :ok | {:error, atom()}
  def validate_counted_enemy(attacker, target),
    do: validate_enemy_relation(attacker, target, true, :count)

  defp validate_enemy_relation(attacker, target, allow_dead?, purpose) do
    if allow_dead? or alive?(target) do
      attacker_combatant = relationship_combatant(attacker)
      target_combatant = relationship_combatant(target)
      versus = versus_context(target_combatant.map_name)

      if Relationship.enemy?(attacker_combatant, target_combatant, versus) do
        siege_rules(attacker_combatant, target_combatant, purpose)
      else
        {:error, :invalid_target}
      end
    else
      {:error, :target_dead}
    end
  end

  defp siege_rules(attacker, target, :hit),
    do: Rules.validate_target(attacker, target, %{skill_id: nil})

  defp siege_rules(attacker, target, :count), do: Rules.validate_counted_target(attacker, target)

  @doc """
  Validates a target selected and delivered by a supported field.

  The source group must identify the actual player caster, map, and one of the
  finite Quagmire, Demonstration, Hunter trap, or Improvised Defense skills; a
  monster's Improvised Defense is accepted from its actual monster caster. The
  player fields other than Improvised Defense may reach normally protected
  player-side targets when placed on a versus map, though never a target its
  caster is banned from nor another player's attack-immune unit; other
  placements retain ordinary enemy targeting. The field's concrete
  skill identity is always checked by siege objective rules.
  """
  @spec validate_field_target(Group.t(), map(), map()) :: :ok | {:error, atom()}
  def validate_field_target(%Group{} = group, attacker, target) do
    cond do
      not alive?(target) -> {:error, :target_dead}
      Invincibility.active?(target) -> {:error, :target_invincible}
      true -> validate_live_field_target(group, attacker, target)
    end
  end

  defp validate_live_field_target(group, attacker, target) do
    attacker = relationship_combatant(attacker)
    target = relationship_combatant(target)

    with :ok <- validate_field_source(group, attacker),
         :ok <- validate_field_target_map(group, target),
         :ok <- validate_field_self(group, target),
         :ok <- validate_field_status(group, target),
         :ok <- validate_field_relationship(group, attacker, target) do
      Rules.validate_target(attacker, target, %{skill_id: group.skill_id})
    end
  end

  @doc "Checks status-based immunity to a ground unit, independently of its owner."
  @spec validate_field_status(Group.t(), map()) :: :ok | {:error, :target_trap_immune}
  def validate_field_status(%Group{skill_id: skill_id}, target) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} -> validate_trap_status(definition, target)
      :error -> :ok
    end
  end

  defp validate_trap_status(%Definition{is_trap: true}, target) do
    case StatusStorage.get_status(unit_type(target), unit_id(target), :sc_sightblaster) do
      %{state: state} ->
        if Map.get(state, :trap_immunity, true),
          do: {:error, :target_trap_immune},
          else: :ok

      _unprotected ->
        :ok
    end
  end

  defp validate_trap_status(_definition, _target), do: :ok

  @doc """
  Whether `target` is `source`'s enemy on the target's map: versus rules, owners'
  party and guild, bans and immunity, and the siege relation (guild castle
  guardians and the Emperium); not the hit-only siege gates. Either side may be
  a unit state or a `Combatant`.
  """
  @spec enemy?(map(), map()) :: boolean()
  def enemy?(source, target), do: validate_counted_enemy(source, target) == :ok

  @doc "Whether the units share a side, including party and guild through their owners."
  @spec ally?(map(), map()) :: boolean()
  def ally?(source, target) do
    Relationship.ally?(
      source |> relationship_combatant() |> owner_affiliation(),
      target |> relationship_combatant() |> owner_affiliation(),
      versus_context(target.map_name)
    )
  end

  @doc "Returns whether a player may directly support the exact owned Homunculus."
  @spec direct_support?(Combatant.t() | map(), Combatant.t() | map()) :: boolean()
  def direct_support?(%Combatant{} = caster, %Combatant{} = target),
    do: Relationship.direct_support?(caster, target)

  def direct_support?(caster, target),
    do:
      Relationship.direct_support?(relationship_combatant(caster), relationship_combatant(target))

  @doc "Returns whether two unit snapshots share the exact social root."
  @spec exact_ally?(map(), map()) :: boolean()
  def exact_ally?(left, right) do
    left_root = left |> relationship_combatant() |> Relationship.social_root()
    right_root = right |> relationship_combatant() |> Relationship.social_root()
    Ref.equal?(left_root, right_root)
  end

  @doc """
  Returns whether a cash-party recipient passes visibility and party relations.

  Spawn invincibility, GM invisibility and the caster's Voice of Siren exclude
  even a self recipient. PvP/GvG no-party flags and battleground team differences
  exclude other party members; guild relationships do not override that refusal.
  A caster whose account group bans it from acting on players reaches nobody,
  itself included. Hiding and walls do not block this delivery. Status
  application retains its own life/immunity checks.
  """
  @spec cash_party_recipient?(PlayerState.t(), PlayerState.t()) :: boolean()
  def cash_party_recipient?(caster, target) do
    targetable?(target) and not siren_recipient?(caster, target) and
      not CombatPermissions.blocked?(
        {:player, caster.character_id},
        {:player, target.character_id}
      ) and
      cash_party_related?(caster, target)
  end

  defp cash_party_related?(%{character_id: id}, %{character_id: id}), do: true

  defp cash_party_related?(caster, target) do
    caster.party_id > 0 and caster.party_id == target.party_id and
      not party_disabled?(target.map_name) and
      (not MapFlags.get(target.map_name, :battleground) or
         caster.battleground_team_id == target.battleground_team_id)
  end

  @doc "Whether the map's versus rules keep party members from counting as such."
  @spec party_disabled?(String.t()) :: boolean()
  def party_disabled?(map_name) do
    (MapFlags.get(map_name, :pvp) and MapFlags.get(map_name, :pvp_noparty)) or
      (MapFlags.gvg?(map_name) and MapFlags.get(map_name, :gvg_noparty))
  end

  defp siren_recipient?(caster, target) do
    case StatusStorage.get_status(:player, caster.character_id, :sc_voiceofsiren) do
      %{val2: id} -> id == target.character_id
      nil -> false
    end
  end

  @doc "Returns whether an explicit ground selector chooses a typed unit reference."
  @spec ground_selected?(Relationship.ground_selector(), Ref.t()) :: boolean()
  defdelegate ground_selected?(selector, target_ref), to: Relationship

  # Attack-type skills (the source's TargetType Attack) that Aesir models as
  # `:target_any` because they also accept allies.
  @attack_type_any [:pf_soulchange, :sa_dispell, :dc_winkcharm]

  # Support skills with the source's PartyOnly or GuildOnly flag (the same in
  # both modes): at cast end they check the target's relation, which refuses an
  # invincible player other than the caster. The first reach only the caster's
  # party; the second its party and its guild.
  @party_only_support [:as_enchantpoison, :cr_devotion, :cg_marionette, :mo_kitranslation]

  @party_and_guild_support [
    :am_berserkpitcher,
    :am_potionpitcher,
    :sa_flamelauncher,
    :sa_frostweapon,
    :sa_lightningloader,
    :sa_seismicweapon
  ]

  @party_or_guild_only_support @party_only_support ++ @party_and_guild_support

  defguardp castend_checked(type, name)
            when type == :target_enemy or name in @attack_type_any or
                   name in @party_or_guild_only_support

  @doc """
  Whether an attack-type skill aimed at a unit standing in Blinding Mist fails
  at cast end: three times in four. Support, self and ground skills, Lex
  Divina, and targets outside the fog, never fail. `rng` is a
  `(100 -> 1..100)` roll.
  """
  @spec fogged_out?(term(), map(), (pos_integer() -> pos_integer())) :: boolean()
  def fogged_out?(target, definition, rng \\ &:rand.uniform/1)

  def fogged_out?(_target, %{id: @lex_divina}, _rng), do: false

  def fogged_out?({:unit, target_id}, %{target_type: type, name: name}, rng)
      when type == :target_enemy or name in @attack_type_any do
    case TargetResolver.resolve(target_id) do
      {:ok, _pid, _state, unit_type} ->
        StatusStorage.has_status?(unit_type, bare_id(target_id), :sc_fogwall) and rng.(100) <= 75

      _unresolved ->
        false
    end
  end

  def fogged_out?(_target, _definition, _rng), do: false

  defp bare_id({_type, id}), do: id
  defp bare_id(id), do: id

  @doc """
  Whether a non-damaging cast is silently refused at cast end: aimed at a
  skill-immune monster, or at the Emperium by a skill that cannot target it.
  A monster casting on itself is never refused.
  """
  @spec castend_immune?(Ref.t(), term(), Definition.t()) :: boolean()
  def castend_immune?(caster, target, %Definition{} = definition) do
    with :no_damage <- Definition.cast_type(definition, target),
         {:ok, %MobState{instance_id: id} = mob} <- mob_target(target),
         true <- caster != {:mob, id} do
      MobState.mode?(mob, :skill_immune) or emperium_refuses?(mob, definition)
    else
      _not_refused -> false
    end
  end

  @doc """
  Refuses a skill hit on a skill-immune monster, checked once as the hit starts.
  Every other target is vulnerable.
  """
  @spec ensure_skill_vulnerable(struct()) :: :ok | {:error, :skill_not_allowed}
  def ensure_skill_vulnerable(%MobState{} = mob) do
    if MobState.mode?(mob, :skill_immune), do: {:error, :skill_not_allowed}, else: :ok
  end

  def ensure_skill_vulnerable(_target), do: :ok

  @doc """
  How a player's damaging cast at a monster ends before the skill strikes.
  A caster the Emperium is no enemy of gets the relation refusal. On a valid
  target, skill immunity refuses the cast regardless of Emperium permissions.
  Guild Approval stays a check of each hit.
  """
  @spec castend_damage_refusal(map(), term(), Definition.t()) :: :ok | {:error, atom()}
  def castend_damage_refusal(caster, target, %Definition{} = definition) do
    with :damage <- Definition.cast_type(definition),
         {:ok, mob} <- mob_target(target) do
      damage_target_refusal(caster, mob, definition)
    else
      _not_refused -> :ok
    end
  end

  defp damage_target_refusal(caster, %MobState{mob_id: @emperium} = mob, %Definition{
         target_emperium: false
       }) do
    with :ok <- validate_counted_enemy(caster, mob), do: {:error, :skill_not_allowed}
  end

  defp damage_target_refusal(_caster, %MobState{} = mob, _definition),
    do: ensure_skill_vulnerable(mob)

  defp emperium_refuses?(%MobState{mob_id: @emperium}, definition),
    do: not definition.target_emperium

  defp emperium_refuses?(_mob, _definition), do: false

  defp mob_target({:unit, target_id}) do
    case TargetResolver.resolve(target_id) do
      {:ok, _pid, %MobState{} = mob, :mob} -> {:ok, mob}
      _other -> :error
    end
  end

  defp mob_target(_target), do: :error

  @doc """
  Whether the attacker may fight a skill-unit cell with its current skill.
  Reads the stored cell and group without calling their manager.
  """
  @spec skill_unit_enemy?(
          attacker :: Combatant.t(),
          ref :: Ref.t(),
          current_skill :: pos_integer() | nil
        ) ::
          boolean()
  def skill_unit_enemy?(attacker, {:skill_unit, _id} = ref, current_skill) do
    with {:ok, cell} <- CombatTarget.present(ref),
         %Group{} = group <- Storage.get(cell.group_id),
         true <- enemy_cell_kind?(group, cell, current_skill) do
      target = CombatTarget.to_combatant(cell)

      not CombatPermissions.blocked?(attacker, target) and
        not CombatPermissions.immune?(attacker, target)
    else
      _not_enemy -> false
    end
  end

  def skill_unit_enemy?(_attacker, _ref, _current_skill), do: false

  defp enemy_cell_kind?(group, cell, current_skill) do
    if Catalog.flag?(group.skill_id, :is_trap) do
      TrapCombat.targetable?(cell) and
        (is_nil(current_skill) or Catalog.flag?(current_skill, :target_trap))
    else
      group.skill_name == :wz_icewall and current_skill != @claymore_trap
    end
  end

  @doc """
  Why an attack-type skill completing on a skill unit fails before it pays, or
  `nil` when it may strike. Only two kinds of skill unit are targets: a wall
  cell (Ice Wall), and a live trap for a `target_trap` skill. Every other unit
  standing on the map (a used trap, a Pneuma or Safety Wall cell, a fire wall)
  is an invalid target.

  Three skills answer with their own check first, as they would on any unit
  that is no monster, is not undead and faces north: Steal Coin fails, Turn
  Undead fails silently, and Backstab fails silently from the wrong side.
  """
  @spec skill_unit_refusal(map(), term(), Definition.t()) ::
          nil | :invalid_target | :skill_failed | :target_restricted | {:not_ok, :silent}
  def skill_unit_refusal(caster, target, %Definition{} = definition) do
    with true <- attack_type?(definition),
         {:ok, {:skill_unit, id} = ref} <- skill_unit_ref(target),
         true <- CombatTarget.target?(id),
         false <- attackable_unit?(ref, definition) do
      own_refusal(definition, caster, ref) || :invalid_target
    else
      _not_refused -> nil
    end
  end

  defp attackable_unit?({:skill_unit, id} = ref, definition) do
    if TrapCombatTarget.trap?(ref),
      do: definition.target_trap and TrapCombatTarget.targetable?(ref),
      else: match?({:ok, _pid, _cell, :skill_unit}, TargetResolver.resolve(id))
  end

  defp own_refusal(%Definition{name: :rg_stealcoin}, _caster, _ref), do: :skill_failed
  defp own_refusal(%Definition{name: :pr_turnundead}, _caster, _ref), do: {:not_ok, :silent}

  defp own_refusal(%Definition{name: :rg_backstap}, caster, ref) do
    with {:ok, cell} <- CombatTarget.present(ref),
         {:error, reason} <- RgBackstap.check_position(caster, cell) do
      reason
    else
      _in_position -> nil
    end
  end

  defp own_refusal(%Definition{}, _caster, _ref), do: nil

  @doc "Whether a `no_trap_primary` skill is aimed at a trap, used or not."
  @spec trap_primary_refused?(term(), Definition.t()) :: boolean()
  def trap_primary_refused?(target, %Definition{no_trap_primary: true}) do
    case skill_unit_ref(target) do
      {:ok, ref} -> TrapCombatTarget.trap?(ref)
      :error -> false
    end
  end

  def trap_primary_refused?(_target, %Definition{}), do: false

  @doc """
  Whether a party-only or guild-only support skill completing on a skill unit
  fails before it pays. Only an Ice Wall cell can pass that relation check, and
  only when the unit that placed it stands on the caster's side for the skill's
  reach (`Relationship.on_side?/4` under the map's versus rules): the caster
  itself or its party, and for a skill that also reaches the guild, its guild
  or an allied one. Every other skill unit, a trap armed or used included,
  always fails.
  """
  @spec skill_unit_relation_refused?(map(), term(), Definition.t()) :: boolean()
  def skill_unit_relation_refused?(caster, target, %Definition{name: name})
      when name in @party_or_guild_only_support do
    with {:ok, {:skill_unit, id} = ref} <- skill_unit_ref(target),
         true <- CombatTarget.target?(id) do
      not (CombatTarget.ice_wall?(ref) and
             on_support_side?(caster, CombatTarget.placer(ref), name))
    else
      _not_skill_unit -> false
    end
  end

  def skill_unit_relation_refused?(_caster, _target, %Definition{}), do: false

  @doc """
  A monster's party- or guild-only support must still reach the target when the
  cast completes. Self-casts and unrestricted support need no relation check.
  """
  @spec mob_support_allowed?(MobState.t(), Ref.t(), Definition.t()) :: boolean()
  def mob_support_allowed?(%MobState{instance_id: id} = caster, target, %Definition{name: name})
      when name in @party_or_guild_only_support,
      do: target == {:mob, id} or on_support_side?(caster, target, name)

  def mob_support_allowed?(_caster, _target, _definition), do: true

  defp support_reach(name) when name in @party_only_support, do: [:party]
  defp support_reach(_name), do: [:party, :guild]

  defp on_support_side?(caster, target, name) do
    with {type, id} <- target,
         {:ok, {_module, unit, _pid}} <- UnitRegistry.get_unit(type, id) do
      on_side?(caster, unit, support_reach(name))
    else
      _unit_gone -> false
    end
  end

  @doc """
  Whether `target` stands on `caster`'s side with only `sides` counted
  (`Relationship.on_side?/4` under the map's versus rules). A homunculus or a
  player's monster stands in its owner's party and guild.
  """
  @spec on_side?(map(), map(), [:party | :guild]) :: boolean()
  def on_side?(caster, target, sides) do
    Relationship.on_side?(
      caster |> relationship_combatant() |> owner_affiliation(),
      target |> relationship_combatant() |> owner_affiliation(),
      versus_context(Map.get(caster, :map_name)),
      sides
    )
  end

  defp attack_type?(%Definition{target_type: type, name: name}),
    do: type == :target_enemy or name in @attack_type_any

  defp skill_unit_ref({:unit, {:skill_unit, _id} = ref}), do: {:ok, ref}
  defp skill_unit_ref({:unit, id}) when is_integer(id), do: {:ok, {:skill_unit, id}}
  defp skill_unit_ref(_target), do: :error

  @doc """
  Whether a skill completing on `target` fails because the target is an
  invincible player, for a `caster` that is not the target (see
  `castend_refused?/3`).
  """
  @spec castend_refused?(term(), map()) :: boolean()
  def castend_refused?(target, definition), do: castend_refused?(nil, target, definition)

  @doc """
  Whether a skill `caster` (a typed reference) completes on `target` fails
  because the target is an invincible player, or because of a combat ban or
  attack immunity (`castend_banned?/3`). Attack-type skills fail on an
  invincible player, though Lex Divina still reaches a silenced one. Party-only
  and guild-only support skills fail on one unless it is the caster. Every other
  support skill reaches it. Checked when the skill completes, never when its
  cast begins.
  """
  @spec castend_refused?(Ref.t() | nil, term(), map()) :: boolean()
  def castend_refused?(caster, target, definition),
    do: castend_refusal(caster, target, definition) != nil

  @doc """
  Whether a skill `caster` (a typed reference) completing on `target` fails
  because of its master's combat permissions (`CombatPermissions`). An
  attack-type skill fails when the caster's master is banned from the target's
  master or that master is immune to its attacks, though Lex Divina still
  reaches a silenced target. A party-only or guild-only support skill fails on
  another unit whose master the caster's master is banned from. Checked when
  the skill completes, never when its cast begins.
  """
  @spec castend_banned?(Ref.t() | nil, term(), map()) :: boolean()
  def castend_banned?(caster, target, definition),
    do: castend_refusal(caster, target, definition) == :invalid_target

  @doc """
  Why a skill `caster` (a typed reference) completing on `target` fails, from
  one lookup of the target: `:invalid_target` under a combat ban or attack
  immunity (`castend_banned?/3`), else `:target_invincible` on an invincible
  player it may not reach (`castend_refused?/3`), else `nil`.
  """
  @spec castend_refusal(Ref.t() | nil, term(), map()) ::
          :invalid_target | :target_invincible | nil
  def castend_refusal(caster, {:unit, target_id}, %{target_type: type, name: name} = definition)
      when castend_checked(type, name) do
    case TargetResolver.resolve(target_id) do
      {:ok, _pid, state, unit_type} ->
        ref = {unit_type, bare_id(target_id)}

        cond do
          banned?(caster, ref, definition) -> :invalid_target
          invincible_refused?(caster, ref, state, definition) -> :target_invincible
          true -> nil
        end

      _unresolved ->
        nil
    end
  end

  def castend_refusal(_caster, _target, _definition), do: nil

  defp invincible_refused?(caster, {:player, _id} = ref, state, definition),
    do: Invincibility.active?(state) and refused_on_invincible?(caster, ref, definition)

  defp invincible_refused?(_caster, _ref, _state, _definition), do: false

  defp refused_on_invincible?(caster, ref, %{name: name})
       when name in @party_or_guild_only_support,
       do: caster != ref

  defp refused_on_invincible?(_caster, ref, definition),
    do: not silenced_lex_divina?(definition, ref)

  defp banned?(nil, _ref, _definition), do: false

  defp banned?(caster, caster, %{name: name}) when name in @party_or_guild_only_support,
    do: false

  defp banned?(caster, ref, %{name: name}) when name in @party_or_guild_only_support,
    do: CombatPermissions.blocked?(caster_master(caster), ref)

  defp banned?(caster, ref, definition) do
    source = caster_master(caster)

    (CombatPermissions.blocked?(source, ref) or CombatPermissions.immune?(source, ref)) and
      not silenced_lex_divina?(definition, ref)
  end

  defp caster_master({:player, _id} = ref), do: ref

  defp caster_master({type, id} = ref) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} -> relationship_combatant(state)
      {:error, :not_found} -> ref
    end
  end

  defp silenced_lex_divina?(%{id: @lex_divina}, {type, id}),
    do: StatusStorage.has_status?(type, id, :sc_silence)

  defp silenced_lex_divina?(_definition, _ref), do: false

  @doc """
  The units standing in the square of `radius` cells around `{x, y}` on
  `map_name` that are on `caster`'s side (`Relationship.ally?/3` under the map's
  versus rules): itself, its party members, the members of its guild or an
  allied guild, and the homunculi and monsters those players own, which stand on
  their owner's side. Dead units, invincible players and GM-invisible players
  are left out; Hiding and Cloaking do not hide a unit from its own side.
  The caster is a player.
  """
  @spec ground_allies(map(), String.t(), {integer(), integer()}, non_neg_integer()) :: [Ref.t()]
  def ground_allies(caster, map_name, {x, y}, radius) do
    versus = versus_context(map_name)
    side = relationship_combatant(caster)

    map_name
    |> SpatialIndex.units_in_area(x - radius, y - radius, x + radius, y + radius)
    |> Enum.filter(fn {type, _id} = ref ->
      type in [:player, :mob, :homunculus] and ally_in_area?(side, ref, versus)
    end)
  end

  defp ally_in_area?(side, {type, id}, versus) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} ->
        alive?(state) and targetable?(state) and
          Relationship.ally?(
            side,
            state |> relationship_combatant() |> owner_affiliation(),
            versus
          )

      {:error, :not_found} ->
        false
    end
  end

  @doc """
  Whether any target check can pick `unit`, whatever its relationship to the
  checker. An invincible or a GM-invisible player cannot; any other unit can.
  """
  @spec targetable?(map()) :: boolean()
  def targetable?(unit) do
    case relationship_combatant(unit) do
      %Combatant{unit_type: :player} = combatant ->
        not Invincibility.active?(unit) and not invisible?(combatant, target_option(combatant))

      _not_player ->
        true
    end
  end

  @doc "Returns whether `map` is a versus map (`MapFlags.versus?/1`)."
  @spec versus_map?(term()) :: boolean()
  def versus_map?(map_name) when is_binary(map_name), do: MapFlags.versus?(map_name)

  def versus_map?(_map_name), do: false

  @doc """
  Checks whether `caster`'s skill can reach `target` through its concealment.

  At cast begin Hiding, Cloaking and Chase Walk all conceal; at cast end and for
  a splash recipient only Hiding does. A TargetHidden skill reaches through
  Hiding, never through the others. A GM-invisible player is never reached. A
  boss or detector caster sees a concealed player; only a detector sees a
  concealed non-player. A `nil` caster (a ground skill checked without its
  caster) sees nothing concealed. Classic Pressure never reaches a hidden
  target after its cast begins. Unit placement checks only the target's Hiding
  against TargetHidden, whoever the caster is. A caster always reaches itself.

  A frozen target is out of Storm Gust's and Frost Nova's reach, as a frozen or
  petrified one is out of Lex Aeterna's, in every phase. At `:splash` the
  caster must also still be able to act (see `validate_delivery/4`). The
  classic Roki's Weil lock does not block the skill a player is casting from an
  item: that exemption holds only while the item cast itself executes, so a
  later timer delivery of the same skill is locked again.

  Relationship, life and range are other checks' concern.
  """
  @spec validate_skill_use(
          concealment_unit() | nil,
          concealment_unit(),
          Definition.t(),
          skill_use_phase()
        ) :: :ok | {:error, :caster_restricted | :target_restricted | :target_concealed}
  def validate_skill_use(_caster, target, %Definition{} = definition, :unit_place) do
    if hidden?(target_option(target)) and not definition.target_hidden,
      do: {:error, :target_concealed},
      else: :ok
  end

  def validate_skill_use(caster, target, %Definition{} = definition, phase) do
    option = target_option(target)

    cond do
      classic_pressure?(definition) and phase != :cast_begin and hidden?(option) ->
        {:error, :target_concealed}

      splash_check?(phase) and caster_restricted?(caster, definition, :splash) ->
        {:error, :caster_restricted}

      same_unit?(caster, target) ->
        :ok

      true ->
        reach_target(caster, target, option, definition, phase)
    end
  end

  defp reach_target(caster, target, option, definition, phase) do
    cond do
      target_restricted?(target, definition) ->
        {:error, :target_restricted}

      concealed?(caster, target, option, skill_mask(phase, definition)) ->
        {:error, :target_concealed}

      true ->
        :ok
    end
  end

  @doc """
  Checks the caster's own state when its timed cast completes; the target is
  `validate_skill_use/4`'s concern at `:cast_end`.

  A dead monster fails. Stun, freeze, sleep or petrification fails only a
  damage cast: support, self and ground casts still complete, and waiting to
  petrify fails nothing. Silence and the other statuses that only forbid
  starting a cast never fail it here. Playing dead, chanting Battle Chant, a
  Root lock, a performance that does not allow the skill, Hiding without a
  skill usable while hidden and Chase Walk fail it. Classic Roki's Weil fails
  it unless `item?` marks the caster's own item cast.
  """
  @spec validate_cast_completion(concealment_unit(), Definition.t(), boolean()) ::
          :ok | {:error, :caster_restricted}
  def validate_cast_completion(caster, %Definition{} = definition, item? \\ false) do
    if caster_restricted?(caster, definition, {:cast_end, item?}),
      do: {:error, :caster_restricted},
      else: :ok
  end

  @doc """
  Re-checks a skill hit's recipient according to how the hit reached it (see
  `t:delivery/0`), before any damage is calculated.

  A re-checked recipient goes through `validate_skill_use/4` at `:splash`,
  which also refuses a caster that cannot act (a dead monster; stunned, frozen,
  petrified or asleep; playing dead; chanting Battle Chant; Root-locked; under
  classic Loki's Veil; hidden without a skill usable while hidden; chase
  walking) and a frozen recipient of Storm Gust or Frost Nova. An unknown skill
  id is never re-checked.
  """
  @spec validate_delivery(
          concealment_unit(),
          concealment_unit(),
          integer() | Definition.t(),
          delivery()
        ) ::
          :ok
          | {:error,
             :caster_restricted | :target_restricted | :target_concealed | :target_trap_immune}
  def validate_delivery(_caster, _target, _skill, :direct), do: :ok

  def validate_delivery(caster, target, skill_id, delivery) when is_integer(skill_id) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} -> validate_delivery(caster, target, definition, delivery)
      :error -> :ok
    end
  end

  def validate_delivery(caster, target, %Definition{} = definition, :unit) do
    with :ok <- validate_trap_status(definition, target),
         do: validate_skill_use(caster, target, definition, :splash)
  end

  def validate_delivery(caster, target, %Definition{} = definition, {:splash, _} = delivery) do
    if definition.damage_splash and splash_recipient?(target, definition, delivery),
      do: validate_skill_use(caster, target, definition, :splash),
      else: :ok
  end

  def validate_delivery(caster, target, %Definition{} = definition, {:area, primary} = delivery) do
    cond do
      primary?(target, primary) ->
        :ok

      definition.damage_splash and splash_recipient?(target, definition, delivery) ->
        with :ok <- validate_skill_use(nil, target, definition, :splash),
             do: validate_skill_use(caster, target, definition, :splash)

      true ->
        validate_skill_use(nil, target, definition, :splash)
    end
  end

  @doc """
  Whether a hit of `definition` reached `target` as a splash recipient, with
  the skill's animation disabled (see `t:delivery/0`): a target other than the
  primary of an animated splash (never for an NPC skill), or of an area attack
  that keeps its splash animation (every skill but Frost Nova). A direct or
  unit hit never is.
  """
  @spec splash_recipient?(concealment_unit(), Definition.t(), delivery()) :: boolean()
  def splash_recipient?(target, %Definition{} = definition, {:splash, primary}),
    do: not primary?(target, primary) and not definition.is_npc

  def splash_recipient?(target, %Definition{} = definition, {:area, primary}),
    do: not primary?(target, primary) and definition.id != @frost_nova

  def splash_recipient?(_target, _definition, _delivery), do: false

  @doc """
  Whether a ground unit's on-enter effect (a field status, a web, a portal)
  reaches the unit `ref`. An invincible player is never reached. A Hiding unit
  is out of reach unless the skill is TargetHidden; only acquiring the effect
  is gated by Hiding, so a unit that already holds it keeps it while it hides.
  An unknown skill id reaches every other unit.
  """
  @spec placement_reaches?(integer() | Definition.t(), Ref.t()) :: boolean()
  def placement_reaches?(skill_id, ref) when is_integer(skill_id) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} -> placement_reaches?(definition, ref)
      :error -> not Invincibility.active?(ref)
    end
  end

  def placement_reaches?(%Definition{} = definition, {unit_type, unit_id} = ref) do
    not Invincibility.active?(ref) and
      validate_skill_use(
        nil,
        %{unit_type: unit_type, unit_id: unit_id},
        definition,
        :unit_place
      ) == :ok
  end

  defp primary?(%{unit_type: type, unit_id: id}, {type, id}), do: true
  defp primary?(_target, _primary), do: false

  defp splash_check?(:splash), do: true
  defp splash_check?(_phase), do: false

  # The caster's own state at the source's recipient check (`:splash`) or at a
  # timed cast's completion (`{:cast_end, item?}`). A `nil` caster (an area
  # check made without one) carries no state.
  defp caster_restricted?(nil, _definition, _check), do: false

  defp caster_restricted?(%{unit_type: type, unit_id: id}, %Definition{} = definition, check) do
    %{body_state: body_state, effect_state: option} = caster_display(type, id)

    dead_non_player?(type, id) or body_locked?(body_state, definition, check) or
      status_locked?(type, id, definition, item_cast?(type, id, definition, check)) or
      performance_locked?(type, id, definition, check) or
      option_locked?(type, option, definition)
  end

  defp caster_restricted?(_caster, _definition, _check), do: false

  defp body_locked?(body_state, _definition, _check) when body_state in @free_body_states,
    do: false

  defp body_locked?(_body_state, definition, {:cast_end, _item?}), do: damage_cast?(definition)
  defp body_locked?(_body_state, _definition, :splash), do: true

  defp damage_cast?(%Definition{} = definition), do: Definition.cast_type(definition) == :damage

  defp performance_locked?(type, id, %Definition{id: skill_id}, {:cast_end, _item?}),
    do: not StatusInterpreter.performance_allows_skill?(type, id, skill_id)

  defp performance_locked?(_type, _id, _definition, :splash), do: false

  defp status_locked?(type, id, %Definition{id: skill_id}, item_cast?) do
    locked_by?(type, id, :sc_trickdead, skill_id, @trick_dead) or
      locked_by?(type, id, :sc_gospel, skill_id, @gospel) or
      not Root.skill_allowed?(type, id, skill_id) or
      (GameMode.mode() == :pre_renewal and not item_cast? and
         locked_by?(type, id, :sc_rokisweil, skill_id, @adaptation))
  end

  defp item_cast?(_type, _id, _definition, {:cast_end, item?}), do: item?

  defp item_cast?(type, id, %Definition{name: skill_name}, :splash) do
    match?(
      %{invocation: :item, skill: ^skill_name, caster: {^type, ^id}},
      Origin.current()
    )
  end

  defp locked_by?(type, id, status, skill_id, exempt_skill),
    do: skill_id != exempt_skill and StatusStorage.has_status?(type, id, status)

  defp option_locked?(type, option, %Definition{id: skill_id} = definition) do
    (type == :player and hidden?(option) and not definition.allow_when_hidden) or
      ((option &&& Option.id(:chasewalk)) != 0 and skill_id != @chase_walk)
  end

  defp caster_display(type, id) when type in [:player, :mob, :homunculus],
    do: StatusDisplay.spawn_state(type, id)

  defp caster_display(_type, _id), do: %{body_state: 0, effect_state: 0}

  defp dead_non_player?(:player, _id), do: false

  defp dead_non_player?(type, id) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, state, _pid}} -> not Unit.living?(state)
      _missing -> false
    end
  end

  defp target_restricted?(%{unit_type: type, unit_id: id}, %Definition{id: skill_id})
       when skill_id in @freeze_immune_skills,
       do: StatusStorage.has_status?(type, id, :sc_freeze)

  defp target_restricted?(%{unit_type: type, unit_id: id}, %Definition{id: @lex_aeterna}),
    do:
      StatusStorage.has_status?(type, id, :sc_freeze) or
        StatusStorage.has_status?(type, id, :sc_stone)

  defp target_restricted?(_target, _definition), do: false

  @doc """
  Whether an attacker's normal attack can see `target`: Hiding, Cloaking and
  Chase Walk conceal it from anything but a boss or detector, and a GM-invisible
  player from everything.
  """
  @spec attack_visible?(viewer(), concealment_unit()) :: boolean()
  def attack_visible?(attacker, target),
    do: not concealed?(attacker, target, target_option(target), Concealment.conceal_mask())

  defp skill_mask(:cast_begin, definition),
    do: clear_hiding(Concealment.conceal_mask(), definition)

  defp skill_mask(_phase, definition), do: clear_hiding(Option.id(:hide), definition)

  defp clear_hiding(mask, %Definition{target_hidden: true}), do: mask &&& bnot(Option.id(:hide))
  defp clear_hiding(mask, _definition), do: mask

  # No equipment grants perfect hiding, so the source's
  # `perfect_hiding || !detector` is `!detector` here.
  defp concealed?(caster, %{unit_type: :player} = target, option, mask) do
    invisible?(target, option) or
      ((option &&& mask) != 0 and not boss?(caster) and not detector?(caster))
  end

  defp concealed?(caster, _target, option, mask),
    do: (option &&& mask) != 0 and not detector?(caster)

  defp hidden?(option), do: (option &&& Option.id(:hide)) != 0

  defp invisible?(%{unit_id: unit_id}, option) do
    base_option =
      case UnitRegistry.get_unit(:player, unit_id) do
        {:ok, {_module, %PlayerState{option: base}, _pid}} when is_integer(base) -> base
        _missing -> 0
      end

    ((option ||| base_option) &&& Option.id(:invisible)) != 0
  end

  defp target_option(%{unit_type: type, unit_id: id}) when type in [:player, :mob, :homunculus],
    do: StatusDisplay.spawn_state(type, id).effect_state

  defp target_option(_target), do: 0

  defp boss?(%{class: :boss}), do: true
  defp boss?(_caster), do: false

  defp detector?(%{detector: true}), do: true
  defp detector?(_caster), do: false

  defp same_unit?(%{unit_type: type, unit_id: id}, %{unit_type: type, unit_id: id}), do: true
  defp same_unit?(_caster, _target), do: false

  defp classic_pressure?(%Definition{id: @pressure}), do: GameMode.mode() == :pre_renewal
  defp classic_pressure?(_definition), do: false

  defp validate_field_source(
         %Group{
           caster_type: :player,
           caster_id: caster_id,
           map_name: map_name,
           skill_id: skill_id,
           skill_name: skill_name
         },
         %{unit_type: :player, unit_id: caster_id, map_name: map_name}
       )
       when is_binary(map_name) do
    case Map.fetch(@field_skills, skill_id) do
      {:ok, ^skill_name} when not is_nil(skill_name) -> :ok
      _mismatch -> {:error, :invalid_field_source}
    end
  end

  defp validate_field_source(
         %Group{
           caster_type: :mob,
           caster_id: caster_id,
           map_name: map_name,
           skill_id: @tatamigaeshi,
           skill_name: :nj_tatamigaeshi
         },
         %{unit_type: :mob, unit_id: caster_id, map_name: map_name}
       )
       when is_binary(map_name),
       do: :ok

  defp validate_field_source(
         %Group{
           caster_type: :mob,
           caster_id: id,
           map_name: map,
           skill_id: skill,
           skill_name: name
         },
         %{unit_type: :mob, unit_id: id, map_name: map}
       )
       when is_binary(map) and skill in 428..430 do
    if Map.fetch(@field_skills, skill) == {:ok, name},
      do: :ok,
      else: {:error, :invalid_field_source}
  end

  defp validate_field_source(%Group{}, _attacker), do: {:error, :invalid_field_source}

  defp validate_field_target_map(%Group{map_name: map_name}, %{map_name: map_name}), do: :ok
  defp validate_field_target_map(%Group{}, _target), do: {:error, :different_map}

  defp validate_field_self(%Group{field_all_targets: true}, _target), do: :ok

  defp validate_field_self(
         %Group{caster_type: caster_type, caster_id: caster_id},
         %{unit_type: caster_type, unit_id: caster_id}
       ),
       do: {:error, :invalid_target}

  defp validate_field_self(%Group{}, _target), do: :ok

  defp validate_field_relationship(%Group{field_all_targets: true}, attacker, target) do
    if CombatPermissions.blocked?(attacker, target) or CombatPermissions.immune?(attacker, target),
      do: {:error, :invalid_target},
      else: :ok
  end

  defp validate_field_relationship(%Group{}, attacker, target),
    do: validate_enemy(attacker, target)

  defp versus_context(map_name) when is_binary(map_name) do
    cond do
      MapFlags.gvg?(map_name) ->
        {:gvg, MapFlags.get(map_name, :gvg_noparty)}

      MapFlags.get(map_name, :pvp) ->
        {:pvp, MapFlags.get(map_name, :pvp_noparty), MapFlags.get(map_name, :pvp_noguild)}

      true ->
        :off
    end
  end

  defp versus_context(_map_name), do: :off

  defp relationship_combatant(unit) do
    attrs = %{
      unit_id: unit_id(unit),
      unit_type: unit_type(unit),
      party_id: Map.get(unit, :party_id, 0),
      guild_id: Map.get(unit, :guild_id, 0),
      map_name: Map.get(unit, :map_name),
      monster_id: Map.get(unit, :monster_id) || Map.get(unit, :mob_id),
      master_root: master_root(unit),
      summon_kind: Map.get(unit, :summon_kind)
    }

    unit
    |> relationship_roots(attrs)
    |> Combatant.new!()
  end

  defp master_root(%Combatant{master_root: root}), do: root

  defp master_root(%MobState{owner_player_id: owner}) when is_integer(owner),
    do: {:player, owner}

  defp master_root(_unit), do: nil

  # A homunculus or a player's monster stands in its owner's party and guild,
  # and in none once the owner is gone.
  defp owner_affiliation(
         %Combatant{unit_type: type, social_root: {:player, owner_id}} = combatant
       )
       when type in [:homunculus, :mob] do
    {party_id, guild_id} =
      case UnitRegistry.get_unit(:player, owner_id) do
        {:ok, {_module, owner_state, _pid}} ->
          {Map.get(owner_state, :party_id, 0), Map.get(owner_state, :guild_id, 0)}

        {:error, :not_found} ->
          {0, 0}
      end

    %{combatant | party_id: party_id, guild_id: guild_id}
  end

  defp owner_affiliation(combatant), do: combatant

  defp relationship_roots(%{owner_character_id: owner_id}, attrs) do
    Map.merge(attrs, %{social_root: {:player, owner_id}, reward_root: {:player, owner_id}})
  end

  defp relationship_roots(%MobState{owner_player_id: owner_id}, attrs) when is_integer(owner_id),
    do: Map.merge(attrs, %{social_root: {:player, owner_id}, reward_root: nil})

  defp relationship_roots(unit, attrs) do
    case {Map.fetch(unit, :social_root), Map.fetch(unit, :reward_root)} do
      {{:ok, social_root}, {:ok, reward_root}} ->
        Map.merge(attrs, %{social_root: social_root, reward_root: reward_root})

      {:error, :error} ->
        attrs
    end
  end

  defp alive?(%{is_dead: true}), do: false
  defp alive?(%{action_state: :dead}), do: false
  defp alive?(%{hp: hp}) when hp <= 0, do: false
  defp alive?(%{stats: %{current_state: %{hp: hp}}}) when hp <= 0, do: false
  defp alive?(_target), do: true

  defp unit_type(%{unit_type: unit_type}), do: unit_type

  defp unit_type(%{owner_character_id: _owner_character_id, world_gid: _world_gid}),
    do: :homunculus

  defp unit_type(%{character_id: _character_id}), do: :player
  defp unit_type(%{instance_id: _instance_id}), do: :mob

  defp unit_id(%{unit_id: unit_id}), do: unit_id
  defp unit_id(%{owner_character_id: _owner_character_id, world_gid: world_gid}), do: world_gid
  defp unit_id(%{character_id: character_id}), do: character_id
  defp unit_id(%{instance_id: instance_id}), do: instance_id
end
