defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjRaigekisai do
  @moduledoc """
  Lightning Strike of Destruction (NJ_RAIGEKISAI) calls lightning down on a
  square field, consuming a Wind Stone.

  The invisible field lives 100 ms, each cell needing a line clear of walls to
  the caster. Its first pass strikes every enemy standing on one of its cells
  once with wind magic. Nothing is struck at placement, and the stone is
  consumed even when no cell survived.

  Renewal: cast on a ground cell up to 9 cells away; the square around that
  cell reaches 1, 1, 2, 2, 3 cells by level; each strike is
  `100 + 100 * level` percent, split into three equal divisions with the total
  floored to a multiple of three. 1.7 seconds of variable cast plus 0.3 fixed.

  Pre-renewal: cast on the caster itself, the square centred on the caster's
  cell and reaching 2, 2, 3, 3, 4 cells by level; each strike is
  `160 + 40 * level` percent as one hit. 4 seconds of variable cast.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 541,
    name: :nj_raigekisai,
    shows_own_effect: true,
    effect_source: :none,
    display_name: "Lightning Strike of Destruction",
    max_level: 5,
    requires: [],
    dummy_unit: true,
    target_type: [renewal: :ground, pre_renewal: :self],
    damage_type: :damage,
    damage_kind: :magic,
    element: :wind,
    range: 9,
    hit_count: [renewal: -3, pre_renewal: 1],
    cast_time: [renewal: List.duplicate(1700, 5), pre_renewal: List.duplicate(4000, 5)],
    fixed_cast_time: [renewal: List.duplicate(300, 5), pre_renewal: []],
    sp_cost: [16, 20, 24, 28, 32],
    item_cost: [%{id: 7523, amount: 1}]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy

  @behaviour Active
  @behaviour Ground

  @interval 1_000
  @lifetime 100

  @impl Active
  def cast(caster, target, level, _definition) do
    case Unit.place(caster, :nj_raigekisai, level, center(caster, target)) do
      {:ok, _group} ->
        {:ok, caster}

      {:error, reason} ->
        if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @doc "How many cells the field reaches from its centre at `level` in `mode`."
  @spec radius(GameMode.t(), pos_integer()) :: pos_integer()
  def radius(:renewal, level), do: Enum.at([1, 1, 2, 2, 3], level - 1)
  def radius(:pre_renewal, level), do: Enum.at([2, 2, 3, 3, 4], level - 1)

  @doc "Percent of the caster's magic attack each enemy on the field takes in `mode`."
  @spec skill_ratio(GameMode.t(), pos_integer()) :: pos_integer()
  def skill_ratio(:renewal, level), do: 100 + 100 * level
  def skill_ratio(:pre_renewal, level), do: 160 + 40 * level

  @impl Ground
  def on_place(%Group{center: center, level: level}) do
    {:ok,
     %{
       cells: Layout.square(center, radius(GameMode.mode(), level)),
       state: %{},
       interval: @interval,
       duration: @lifetime,
       unit_range: 0,
       path_check: true,
       lifecycle_policy: %LifecyclePolicy{on_caster_death: :skip_action}
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{} = group, _cell, refs) do
    case Combat.resolve_combatant(group.caster_type, group.caster_id) do
      {:ok, caster} ->
        enemies = SplashTargets.eligible(refs, caster)
        Enum.filter(refs, &(&1 in enemies))

      {:error, _reason} ->
        []
    end
  end

  @impl Ground
  def on_unit_hit(%Group{level: level} = group, _cell, {unit_type, target_id}, _now) do
    with {:ok, caster} <- Combat.resolve_combatant(group.caster_type, group.caster_id) do
      definition = definition()

      Combat.apply_skill_unit_damage(
        caster,
        unit_type,
        target_id,
        group.skill_id,
        level,
        definition.element,
        skill_ratio(GameMode.mode(), level),
        hit_divisions: Definition.hit_count_at_level(definition, level)
      )
    end

    {:ok, group}
  end

  defp center(_caster, {:ground, x, y}), do: {x, y}
  defp center(caster, _self), do: {caster.x, caster.y}
end
