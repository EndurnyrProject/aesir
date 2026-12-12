defmodule Aesir.ZoneServer.Mmo.Skills.Mage.MgSafetywall do
  @moduledoc """
  Safety Wall (MG_SAFETYWALL). Ground-targeted, no-damage defensive skill-unit.

  A cast ending on a cell that holds a Safety Wall or Pneuma unit fails before
  anything is spent. The wall grants the `sc_safetywall` marker to every unit on its
  cell - allies and the caster included, since it is defensive - when it is
  placed and to each unit that steps onto it, as
  `Aesir.ZoneServer.Mmo.Skills.Shared.CellStatus` describes; stepping off or the
  wall ending removes it. The status blocks short-range physical hits and spends
  the wall's budget, which is shared by the wall rather than held per defender;
  once the budget is exhausted the final hit is still blocked and the wall is
  torn down.

  Renewal: the wall has two budgets and runs out on whichever empties first. It
  blocks `level + 1` hits, and it also holds a damage pool of
  `300 * level + 65 * (INT + base level) + max SP` computed once from the
  caster's stats at placement, so a strong caster's wall survives many small
  hits but a single very large hit still collapses it.

  Pre-renewal: there is no damage pool. The wall simply blocks `level + 1` hits
  of any size and then vanishes, which makes it far stronger against heavy
  hitters and independent of the caster's stats. Its cast is also slower at the
  low levels (4 seconds at level 1) and flattens out at 1 second from level 7,
  against renewal's smooth taper from 3.2 down to 0.32 seconds plus a fixed
  component.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    effect_source: :none,
    id: 12,
    name: :mg_safetywall,
    hit: :multi_hit,
    no_reiteration: true,
    # Mob-castable: this is a ground placement (`Unit.place/4`) that works for any
    # caster. The Blue Gemstone (`item_cost` below) is a player-side catalyst charged
    # by the cost pipeline, not a requirement for the mob ground cast; declaring
    # `[:inventory]` would wrongly refuse the 50 mob rows that cast Safety Wall.
    requires: [],
    display_name: "Safety Wall",
    max_level: 10,
    target_type: :ground,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    element: :ghost,
    hit_interval: 1_000,
    unit_duration: [5000, 10_000, 15_000, 20_000, 25_000, 30_000, 35_000, 40_000, 45_000, 50_000],
    cast_time: [
      renewal: [3200, 2880, 2560, 2240, 1920, 1600, 1280, 960, 640, 320],
      pre_renewal: [4000, 3500, 3500, 2500, 2000, 1500, 1000, 1000, 1000, 1000]
    ],
    fixed_cast_time: [800, 720, 640, 560, 480, 400, 320, 240, 160, 80],
    sp_cost: [30, 30, 30, 35, 35, 35, 40, 40, 40, 40],
    item_cost: [%{id: 717, amount: 1}]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Shared.CellStatus
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Ground

  @doc false
  @spec cast(map(), {:ground, integer(), integer()}, pos_integer(), Definition.t()) ::
          {:ok, map()} | {:ok, map(), :no_consume} | {:error, term()}
  def cast(caster, {:ground, x, y}, level, _definition) do
    case Unit.place(caster, :mg_safetywall, level, {x, y}) do
      {:ok, group} ->
        CellStatus.grant_occupants(group, definition(), :sc_safetywall, grant_params(group))
        {:ok, caster}

      # The reference attempts placement over a Land Protector, then ends the cast
      # silently and skips cast-end requirement consumption, sparing the Blue Gemstone.
      {:error, :land_protector} ->
        {:ok, caster, :no_consume}

      {:error, reason} ->
        if Unit.paid_refusal?(reason), do: {:ok, caster}, else: {:error, reason}
    end
  end

  @impl Ground
  def on_place(%Group{
        center: center,
        level: level,
        caster_type: caster_type,
        caster_id: caster_id
      }) do
    definition = definition()
    {:ok, %{stats: stats}} = UnitRegistry.get_unit_info(caster_type, caster_id)

    {:ok,
     %{
       cells: [center],
       state: %{hits_remaining: level + 1, shield_hp: shield_hp(GameMode.mode(), level, stats)},
       interval: definition.hit_interval,
       duration: Definition.table_at_level(definition.unit_duration, level)
     }}
  end

  @impl Ground
  def schedule(%Group{} = group, _rng), do: {:ok, %{group | next_tick_at: nil}}

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def on_touch(%Group{} = group, mover) do
    CellStatus.grant(group, definition(), :sc_safetywall, grant_params(group), mover)
    {:ok, group}
  end

  @impl Ground
  def on_out(%Group{} = group, {unit_type, unit_id}) do
    StatusInterpreter.remove_status(unit_type, unit_id, :sc_safetywall)
    {:ok, group}
  end

  # The marker lasts the wall's whole lifetime from the moment it is granted.
  defp grant_params(%Group{level: level, group_id: group_id}) do
    [
      val1: level,
      val2: group_id,
      duration: Enum.at(definition().unit_duration, level - 1)
    ]
  end

  @doc """
  The wall's shared damage pool in `mode`, or `nil` when the mode has none.

  Renewal derives the pool from the caster's stats at placement; classic blocks
  purely by hit count, so it has no pool to drain.
  """
  @spec shield_hp(GameMode.t(), non_neg_integer(), map()) :: non_neg_integer() | nil
  def shield_hp(:renewal, level, %{int: int, base_level: base_level, max_sp: max_sp}) do
    300 * level + 65 * (int + base_level) + max_sp
  end

  def shield_hp(:pre_renewal, _level, _stats), do: nil
end
