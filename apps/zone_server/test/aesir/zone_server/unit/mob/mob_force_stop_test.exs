defmodule Aesir.ZoneServer.Unit.Mob.MobForceStopTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.Net.MoveStop
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement

  setup :set_mimic_from_context

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn "prontera", _x, _y, _range, packet ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)

    stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
    :ok
  end

  defp force_stop(state), do: MobSession.handle_cast({:movement, :force_stop}, state)

  test "a forced stop halts a walking mob on its cell and fixes its position" do
    walking = %{
      MobState.set_path(mob(), [{101, 100}, {102, 100}])
      | pending_step: HitStop.schedule({:movement, :tick}, 50)
    }

    {:noreply, stopped} = force_stop(walking)

    assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
    assert {stopped.x, stopped.y} == {100, 100}
    assert_received {:broadcast, %MoveStop{gid: 1, x: 100, y: 100}}
    refute_receive {:timeout, _timer, {:movement, :tick}}, 100
  end

  test "a forced stop fixes a standing mob's position too" do
    {:noreply, stopped} = force_stop(mob())

    assert stopped.movement_state == :standing
    assert_received {:broadcast, %MoveStop{gid: 1, x: 100, y: 100}}
  end

  test "a dead mob is left alone" do
    dead = %{mob() | is_dead: true, hp: 0}

    assert {:noreply, ^dead} = force_stop(dead)
    refute_received {:broadcast, _packet}
  end

  defp mob do
    spawn_ref = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5000,
      spawn_area: %SpawnArea{x: 100, y: 100}
    }

    MobState.new(1, TestMob.definition(), spawn_ref, "prontera", 100, 100)
  end
end
