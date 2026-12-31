defmodule Aesir.ZoneServer.Mmo.CompanionDeadlineTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @tag :capture_log
  test "poison still damages a detached homunculus without ending its other statuses" do
    gid = 7001

    hom =
      Factory.build(:homunculus_state,
        world_gid: gid,
        lifecycle: :active,
        owner_session_pid: self(),
        hp: 400,
        max_hp: 400,
        map_name: "prontera",
        x: 100,
        y: 100
      )

    UnitRegistry.register_unit(:homunculus, gid, HomunculusState, hom, self())
    StatusStorage.apply_status(:homunculus, gid, :sc_blessing, duration: 60_000)
    StatusStorage.apply_status(:homunculus, gid, :sc_poison, tick: 1_000, duration: 60_000)
    due = System.monotonic_time(:millisecond) - 1
    StatusStorage.update_status(:homunculus, gid, :sc_poison, &%{&1 | next_tick_at: due})

    UnitRegistry.detach_unit(:homunculus, gid)
    StatusTickManager.handle_info(:tick, %StatusTickManager.State{})

    assert StatusStorage.has_status?(:homunculus, gid, :sc_blessing)

    assert %{tick_count: 1, next_tick_at: next} =
             StatusStorage.get_status(:homunculus, gid, :sc_poison)

    assert next == due + 1_000
    assert_received {:"$gen_cast", {:homunculus, {:apply_damage, ^gid, 4, _, _} = hit}}
    refute UnitRegistry.unit_exists?(:homunculus, gid)

    session = %SessionState{
      connection_pid: self(),
      game_state: %PlayerState{pending_map_load: :warp},
      homunculus: hom
    }

    assert {:noreply, %{homunculus: %{hp: 396}}} = CombatHandler.handle(hit, session)
    refute UnitRegistry.unit_exists?(:homunculus, gid)

    UnitRegistry.release_unit_id(gid, :homunculus)
    StatusStorage.update_status(:homunculus, gid, :sc_poison, &%{&1 | next_tick_at: due})
    StatusTickManager.handle_info(:tick, %StatusTickManager.State{})
    assert StatusStorage.get_unit_statuses(:homunculus, gid) == []
  end
end
