defmodule Aesir.ZoneServer.Unit.Player.CompanionArrivalTest do
  # Supervised sessions use the shared sandbox.
  use Aesir.DataCase, async: false

  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  test "an expiry before MapLoaded ends only that status on the new companion id" do
    %{id: id, account_id: account} = character = Aesir.Factory.insert(:prontera_character)

    :ok =
      SessionManager.create_session(account, %{
        username: "move",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    on_exit(fn -> SessionManager.end_session(account) end)

    {:ok, source} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: self()
      })

    old = System.unique_integer([:positive]) + 60_000_000
    assert UnitRegistry.claim_unit_id(old, :homunculus)

    hom =
      Factory.build(:homunculus_state,
        world_gid: old,
        owner_character_id: id,
        owner_session_pid: source,
        lifecycle: :active,
        map_name: "prontera",
        x: 120,
        y: 100
      )

    StatusStorage.apply_status(:homunculus, old, :sc_blessing, duration: 60_000)
    StatusStorage.apply_status(:homunculus, old, :sc_poison, duration: 60_000)

    :sys.replace_state(source, fn state ->
      Registry.unregister(Aesir.ZoneServer.ProcessRegistry, {:player_session, id})
      ticket = %{node: node(), map: "prontera", ip: "127.0.0.1", port: 5133, token: "token"}
      player = %{state.game_state | pending_map_load: :warp}

      Handoff.begin(%{
        state
        | game_state: player,
          homunculus: hom,
          handoff: %Handoff{ticket: ticket}
      })
    end)

    {:ok, target} =
      PlayerSupervisor.start_player(%{
        char_id: id,
        handoff: %{from: source, map: "prontera"},
        connection_pid: self()
      })

    assert {:ok, _} = PlayerSession.await_import(target)
    gid = :sys.get_state(target).homunculus.world_gid
    refute gid == old

    try do
      StatusStorage.update_status(
        :homunculus,
        gid,
        :sc_poison,
        &%{&1 | expires_at: System.monotonic_time(:millisecond) - 1}
      )

      send(StatusTickManager, :tick)
      :sys.get_state(StatusTickManager)
      refute StatusStorage.has_status?(:homunculus, gid, :sc_poison)
      assert StatusStorage.has_status?(:homunculus, gid, :sc_blessing)
      assert :sys.get_state(target).homunculus.world_gid == gid
      refute UnitRegistry.unit_exists?(:homunculus, gid)
    after
      StatusStorage.export_unit(:homunculus, gid)
      UnitRegistry.release_unit_id(gid, :homunculus)
      :sys.replace_state(target, &%{&1 | homunculus: nil})
      GenServer.stop(target)
    end
  end
end
