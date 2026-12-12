defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjTatamigaeshi do
  @moduledoc """
  Improvised Defense (NJ_TATAMIGAESHI) raises a plus of mats around the caster
  for 3000 ms: arms of 1, 2 or 3 cells at levels 1, 2-3 and 4-5, without the
  centre cell. Each cell strikes once, on its first unit-timer pass, every
  enemy standing on it with one weapon hit of `running + 10 * level` percent
  (doubled in renewal) and pushes it away from the caster's current cell (4
  cells in renewal, 3 in pre-renewal); a struck unit is not struck again within
  2000 ms by any Improvised Defense, and a cell is spent after its first pass
  whether it struck or not. Cells need a clear path to the caster.

  When at least one cell is placed, the caster gains Improvised Defense
  (`sc_tatamigaeshi`) for 3000 ms. A cast whose every cell is refused, or that
  Land Protector sweeps away, still spends its 15 SP and starts no status.
  Pre-renewal hits ignore card ATK bonuses. A 3000 ms after-cast delay in both
  modes.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 527,
    name: :nj_tatamigaeshi,
    shows_own_effect: true,
    effect_source: :none,
    requires: [],
    display_name: "Improvised Defense",
    max_level: 5,
    target_type: :self,
    damage_type: :damage,
    damage_kind: :weapon,
    element: :weapon,
    status: :sc_tatamigaeshi,
    knockback: [renewal: 4, pre_renewal: 3],
    ignore_atk_card: [renewal: false, pre_renewal: true],
    sp_cost: List.duplicate(15, 5),
    after_cast_delay: List.duplicate(3_000, 5),
    duration2: List.duplicate(3_000, 5)

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active
  @behaviour Ground

  @lifetime 3_000
  @interval 2_000

  @impl Active
  def cast(caster, _target, level, definition) do
    case Unit.place(caster, :nj_tatamigaeshi, level, {caster.x, caster.y}) do
      {:ok, _group} ->
        protect(caster, level, definition)
        {:ok, caster}

      {:error, reason} ->
        if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @impl Ground
  def on_place(%Group{center: center, level: level}) do
    {:ok,
     %{
       cells: cells(center, level),
       state: %{},
       interval: @interval,
       duration: @lifetime,
       unit_range: 0,
       no_overlap: true,
       single_pass: true,
       path_check: true
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case UnitRegistry.get_unit(group.caster_type, group.caster_id) do
      {:ok, {module, caster, _pid}} ->
        SplashTargets.eligible(refs, module.to_combatant(caster), field: group)

      {:error, :not_found} ->
        []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{} = group, _cell, target, _now) do
    with {:ok, {_module, caster, _pid}} <-
           UnitRegistry.get_unit(group.caster_type, group.caster_id) do
      SkillAttack.execute_field_skill_attack(caster, target, group,
        skill_id: group.skill_id,
        skill_level: group.level,
        skill_ratio: skill_ratio(group.level),
        base_distance: definition().knockback,
        skip_range: true,
        splash_recipient: true
      )
    end

    {:ok, group}
  end

  @doc """
  The hit's running ratio: `10 * level` joins the running value, and renewal
  doubles the whole of it.
  """
  @spec skill_ratio(pos_integer()) :: DamageCalculator.skill_ratio()
  def skill_ratio(level) do
    factor = if GameMode.mode() == :renewal, do: 2, else: 1
    {:running, fn running -> (running + 10 * level) * factor end}
  end

  defp cells({x, y}, level) do
    arm = arm(level)
    offsets = Enum.reject(-arm..arm, &(&1 == 0))
    Enum.map(offsets, &{x + &1, y}) ++ Enum.map(offsets, &{x, y + &1})
  end

  defp arm(1), do: 1
  defp arm(level) when level <= 3, do: 2
  defp arm(_level), do: 3

  defp protect(caster, level, definition) do
    adapter = Caster.for(caster)
    caster_id = adapter.id(caster)
    unit_type = adapter.unit_type(caster)

    StatusInterpreter.apply_status(unit_type, caster_id, :sc_tatamigaeshi,
      val1: level,
      caster_id: caster_id,
      source_type: unit_type,
      duration: Definition.table_at_level(definition.duration2, level)
    )
  end
end
