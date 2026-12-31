defmodule Aesir.ZoneServer.Integration.GmSanctionsTwoZoneIntegrationTest do
  use Aesir.ZoneServer.TwoNodeCase
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.CharacterStatus
  alias Aesir.Factory
  alias Aesir.Net
  alias Aesir.Repo
  alias Aesir.ZoneServer.InterruptedImport
  alias Aesir.ZoneServer.Map.MapManager
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Placement
  require Aesir.TestWait

  test "a muted prisoner serves one minute after transfer and returns to the exact origin", %{
    a: a,
    b: b
  } do
    place_prison([a, b], "east")
    host = player(a, {"prontera", 151, 150}, account: Factory.build(:account, group_id: 99))
    guest = player(a, {"prontera", 150, 150}, name: "Two Words")
    command(host, "mute 3 two words")
    packet(host, %Net.ChatNotice{text: "Two Words: Muted for 3 minute(s)."})
    command(host, "jailfor 1mn Two Words")

    packet(host, %Net.ChatNotice{
      text: "Two Words: Jailed for 1 minute(s). Redirect issued; arrival unconfirmed."
    })

    prisoner = follow(guest, b, "sec_pri")
    await_player(a, prisoner)
    assert state(prisoner).manner == -3
    warp(prisoner, {"prontera", 155, 155})
    assert state(prisoner).map_name == "sec_pri"
    minute(prisoner, :sc_nochat)
    assert state(prisoner).manner == -2
    minute(prisoner, :sc_jailed)
    back = follow(prisoner, a, "prontera")
    assert %{x: 150, y: 150, manner: -2} = state(back)
    command(back, "jailtime")
    packet(back, %Net.ChatNotice{text: "@jailtime failed."})
    command(host, "unmute Two Words")
    packet(back, %Net.ChatNotice{text: "Mute cleared."})
    assert state(back).manner == 0
    GenServer.stop(back.pid)
    GenServer.stop(host.pid)
  end

  test "lost reply never doubles the sanction", %{a: a, b: b} do
    place_prison([a, b], "offline")
    host = player(a, {"prontera", 151, 150}, account: Factory.build(:account, group_id: 99))
    guest = player(b, {"prt_in", 240, 139}, name: "12345")
    await_player(a, guest)
    command(host, "jailfor 4mn 12345")

    packet(host, %Net.ChatNotice{
      text: "12345: Jailed for 4 minute(s). Move failed: map_unavailable."
    })

    assert state(guest).map_name == "prt_in"
    :ok = :sys.suspend(guest.pid)

    try do
      command(host, "jailfor -1mn 12345")
      connection = host.connection
      assert_receive {^connection, %Net.ChatNotice{text: "Sanction outcome unknown."}}, 8_000
    after
      :ok = :sys.resume(guest.pid)
    end

    packet(guest, %Net.ChatNotice{text: "Jailed for 3 minute(s)."})
    command(guest, "jailtime")
    packet(guest, %Net.ChatNotice{kind: :INFO})
    assert %{val1: 3} = :erpc.call(b, StatusStorage, :get_status, [:player, guest.id, :sc_jailed])
    GenServer.stop(guest.pid)
    GenServer.stop(host.pid)
  end

  test "an interrupted import logs out through the relay without serving an extra minute", %{
    a: a,
    b: b
  } do
    place_prison([a, b], "east")
    host = player(a, {"prontera", 151, 150}, account: Factory.build(:account, group_id: 99))
    guest = player(a, {"prontera", 150, 150}, name: "Interrupted")
    command(host, "mute 3 Interrupted")
    packet(guest, %Net.ChatNotice{text: "Muted for 3 minute(s)."})
    command(host, "jailfor 4mn Interrupted")
    redirect(guest, b, "sec_pri")
    source = guest.pid
    ref = Process.monitor(source)
    Node.spawn(b, InterruptedImport, :pull, [source, "sec_pri", self()])

    assert_receive :export_received, 5000
    assert_receive {:DOWN, ^ref, :process, ^source, _}, 5000
    assert %{manner: -3, last_map: "sec_pri"} = :erpc.call(a, Repo, :get!, [Character, guest.id])

    assert %{val1: 4, return_map: "prontera", val2: 150, val3: 150} =
             :erpc.call(a, Repo, :get_by!, [
               CharacterStatus,
               [char_id: guest.id, status_type: "sc_jailed"]
             ])

    GenServer.stop(host.pid)
  end

  defp place_prison(peers, owner) do
    for peer <- peers do
      config = :erpc.call(peer, Application, :fetch_env!, [:zone_server, :placement])
      zones = Map.update!(config[:zones], owner, &["sec_pri" | &1])
      maps = List.flatten(Map.values(zones)) -- ["@world"]

      :ok =
        :erpc.call(peer, Placement, :reload, [
          [config: Keyword.put(config, :zones, zones), maps: maps]
        ])

      :erpc.call(peer, MapManager, :reconcile, [])
    end

    [west, east] = peers
    expected = if owner == "east", do: {:remote, east}, else: :down

    Aesir.TestWait.assert_eventually(
      fn -> :erpc.call(west, Owner, :lookup, ["sec_pri"]) == expected end,
      10_000
    )
  end

  defp minute(client, status) do
    peer = node(client.pid)
    now = :erpc.call(peer, System, :monotonic_time, [:millisecond])
    args = [:player, client.id, status]
    entry = :erpc.call(peer, StatusStorage, :get_status, args)
    :erpc.call(peer, StatusStorage, :update_next_tick, args ++ [now])
    for _ <- 1..2, do: send(client.pid, {:sanction_tick, status, entry.generation, now})
  end

  defp command(client, text), do: input(client, %Net.GmCommand{command: text})
end
