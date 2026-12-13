defmodule Aesir.ZoneServer.Mmo.Combat.KnockbackTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "a stamped push request keeps the caller's selection over a newer registry state" do
    mob = build(:mob_state, deferred_epoch: 1)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    Knockback.request_blow(:mob, mob.instance_id, {0, 0}, 2, stamp: {mob.map_name, 0})

    assert_received {:"$gen_cast", {:movement, {:blow, {map_name, 0}, {0, 0}, 2, []}}}
    assert map_name == mob.map_name
  end

  describe "a walking monster a wall keeps from being pushed" do
    # The monster walks north from {10, 10}, past the midpoint of its step; a
    # push away from {9, 10} would move it east, into the wall at {11, 10}.
    setup do
      timer = :erlang.start_timer(60_000, self(), :step)
      step = {HitStop.now() + 10, 200, timer}

      mob =
        build(:mob_state,
          x: 10,
          y: 10,
          movement_state: :moving,
          walk_path: [{10, 11}, {10, 12}],
          pending_step: step
        )

      map = MapData.new(mob.map_name, 40, 40) |> MapData.set_cell(11, 10, GatType.wall())
      :ets.insert(EtsTable.table_for(:map_cache), {mob.map_name, map})
      :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
      %{mob: mob, timer: timer}
    end

    test "stops on its cell without finishing the step", %{mob: mob, timer: timer} do
      assert {:noreply, stopped} = blow(mob, 2)

      assert {stopped.x, stopped.y, stopped.movement_state} == {10, 10, :standing}
      assert {stopped.walk_path, stopped.pending_step} == {[], nil}
      refute Process.read_timer(timer)
    end

    test "walks on when it resists the push on siege ground", %{mob: mob, timer: timer} do
      :ok = MapFlags.set_runtime(mob.map_name, :gvg, true)

      assert {:noreply, ^mob} = blow(mob, 2)
      assert Process.read_timer(timer)
    end

    test "walks on when the request asks for no cells", %{mob: mob, timer: timer} do
      assert {:noreply, ^mob} = blow(mob, 0)
      assert Process.read_timer(timer)
    end

    test "a caster's push reaches it and stops it on its cell", %{mob: mob, timer: timer} do
      assert {:ok, {10, 10}} = Knockback.knockback(:mob, mob.instance_id, 9, 10, 2)
      assert_received {:"$gen_cast", {:movement, {:knockback, 10, 10, map_name, 10, 10}}}

      assert {:noreply, stopped} =
               MovementHandler.handle_knockback(10, 10, map_name, 10, 10, mob)

      assert {stopped.x, stopped.y, stopped.movement_state} == {10, 10, :standing}
      refute Process.read_timer(timer)
    end

    test "a caster's push of no cells never reaches it", %{mob: mob} do
      assert {:ok, {10, 10}} = Knockback.knockback(:mob, mob.instance_id, 9, 10, 0)
      refute_received {:"$gen_cast", _request}
    end

    test "a stale in-place push leaves it walking", %{mob: mob, timer: timer} do
      assert {:noreply, ^mob} = MovementHandler.handle_knockback(10, 9, mob.map_name, 10, 9, mob)
      assert Process.read_timer(timer)
    end
  end

  defp blow(mob, distance) do
    stamp = {mob.map_name, mob.deferred_epoch}
    MovementHandler.handle_blow(stamp, {9, 10}, distance, [], mob)
  end
end
