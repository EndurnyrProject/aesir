defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcSelfdestruction do
  @moduledoc """
  NPC Self Destruction (NPC_SELFDESTRUCTION).

  The caster blows itself up: every unit and trap it can see within five cells
  takes the caster's current HP as Fire misc damage (the shared misc tail: no
  target cards, the skill rates and each target's element; it never misses), a
  hidden one is skipped, and a survivor is knocked back three cells. The caster
  then loses all of its HP without a hit, so it dies with no killer and a
  monster still drops its items and grants its experience.

  Off versus ground, a player strikes their enemies, Homunculus and summons.
  A Marine Sphere strikes its enemies and includes its owner's Homunculus and
  summons while its owner is present. It spares another player's Flora while
  that Flora's owner is present. Other monsters, and any caster on versus
  ground, strike every unit. A summon's damage counts for its owner.

  Whatever the rule, the caster's master never strikes a target its group bans
  it from fighting, nor a target whose master is attack-immune (unless that
  master is its own), nor a spawn-invincible or GM-invisible player.

  Renewal and pre-renewal agree, at all ten levels.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :caster,
    id: 173,
    name: :npc_selfdestruction,
    requires: [],
    display_name: "NPC Self Destruction",
    max_level: 10,
    target_type: :self,
    target_trap: true,
    damage_type: :damage,
    ignore_def_card: true,
    ignore_flee: true,
    damage_kind: :misc,
    element: :fire,
    range: 0,
    knockback: 3,
    splash_radius: 5,
    is_npc: true,
    damage_splash: true

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @impl Active
  def cast(caster, _target, level, definition)
      when is_struct(caster, MobState) or is_struct(caster, PlayerState) do
    hp = current_hp(caster)
    Effect.show(caster, :self, level, definition)

    SkillAttack.execute_misc_splash(
      caster,
      {caster.x, caster.y},
      definition.splash_radius,
      skill_id: definition.id,
      skill_level: level,
      base_damage: hp,
      element: definition.element,
      target_skill_units: true,
      hits_ice_wall: true,
      shoot_range_los: true,
      authorize: permitted(target_rule(caster), master(caster)),
      damage_source: damage_source(caster),
      base_distance: definition.knockback,
      native_requires_survival: true,
      display_type: :attack
    )

    zap(caster, hp)
    {:ok, caster}
  end

  defp current_hp(%MobState{hp: hp}), do: hp
  defp current_hp(%PlayerState{stats: %{current_state: %{hp: hp}}}), do: hp

  defp permitted(rule, source) do
    fn attacker, target ->
      not CombatPermissions.blocked?(source, target) and
        not CombatPermissions.immune?(source, target) and
        Targeting.targetable?(target) and rule.(attacker, target)
    end
  end

  defp master(%PlayerState{character_id: id}), do: {:player, id}

  defp master(%MobState{owner_player_id: owner_id}) when is_integer(owner_id),
    do: {:player, owner_id}

  defp master(%MobState{instance_id: id}), do: {:mob, id}

  defp target_rule(%PlayerState{character_id: owner_id, map_name: map_name}),
    do: versus_rule(map_name, owner_id)

  defp target_rule(%MobState{
         summon_kind: :sphere,
         owner_player_id: owner_id,
         map_name: map_name
       }),
       do: versus_rule(map_name, owner_id)

  defp target_rule(%MobState{}), do: &everyone/2

  defp everyone(_attacker, target), do: not hiding?(target)

  defp versus_rule(map_name, owner_id) do
    if MapFlags.versus?(map_name),
      do: &everyone/2,
      else: fn attacker, target -> enemy_or_own_summon?(attacker, target, owner_id) end
  end

  defp enemy_or_own_summon?(attacker, target, owner_id) do
    not hiding?(target) and
      (target.unit_type == :skill_unit or own_summon?(attacker, target, owner_id) or
         Targeting.enemy?(attacker, target))
  end

  defp hiding?(%{unit_type: :skill_unit}), do: false

  defp hiding?(%{unit_type: unit_type, unit_id: unit_id}),
    do: StatusStorage.has_status?(unit_type, unit_id, :sc_hiding)

  defp own_summon?(attacker, %{unit_type: type, social_root: {:player, owner_id}}, owner_id)
       when type in [:mob, :homunculus] do
    match?(%{unit_type: :player, unit_id: ^owner_id}, attacker) or
      UnitRegistry.unit_exists?(:player, owner_id)
  end

  defp own_summon?(_attacker, _target, _owner_id), do: false

  # The caster is gone by the time its victims log the damage, so a monster
  # names itself (or, as a summon, its owner) explicitly. A trap only ever
  # sees the monster itself, which never wears down its durability.
  defp damage_source(%MobState{instance_id: id, owner_player_id: owner_id})
       when is_integer(owner_id) do
    fn
      :player -> {:player, owner_id}
      :skill_unit -> {:mob, id}
      _target_type -> owner_id
    end
  end

  defp damage_source(%MobState{instance_id: id}), do: fn _target_type -> {:mob, id} end
  defp damage_source(%PlayerState{}), do: nil

  defp zap(caster, hp) when hp > 0 do
    case UnitRegistry.get_unit(unit_type(caster), Active.caster_unit_id(caster)) do
      {:ok, {_module, _state, pid}} -> zap_session(caster, pid, hp)
      {:error, :not_found} -> :ok
    end
  end

  defp zap(_caster, _hp), do: :ok

  defp zap_session(%MobState{}, pid, hp),
    do: MobSession.apply_damage(pid, hp, nil, %{passive?: true})

  defp zap_session(%PlayerState{}, pid, hp),
    do: PlayerSession.apply_damage(pid, hp, nil, %{passive?: true})

  defp unit_type(%MobState{}), do: :mob
  defp unit_type(%PlayerState{}), do: :player
end
