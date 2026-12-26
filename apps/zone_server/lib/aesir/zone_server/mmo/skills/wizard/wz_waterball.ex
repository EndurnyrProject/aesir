defmodule Aesir.ZoneServer.Mmo.Skills.Wizard.WzWaterball do
  @moduledoc """
  Water Ball (WZ_WATERBALL) consumes nearby water into an invisible hit sequence.

  A player starts the cast only in a water state (see `WaterState`). At cast end
  every reachable cell of the square around the caster that no Land Protector
  covers becomes a ball: for a player only a cell with map water or a Deluge or
  Hidden Water unit, which it consumes (every such unit on the cell); a monster
  needs no water at all. A player's cell that lost its water before the cast
  ended simply has no ball, with the requirement paid.

  Renewal and pre-renewal agree: 100% plus 30% per level MATK per ball. Renewal
  casts in 0.64 s per level plus a fixed part; pre-renewal in 1 s per level.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 86,
    name: :wz_waterball,
    hit: :multi_hit,
    requires: [],
    dummy_unit: true,
    display_name: "Water Ball",
    max_level: 5,
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :magic,
    element: :water,
    range: 9,
    cast_time: [
      renewal: [640, 1_280, 1_920, 2_560, 3_200],
      pre_renewal: [1000, 2000, 3000, 4000, 5000]
    ],
    fixed_cast_time: [renewal: [160, 320, 480, 640, 800], pre_renewal: []],
    sp_cost: [15, 20, 20, 25, 25]

  alias Aesir.ZoneServer.Map.Cell, as: MapCell
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Layout
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Shared.WaterState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active
  @behaviour Ground

  @interval 150
  @duration 10_000

  @doc """
  A player starts the cast only in a water state; any other caster always may.
  """
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :water_required}
  def begin_attempt(%PlayerState{} = caster, _target, _level, _definition) do
    if WaterState.water?(caster), do: {:ok, caster}, else: {:error, :water_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(%{map_name: map_name, x: x, y: y} = caster, {:unit, target}, level, _definition) do
    {caster_id, caster_type} = caster_ref(caster)

    with {:ok, %{unit_type: target_type}} <- Combat.resolve_combatant(target) do
      # A cell whose water is gone or Land Protected is skipped after the
      # payment without failing the cast, so a refused sequence leaves no ball.
      _registered =
        Manager.register_water_ball_sequence(
          %Group{
            group_id: System.unique_integer([:monotonic, :positive]),
            skill_id: definition().id,
            skill_name: :wz_waterball,
            level: level,
            caster_id: caster_id,
            caster_type: caster_type,
            target_id: target_id(target),
            target_type: target_type,
            map_name: map_name,
            center: {x, y},
            interval: @interval,
            expires_at: System.monotonic_time(:millisecond) + @duration,
            next_tick_at: System.monotonic_time(:millisecond),
            visibility: :none,
            lifecycle_policy: %LifecyclePolicy{on_caster_death: :expire},
            state: %{water_ball_sequence: true}
          },
          candidate_cells(map_name, {x, y}, level)
        )

      {:ok, caster}
    end
  end

  @impl Ground
  def on_place(_group), do: raise("Water Ball sequences are registered by the manager")

  @impl Ground
  def on_interval(%Group{map_name: map_name} = group, _now) do
    with {:ok, caster} <- sequence_caster(group),
         :ok <- living_target(group.target_type, group.target_id),
         {:ok, {target_x, target_y, ^map_name}} <-
           SpatialIndex.get_unit_position(group.target_type, group.target_id),
         true <- LineOfSight.clear?(map_name, group.center, {target_x, target_y}) do
      Origin.report_skill_attack({group.caster_type, group.caster_id}, fn ->
        Combat.apply_skill_unit_damage(
          caster,
          group.target_type,
          group.target_id,
          group.skill_id,
          group.level,
          :water,
          100 + 30 * group.level,
          delivery: :direct
        )
      end)

      {:ok, mark_shot(group, true)}
    else
      false -> {:ok, mark_shot(group, false)}
      {:error, _reason} -> {:expire, group}
      {:ok, {_x, _y, _other_map}} -> {:expire, group}
    end
  end

  defp sequence_caster(%Group{caster_type: :mob, caster_id: id}),
    do: Combat.resolve_combatant(:mob, id)

  defp sequence_caster(%Group{caster_id: id}), do: Combat.resolve_combatant(id)

  defp mark_shot(%Group{state: state} = group, fired?),
    do: %{group | state: Map.put(state, :water_ball_fired, fired?)}

  defp living_target(unit_type, unit_id) do
    with {:ok, {_module, state, _pid}} <- UnitRegistry.get_unit(unit_type, unit_id),
         true <- Unit.living?(state) do
      :ok
    else
      _ -> {:error, :target_dead}
    end
  end

  defp caster_ref(%MobState{instance_id: instance_id}), do: {instance_id, :mob}
  defp caster_ref(%{character_id: character_id}), do: {character_id, :player}

  defp target_id({_unit_type, unit_id}), do: unit_id
  defp target_id(unit_id), do: unit_id

  defp candidate_cells(map_name, center, level) do
    center
    |> Layout.square(water_radius(level))
    |> Enum.filter(fn {x, y} ->
      x > 0 and y > 0 and MapCell.traversable?(map_name, x, y) and
        not Storage.land_protected?(map_name, x, y) and
        LineOfSight.clear?(map_name, {x, y}, center)
    end)
  end

  defp water_radius(1), do: 0
  defp water_radius(level) when level in 2..3, do: 1
  defp water_radius(_level), do: 2
end
