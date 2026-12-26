defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.PushSettlementTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    mob = build(:mob_state, x: 10, y: 10)
    :ets.insert(EtsTable.table_for(:map_cache), {mob.map_name, MapData.new(mob.map_name, 40, 40)})
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    %{mob: mob}
  end

  test "stale_push_does_not_stall", %{mob: mob} do
    changed = %{mob | deferred_epoch: mob.deferred_epoch + 1}
    assert {:noreply, ^changed} = push(mob, changed)
    assert_received {:observer, :gone}
    refute_received {:rider, _}
    refute_received {:observer, _}
  end

  test "a resisted push reports the unchanged cell", %{mob: mob} do
    MapFlags.set_runtime(mob.map_name, :gvg, true)
    assert {:noreply, ^mob} = push(mob, mob)
    assert_received {:rider, ^mob}
    assert_received {:observer, ^mob}
    refute_received {:observer, _}
  end

  test "a landing reports the committed cell once", %{mob: mob} do
    assert {:noreply, %{x: 12, y: 10} = landed} = push(mob, mob)
    assert_received {:rider, ^landed}
    assert_received {:observer, ^landed}
    refute_received {:observer, _}
  end

  test "a missing owner refuses the request immediately" do
    assert {:error, :owner_unavailable} =
             Knockback.request_blow(:mob, 999_999, {9, 10}, 2, observer: {__MODULE__, :observer})
  end

  def deferred(kind, outcome) do
    send(self(), {kind, outcome})
    :ok
  end

  defp push(mob, live) do
    assert :ok =
             Knockback.request_blow(:mob, mob.instance_id, {9, 10}, 2,
               stamp: {mob.map_name, mob.deferred_epoch},
               then: {__MODULE__, :rider},
               observer: {__MODULE__, :observer}
             )

    assert_received {:"$gen_cast", {:movement, {:blow, stamp, from, distance, opts}}}
    MovementHandler.handle_blow(stamp, from, distance, opts, live)
  end
end
