defmodule Aesir.ZoneServer.Mmo.Skill.ForcedMovementTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @map "forced_movement_map"

  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    :ok
  end

  describe "plan/4" do
    test "the siege gate refuses castles outside the agit, battlegrounds and Root Twist" do
      caster = %PlayerState{character_id: 4_100, map_name: @map, x: 10, y: 10}

      assert {:ok, %ForcedMovement{x: 14, y: 10}} =
               ForcedMovement.plan(caster, 14, 10, path: :hard, gate: :siege)

      :ok = MapFlags.set_runtime(@map, :gvg_castle, true)

      assert {:error, :restricted} =
               ForcedMovement.plan(caster, 14, 10, path: :hard, gate: :siege)

      assert {:ok, %ForcedMovement{}} = ForcedMovement.plan(caster, 14, 10, path: :hard)

      :ok = MapFlags.set_runtime(@map, :gvg_castle, false)
      :ok = MapFlags.set_runtime(@map, :battleground, true)

      assert {:error, :restricted} =
               ForcedMovement.plan(caster, 14, 10, path: :none, gate: :siege)

      :ok = MapFlags.set_runtime(@map, :battleground, false)
      :ok = StatusStorage.apply_status(:player, 4_100, :sc_sv_roottwist, duration: 60_000)

      assert {:error, :restricted} =
               ForcedMovement.plan(caster, 14, 10, path: :hard, gate: :siege)
    end

    test "a line through a wall is unreachable while the walk around it is allowed" do
      block(12, 10)
      caster = %PlayerState{map_name: @map, x: 10, y: 10}

      assert {:error, :unreachable} = ForcedMovement.plan(caster, 14, 10, path: :line)

      assert {:ok, %ForcedMovement{map_name: @map, x: 14, y: 10, checkpath: true, then: []}} =
               ForcedMovement.plan(caster, 14, 10, path: :hard)
    end

    test "the easy walk is refused when its diagonal leg hits a wall" do
      block(11, 11)
      caster = %PlayerState{map_name: @map, x: 10, y: 10}

      assert {:error, :unreachable} = ForcedMovement.plan(caster, 13, 12, path: :easy)
      assert {:ok, %ForcedMovement{}} = ForcedMovement.plan(caster, 13, 12, path: :hard)
    end

    test "an unchecked move passes through a wall and is marked unchecked" do
      block(12, 10)
      caster = %PlayerState{map_name: @map, x: 10, y: 10}

      assert {:ok, %ForcedMovement{x: 14, y: 10, checkpath: false}} =
               ForcedMovement.plan(caster, 14, 10, path: :none)
    end
  end

  test "death and relocation clear a staged directive" do
    directive = %ForcedMovement{map_name: "prontera", x: 14, y: 17}
    state = %PlayerState{action_state: :idle, pending_forced_movement: directive}

    {:ok, dead} = PlayerState.transition_to(state, :dead, %{})
    assert dead.pending_forced_movement == nil

    relocated = PlayerState.relocate(state, "geffen", 20, 20)
    assert relocated.pending_forced_movement == nil
  end

  test "idle clears a staged forced movement directive" do
    state = %PlayerState{
      action_state: :attacking,
      pending_forced_movement: %ForcedMovement{map_name: "prontera", x: 14, y: 17}
    }

    {:ok, idle} = PlayerState.transition_to(state, :idle, %{})
    assert idle.pending_forced_movement == nil
  end

  defp block(x, y), do: :ok = Cell.put(@map, x, y, :barrier, x * 1_000 + y, blocks_movement: true)

  describe "refused/2" do
    test "an unreachable destination stops the walk and the attack; a restricted move does not" do
      caster = %PlayerState{
        map_name: "prontera",
        x: 10,
        y: 13,
        movement_state: :moving,
        walk_path: [{11, 13}],
        combat_target_id: 5
      }

      assert caster == ForcedMovement.refused(caster, :restricted)

      stopped = ForcedMovement.refused(caster, :unreachable)
      assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
      assert stopped.combat_target_id == nil
    end

    test "a monster on an unreachable destination also stops its walk and its attack" do
      caster =
        build(:mob_state,
          map_name: @map,
          movement_state: :moving,
          walk_path: [{101, 100}],
          attack_target: {:player, 5},
          attack_timer_at: 1_000
        )

      assert caster == ForcedMovement.refused(caster, :restricted)

      stopped = ForcedMovement.refused(caster, :unreachable)
      assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
      assert {stopped.attack_target, stopped.attack_timer_at} == {nil, nil}
    end
  end
end
