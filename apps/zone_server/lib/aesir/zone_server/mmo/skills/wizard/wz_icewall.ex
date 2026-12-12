defmodule Aesir.ZoneServer.Mmo.Skills.Wizard.WzIcewall do
  @moduledoc """
  Ice Wall (WZ_ICEWALL). A five-cell, directional, destructible terrain wall.

  Each cell starts with 200 plus 200 per level HP and loses 50 HP every second. The unit
  manager owns the cell mutation, visibility updates, target indexes, and terrain
  cleanup; this skill only describes its placement. A player standing under
  Volcano may not cast it, while a monster's cast has no such row.
  The wall stops movement but permits projectiles.

  Renewal and pre-renewal agree on the wall: 20 SP and a 4 s per level plus 4 s lifetime.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :none,
    id: 87,
    name: :wz_icewall,
    requires: [],
    display_name: "Ice Wall",
    max_level: 10,
    target_type: :ground,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    element: :water,
    hit_interval: 1_000,
    unit_duration: [8_000, 12_000, 16_000, 20_000, 24_000, 28_000, 32_000, 36_000, 40_000, 44_000],
    cast_time: List.duplicate(0, 10),
    fixed_cast_time: List.duplicate(0, 10),
    sp_cost: List.duplicate(20, 10)

  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @behaviour Ground
  @cell_decay 50
  @wall_half 2

  @doc "A player standing under Volcano may not use Ice Wall; the refusal is silent."
  @spec skilluse_check(map(), term(), pos_integer(), struct()) :: :ok | {:error, :status_blocked}
  def skilluse_check(%{character_id: caster_id}, _target, _level, _definition) do
    if StatusStorage.has_status?(:player, caster_id, :sc_volcano),
      do: {:error, :status_blocked},
      else: :ok
  end

  @impl Ground
  def on_place(%Group{center: center, level: level} = group) do
    hp = 200 + 200 * level
    definition = definition()
    cells = Layout.line(center, wall_direction(group), @wall_half)

    {:ok,
     %{
       cells: cells,
       cell_attrs:
         Map.new(cells, fn cell ->
           {cell,
            %{
              hp: hp,
              max_hp: hp,
              flags: [:targetable, :blocks_movement, :icewall],
              state: %{exclusive_terrain: true, no_knockback: true}
            }}
         end),
       state: %{cell_decay: @cell_decay, exclusive_terrain: true},
       path_check: true,
       interval: definition.hit_interval,
       duration: Definition.table_at_level(definition.unit_duration, level)
     }}
  end

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @spec wall_direction(Group.t()) :: {integer(), integer()}
  defp wall_direction(%Group{center: {cx, cy}, origin: {px, py}}) do
    case {sign(cx - px), sign(cy - py)} do
      {0, 0} -> {1, 0}
      {fx, fy} -> {-fy, fx}
    end
  end

  defp wall_direction(%Group{origin: nil}), do: {1, 0}

  @spec sign(integer()) :: -1 | 0 | 1
  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(_), do: 0
end
