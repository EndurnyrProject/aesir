defmodule Aesir.ZoneServer.Integration.CrossNodePlayersIntegrationTest do
  @moduledoc """
  Real zone applications and clients at the QUIC handler boundary. Run this file alone
  with `--include distributed` and `ERL_FLAGS='-kernel prevent_overlapping_partitions false'`.
  """
  use Aesir.ZoneServer.TwoNodeCase

  import Aesir.TestWait

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net
  alias Aesir.Repo
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdEmergencycall
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: Shops

  test "walking through a portal shows the same departure and arrival as a local warp", %{
    a: a,
    b: b
  } do
    source = player(a, {"prontera", 107, 219})
    local = player(a, {"geffen", 121, 37})
    remote = player(b, {"prt_in", 240, 139})
    traveler = player(a, {"prontera", 107, 219})
    id = traveler.id

    packet(source, %Net.UnitSpawn{gid: ^id})
    warp(traveler, {"geffen", 121, 37})
    packet(traveler, %Net.MapMove{map_name: "geffen"})
    loaded(traveler)
    packet(source, %Net.UnitDespawn{gid: ^id} = left)
    packet(local, %Net.UnitSpawn{gid: ^id, x: 121, y: 37} = arrived)

    warp(traveler, {"prontera", 107, 219})
    packet(traveler, %Net.MapMove{map_name: "prontera"})
    loaded(traveler)
    packet(source, %Net.UnitSpawn{gid: ^id})
    input(traveler, %Net.MoveRequest{dest_x: 107, dest_y: 215})
    moved = follow(traveler, b, "prt_in")
    assert {moved.ack.x, moved.ack.y} == {240, 139}
    packet(source, ^left)
    packet(remote, %Net.UnitSpawn{gid: ^id, x: 240, y: 139} = entered)
    assert %{arrived | x: 240, y: 139, dir: 4} == entered
  end

  test "whisper, party and guild invites, Emergency Call and a recall back", %{a: a, b: b} do
    master = player(a, {"prontera", 150, 150}, item: 714)
    member = player(b, {"prt_in", 240, 139})
    await_player(a, member)
    await_player(b, master)

    input(master, %Net.ChatSend{
      channel: :CHAT_WHISPER,
      whisper_to: member.name,
      text: "come home"
    })

    packet(member, %Net.ChatLine{channel: :CHAT_WHISPER, text: "come home"})

    # The invited player's zone hears of neither group until the end of this block.
    {party, guild} =
      hold_registry(b, fn ->
        input(master, %Net.PartyCreateRequest{name: "East"})
        packet(master, %Net.PartyActionResult{action: "create", success: true})
        input(master, %Net.PartyInviteRequest{target_char_id: member.id})
        packet(member, %Net.PartyInviteNotify{party_id: party})
        input(member, %Net.PartyInviteResponse{party_id: party, accept: true})
        packet(member, %Net.PartyActionResult{action: "invite_response", success: true})
        packet(member, %Net.PartyInfo{party_id: ^party, members: [_, _]})
        input(member, %Net.ChatSend{channel: :CHAT_PARTY, text: "to the party"})
        packet(master, %Net.ChatLine{channel: :CHAT_PARTY, text: "to the party"})

        input(master, %Net.GuildCreateRequest{name: "West"})
        packet(master, %Net.GuildActionResult{action: "create", success: true})
        input(master, %Net.GuildInviteRequest{target_char_id: member.id})
        packet(member, %Net.GuildInviteNotify{guild_id: guild, guild: %{members: [_]}})
        input(member, %Net.GuildInviteResponse{guild_id: guild, accept: true})
        packet(member, %Net.GuildActionResult{action: "invite_response", success: true})
        packet(member, %Net.GuildInfo{guild_id: ^guild, members: [_, _]})
        input(member, %Net.ChatSend{channel: :CHAT_GUILD, text: "to the guild"})
        packet(master, %Net.ChatLine{channel: :CHAT_GUILD, text: "to the guild"})

        assert {:error, :not_found} = :erpc.call(b, PartyManager, :get, [party])
        assert {:error, :not_found} = :erpc.call(b, GuildManager, :get, [guild])
        {party, guild}
      end)

    for {manager, id} <- [{PartyManager, party}, {GuildManager, guild}] do
      {:ok, owner} = :erpc.call(a, manager, :owner, [id])
      assert node(owner) == a
      assert_eventually(fn -> match?({:ok, _}, :erpc.call(b, manager, :get, [id])) end, 5_000)
      assert {:ok, ^owner} = :erpc.call(b, manager, :owner, [id])
    end

    {:ok, skill} = Catalog.by_name(:gd_emergencycall)
    assert {:ok, _} = :erpc.call(a, GdEmergencycall, :cast, [state(master), :self, 1, skill])
    summoned = follow(member, a, "prontera")
    assert abs(summoned.ack.x - 150) <= 1 and abs(summoned.ack.y - 150) <= 1
    await_player(b, summoned)
    {:ok, %{pid: pid}} = :erpc.call(b, Directory, :whereis, [member.id])
    :ok = :erpc.call(b, PlayerSession, :warp, [pid, "prt_in", 240, 139])
    recalled = follow(summoned, b, "prt_in")
    assert %{guild_id: ^guild, party_id: ^party} = state(recalled)
  end

  test "a player who has just logged in can change zone at once", %{a: a, b: b} do
    client = character(a, {"prontera", 150, 150}, [])
    account = client.auth.account_id

    assert_eventually(
      fn -> match?({:ok, _}, :erpc.call(b, SessionManager, :get_session, [account])) end,
      5_000
    )

    moved =
      hold_registry(b, fn ->
        client = login(client, a, "prontera")
        warp(client, {"prt_in", 240, 139})
        follow(client, b, "prt_in")
      end)

    assert %{x: 240, y: 139} = moved.ack

    assert {:ok, %{server_node: ^b}} =
             :erpc.call(a, SessionManager, :get_online_user, [account])
  end

  test "respawn and castle ejection both reach the save point on the other zone", %{a: a, b: b} do
    fallen = player(b, {"prt_in", 240, 139})
    PlayerSession.apply_damage(fallen.pid, 100_000)
    assert state(fallen).stats.current_state.hp == 0
    input(fallen, %Net.Respawn{type: 0})
    revived = follow(fallen, a, "prontera")
    assert %{x: 150, y: 150} = revived.ack
    assert state(revived).stats.current_state.hp > 0

    {:ok, %{id: id, map: map, respawn: {x, y}}} = CastleDb.by_map("prtg_cas01")
    outsider = player(b, {"prt_in", 240, 139})
    warp(outsider, {map, x, y})
    packet(outsider, %Net.MapMove{map_name: ^map})
    loaded(outsider)
    PlayerSession.eject_from_castle(outsider.pid, id, map, 0)
    assert %{x: 150, y: 150} = follow(outsider, a, "prontera").ack
  end

  test "an open shop moves with its vendor and settles a sale on the destination", %{a: a, b: b} do
    vendor =
      player(a, {"prontera", 150, 150},
        item: 501,
        class: 5,
        learned_skills: %{"1" => 9, "36" => 5, "39" => 3, "41" => 1}
      )

    buyer = player(b, {"prt_in", 240, 139})
    id = vendor.id
    input(vendor, %Net.CartMountRequest{mount: true})
    [slot] = Map.keys(state(vendor).inventory)

    input(vendor, %Net.MoveToCartRequest{
      inventory_index: PlayerState.client_index(slot),
      amount: 1
    })

    packet(vendor, %Net.CartItemAdded{nameid: 501})
    input(vendor, %Net.SkillCast{skill_id: 41, level: 1, target_id: id})
    packet(vendor, %Net.VendingSetupReady{setup_id: setup})
    [index] = Map.keys(state(vendor).cart)

    input(vendor, %Net.VendingOpenRequest{
      request_id: 1,
      setup_id: setup,
      title: "Potion",
      entries: [%Net.VendingEntry{cart_index: index, amount: 1, price: 100}]
    })

    packet(vendor, %Net.VendingBoardShown{unit_id: ^id, shop_id: shop})
    assert {:ok, _} = :erpc.call(a, Shops, :get, [id])

    warp(vendor, {"prt_in", 240, 139})
    moved = follow(vendor, b, "prt_in")
    assert :error = :erpc.call(a, Shops, :get, [id])
    assert {:ok, _} = :erpc.call(b, Shops, :get, [id])

    input(buyer, %Net.VendingListRequest{
      request_id: 1,
      vendor_unit_id: id,
      expected_shop_id: shop
    })

    packet(buyer, %Net.VendingList{vendor_unit_id: ^id, items: [%{nameid: 501, index: listing}]})

    input(buyer, %Net.VendingPurchaseRequest{
      request_id: 2,
      vendor_unit_id: id,
      shop_id: shop,
      items: [%Net.VendingBuy{index: listing, amount: 1, expected_unit_price: 100}]
    })

    packet(moved, %Net.VendingSaleReport{nameid: 501, amount: 1, shop_id: ^shop})
    packet(buyer, %Net.ItemAdded{nameid: 501})
    assert Inventory.held_amount(state(buyer).inventory, 501) == 1
    assert :erpc.call(a, Repo, :get!, [Character, buyer.id]).zeny == 400
    assert :erpc.call(a, Repo, :get!, [Character, id]).zeny == 600
  end

  test "after 30 seconds without arrival the ticket expires and a normal login resumes at the destination",
       %{a: a, b: b} do
    client = player(a, {"prontera", 150, 150})
    monitor = Process.monitor(client.pid)
    started = System.monotonic_time(:millisecond)
    warp(client, {"prt_in", 240, 139})
    ticket = redirect(client, b, "prt_in")
    assert_receive {:DOWN, ^monitor, :process, _, :normal}, 35_000
    assert System.monotonic_time(:millisecond) - started >= 30_000

    assert %{last_map: "prt_in", last_x: 240, last_y: 139} =
             :erpc.call(b, Repo, :get!, [Character, client.id])

    assert {:error, :invalid_zone_token} = authenticate(client, b, ticket)
    assert %{x: 240, y: 139} = login(client, b, "prt_in").ack
  end

  test "reselecting mid-transfer displaces the pending writer before a new one starts", %{
    a: a,
    b: b
  } do
    client = player(a, {"prontera", 150, 150})
    monitor = Process.monitor(client.pid)
    observers = observe_writers([a, b], client.id)
    warp(client, {"prt_in", 240, 139})
    pending = redirect(client, b, "prt_in")
    # Hold the writer until the destination has consumed a valid ticket and the
    # second login has asked that same writer to log out behind the export.
    :ok = :sys.suspend(client.pid)

    {arrival, relog} =
      try do
        arrival = Task.async(fn -> authenticate(client, b, pending) end)

        assert_eventually(
          fn ->
            Enum.any?(queued(client.pid), &match?({:"$gen_call", _, {:handoff_export, _}}, &1))
          end,
          3_000
        )

        replacement = select_character(client, a, "prontera")
        relog = Task.async(fn -> authenticate(client, a, replacement) end)
        assert_eventually(fn -> {:logout, :taken_over} in queued(client.pid) end, 3_000)

        assert {:ok, {_, _, original}} =
                 :erpc.call(a, UnitRegistry, :get_unit, [:player, client.id])

        assert original == client.pid
        assert {:error, :not_found} = :erpc.call(b, UnitRegistry, :get_unit, [:player, client.id])
        {arrival, relog}
      after
        :sys.resume(client.pid)
      end

    assert {:ok, _, imported, %Net.EnterAck{x: 240, y: 139}} = Task.await(arrival)
    assert {:error, :map_unavailable} = Task.await(relog)
    assert_receive {:DOWN, ^monitor, :process, _, :normal}, 5_000
    refute :erpc.call(b, Process, :alive?, [imported])
    current = login(client, b, "prt_in")
    await_player(a, current)
    assert {:error, _} = :erpc.call(a, UnitRegistry, :get_unit, [:player, client.id])
    assert {:ok, {_, _, owner}} = :erpc.call(b, UnitRegistry, :get_unit, [:player, client.id])
    assert owner == current.pid

    writers = writers(observers)
    assert Enum.map(writers, & &1.pid) == [client.pid, imported, current.pid]

    for [earlier, later] <- Enum.chunk_every(writers, 2, 1, :discard),
        do: assert(earlier.until < later.since)
  end

  defp queued(pid) do
    {:messages, messages} = :erpc.call(node(pid), Process, :info, [pid, :messages])
    messages
  end

  test "an unavailable destination keeps the traveler in place and selection falls back to the first live city",
       %{a: a} do
    client = player(a, {"prontera", 150, 150})
    warp(client, {"payon", 162, 58})
    assert %{map_name: "prontera", x: 150, y: 150} = state(client)
    stranded = character(a, {"payon", 162, 58}, [])
    assert %{x: 116, y: 73} = login(stranded, a, "prontera").ack

    assert %{last_map: "prontera", last_x: 116, last_y: 73} =
             :erpc.call(a, Repo, :get!, [Character, stranded.id])
  end
end
