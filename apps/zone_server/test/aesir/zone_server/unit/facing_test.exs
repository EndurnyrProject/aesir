defmodule Aesir.ZoneServer.Unit.FacingTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Unit.Facing
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    mob = build(:mob_state, dir: 0, deferred_epoch: 3)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    %{mob: mob}
  end

  test "a monster turns in its own session and every view sees the new facing", %{mob: mob} do
    :ok = Facing.request_turn({:mob, mob.instance_id}, 4)

    assert {:noreply, turned} = MobSession.handle_cast(turn_request(), mob)

    assert turned.dir == 4
    assert {:ok, {MobState, %{dir: 4}, _pid}} = UnitRegistry.get_unit(:mob, mob.instance_id)
    assert {:mob, mob.instance_id, 0} in Movement.drain_dirty(mob.map_name)
  end

  test "a turn requested before the monster's last warp or death is dropped", %{mob: mob} do
    :ok = Facing.request_turn({:mob, mob.instance_id}, 4)
    respawned = %{mob | deferred_epoch: mob.deferred_epoch + 1}

    assert {:noreply, ^respawned} = MobSession.handle_cast(turn_request(), respawned)
    assert {:ok, {MobState, %{dir: 0}, _pid}} = UnitRegistry.get_unit(:mob, mob.instance_id)
  end

  defp turn_request do
    assert_received {:"$gen_cast", {:movement, {:turn, _stamp, _dir}} = request}
    request
  end
end
