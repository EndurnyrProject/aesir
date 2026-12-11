defmodule Aesir.ZoneServer.Unit.Mob.AIStateMachineAttackImmunityTest do
  @moduledoc """
  Verifies that the hard AI ignores attack-immune players at its enemy checks
  (search, retaliation, random target, the attack order) while its kept-target
  check does not: a chased immune player, or their Homunculus, stays the target
  until the next attack order in range refuses it.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @immune 2
  @plain 3
  @banned 4
  @homunculus 501

  setup do
    test_pid = self()

    stub(Interpreter, :can_move?, fn _type, _id -> true end)
    stub(Interpreter, :can_attack?, fn _type, _id -> true end)
    stub(Interpreter, :targetable?, fn _type, _id -> true end)
    stub(Interpreter, :charmed_against?, fn _type, _id, _target_id -> false end)
    stub(MapCache, :get, fn _map -> {:ok, :map_data} end)
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)
    stub(SpatialIndex, :units_in_area, fn _map, _x1, _y1, _x2, _y2 -> [] end)
    stub(Pathfinding, :find_path, fn _map, from, to -> {:ok, line_path(from, to)} end)
    stub(Pathfinding, :find_path, fn _map, from, to, _opts -> {:ok, line_path(from, to)} end)
    stub(Pathfinding, :walk_path, fn _map, from, to -> {:ok, line_path(from, to)} end)
    stub(Pathfinding, :rewalk_path, fn _map, from, to -> {:ok, line_path(from, to)} end)
    stub(Pathfinding, :rewalk_path, fn _map, from, to, _opts -> {:ok, line_path(from, to)} end)

    stub(Combat, :execute_mob_attack, fn _state, target ->
      send(test_pid, {:swing, target})
      :ok
    end)

    stub(UnitRegistry, :combat_flags, fn
      @immune -> MapSet.new([:immune])
      _id -> MapSet.new()
    end)

    stub(UnitRegistry, :get_unit, fn
      :player, id -> {:ok, {PlayerState, %{living_player() | character_id: id}, nil}}
      :homunculus, @homunculus -> {:ok, {HomunculusState, homunculus(), nil}}
    end)

    :ok
  end

  test "an aggressive monster skips an immune player and acquires the one beside them" do
    stub(SpatialIndex, :units_in_area, fn "prontera", _x1, _y1, _x2, _y2 ->
      [{:player, @immune}, {:player, @plain}]
    end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, @immune -> {:ok, {101, 100, "prontera"}}
      :player, @plain -> {:ok, {102, 100, "prontera"}}
    end)

    assert think(mob([:aggressive, :can_attack])).target_ref == {:player, @plain}
  end

  test "a monster keeps chasing an immune player until its next swing is refused" do
    assert_chase_until_refused({:player, @immune})
  end

  test "a monster keeps chasing an immune player's Homunculus until its next swing is refused" do
    assert_chase_until_refused({:homunculus, @homunculus})
  end

  test "a monster struck by an immune player does not fight back" do
    stub(SpatialIndex, :get_unit_position, fn :player, @immune ->
      {:ok, {101, 100, "prontera"}}
    end)

    result = think(%{mob([:can_move, :can_attack]) | attacked_ref: {:player, @immune}})

    assert result.target_ref == nil
    refute_received {:swing, _target}
  end

  test "a random-target monster never swings at an immune player beside it" do
    stub(SpatialIndex, :units_in_area, fn "prontera", _x1, _y1, _x2, _y2 ->
      [{:player, @immune}]
    end)

    stub(SpatialIndex, :get_unit_position, fn
      :player, @immune -> {:ok, {101, 100, "prontera"}}
      :player, @plain -> {:ok, {100, 101, "prontera"}}
    end)

    result =
      think(%{
        mob([:random_target, :can_attack])
        | skill_state: :rush,
          target_ref: {:player, @plain}
      })

    assert result.target_ref == {:player, @plain}
    refute_received {:swing, _target}
  end

  test "a summon keeps chasing a Homunculus its owner may not fight, whatever the Homunculus owner's immunity" do
    target = {:homunculus, @homunculus}

    stub(SpatialIndex, :get_unit_position, fn
      :homunculus, @homunculus -> {:ok, {105, 105, "prontera"}}
      :player, @banned -> {:ok, {100, 100, "prontera"}}
      :mob, 1 -> {:ok, {100, 100, "prontera"}}
    end)

    summon = %{mob([:can_move, :can_attack]) | owner_player_id: @banned, skill_state: :rush}

    for owner_flags <- [MapSet.new(), MapSet.new([:immune])] do
      stub(UnitRegistry, :combat_flags, fn
        @banned -> MapSet.new([:pvp])
        @immune -> owner_flags
        _id -> MapSet.new()
      end)

      assert think(%{summon | target_ref: target}).target_ref == target
    end
  end

  defp assert_chase_until_refused(target) do
    stub_position(target, {105, 105})

    chasing = think(%{mob([:can_move, :can_attack]) | skill_state: :rush, target_ref: target})

    assert {chasing.target_ref, chasing.chase_target} == {target, target}

    stub_position(target, {101, 101})

    refused = think(chasing)

    assert refused.target_ref == nil
    refute_received {:swing, _target}
  end

  defp stub_position({type, id}, {x, y}) do
    stub(SpatialIndex, :get_unit_position, fn
      ^type, ^id -> {:ok, {x, y, "prontera"}}
      :mob, 1 -> {:ok, {100, 100, "prontera"}}
    end)
  end

  defp think(state), do: AIStateMachine.process_ai(state, System.system_time(:millisecond))

  defp mob(modes) do
    mob_data =
      build(:mob_definition,
        level: 25,
        attack_range: 2,
        chase_range: 12,
        modes: modes,
        class: MobMode.class(modes)
      )

    build(:mob_state,
      instance_id: 1,
      mob_data: mob_data,
      skill_state: :idle,
      movement_state: :standing,
      process_pid: self()
    )
  end

  defp living_player, do: %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}

  defp homunculus do
    build(:homunculus_state,
      id: @homunculus,
      owner_character_id: @immune,
      lifecycle: :active,
      hp: 100,
      max_hp: 100,
      world_gid: 9_001,
      map_name: "prontera"
    )
  end

  defp line_path({fx, fy}, {tx, ty}) do
    steps = max(abs(tx - fx), abs(ty - fy))

    Enum.map(1..steps//1, fn i ->
      {fx + sign(tx - fx) * min(i, abs(tx - fx)), fy + sign(ty - fy) * min(i, abs(ty - fy))}
    end)
  end

  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(_n), do: 0
end
