defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcEvilland do
  @moduledoc """
  Evil Land heals undead and demon monsters and strikes enemies, including
  undead players, once a second. Each surviving strike risks Blind at 5% per
  level. Healing and damage use the same base: 100 per level, 666 above six.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 670,
    name: :npc_evilland,
    display_name: "Evil Land",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :ground,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 7,
    element: :shadow,
    ignore_element: true,
    ignore_flee: true,
    ignore_def_card: true,
    ignore_devotion: true,
    unhalved_heal_strike: true,
    ignore_target_heal_rate: true,
    no_heal_matk: true,
    hit_interval: 1_000,
    unit_layout: 1,
    unit_range: [5, 5, 5, 5, 5, 5, 5, 5, 5, 13],
    unit_duration: [3900, 4900, 5900, 6900, 7900, 8900, 9900, 10_900, 11_900, 12_900],
    status: :sc_blind,
    duration2: [renewal: [18_000], pre_renewal: [30_000]]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Combat.SkillHeal
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skills.Npc.StatusStrike
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrSanctuary
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Ground
  @behaviour SkillHeal

  @impl SkillHeal
  def heal_base(_caster, level), do: if(level > 6, do: 666, else: 100 * level)

  @impl Ground
  def on_place(group) do
    definition = definition()

    {:ok,
     %{
       cells: Layout.square(group.center, definition.unit_layout),
       state: %{},
       interval: definition.hit_interval,
       duration: Definition.table_at_level(definition.unit_duration, group.level),
       unit_range: Definition.unit_range_at_level(definition, group.level),
       no_overlap: true,
       path_check: true
     }}
  end

  @impl Ground
  def on_interval(group, _now), do: {:ok, group}

  @impl Ground
  defdelegate unit_targets(group, cell, refs), to: PrSanctuary

  @impl Ground
  def on_unit_hit(group, _cell, {type, id} = target, _now) do
    with {:ok, {module, caster, pid}} <- UnitRegistry.get_unit(group.caster_type, group.caster_id),
         {:ok, {victim, state, owner}} <- UnitRegistry.get_unit(type, id) do
      cond do
        type != :player and
            (victim.get_race(state) == :demon or
               RaceModifiers.undead_target?(%{element: victim.get_element(state)})) ->
          heal(group, caster, target, state, owner)

        SplashTargets.eligible([target], module.to_combatant(caster)) != [] ->
          Combat.execute_misc_attack(caster, target,
            skill_id: group.skill_id,
            skill_level: group.level,
            delivery: :unit,
            element: :shadow,
            base_damage:
              SkillHeal.amount(
                SkillHeal.caster(caster),
                target,
                group.skill_id,
                group.level,
                false
              ),
            notify_on_survive:
              {pid, StatusStrike, {:ailment, target, definition(), group.level, 5 * group.level}}
          )

        true ->
          :ok
      end
    end

    {:ok, group}
  end

  defp heal(group, caster, target, %MobState{} = mob, pid) do
    if mob.hp < mob.calculated.max_hp and not MagicDefense.immune?(target) do
      MobSession.heal(
        pid,
        SkillHeal.amount(SkillHeal.caster(caster), target, group.skill_id, group.level, true)
      )
    end
  end

  defp heal(_group, _caster, _target, _state, _pid), do: :ok
end
