defmodule Aesir.ZoneServer.Unit.RemoteRecipientsDistributedTest do
  @moduledoc """
  Chat, invites, GM grants and area broadcasts whose recipient's session runs on
  another node.
  """
  use Aesir.DataCase, async: false

  import Aesir.Factory, only: [build: 2, insert: 2]
  import Aesir.TestWait

  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.ChatLine
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.ChatSend
  alias Aesir.Net.GuildActionResult
  alias Aesir.Net.GuildInviteNotify
  alias Aesir.Net.GuildInviteRequest
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyInviteNotify
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.Item
  alias Aesir.ZoneServer.Gm.Commands.Rentitem
  alias Aesir.ZoneServer.Gm.Commands.RepairAll
  alias Aesir.ZoneServer.Gm.Commands.Zeny
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.ChatHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed

  setup_all do
    map = "observed_#{System.unique_integer([:positive])}"
    %{peer: ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [map]), map: map}
  end

  setup do
    on_exit(&ClusterTestHelper.clear_all/0)
  end

  defp player(name) do
    id = System.unique_integer([:positive, :monotonic])
    %PlayerState{character_id: id, account_id: id, character_name: name}
  end

  defp state_for(%PlayerState{} = player),
    do: %SessionState{game_state: player, connection_pid: self()}

  # A session on the peer whose client's packets arrive here as `{tag, packet}`.
  defp online_on(peer, player, tag) do
    test = self()
    connection = spawn_link(fn -> client(test, tag) end)

    session =
      ZonePeer.start_session(peer, %SessionState{game_state: player, connection_pid: connection})

    await_online(player.character_id, session)
    session
  end

  # A player of the peer whose session never handles anything.
  defp silent_on(peer, player) do
    session = Node.spawn(peer, Process, :sleep, [:infinity])
    :ok = :erpc.call(peer, DirectoryHelpers, :register_player, [player, session])
    await_online(player.character_id, session)
    session
  end

  defp await_online(id, session) do
    assert_eventually(fn -> match?({:ok, %{pid: ^session}}, Directory.whereis(id)) end, 20_000)
  end

  defp client(test, tag) do
    receive do
      {:send, _channel, {_type, packet}} -> send(test, {tag, packet})
    end

    client(test, tag)
  end

  defp whisper(sender, name) do
    chat = %ChatSend{channel: :CHAT_WHISPER, text: "psst", whisper_to: name}
    {:noreply, _state} = ChatHandler.handle_chat(chat, state_for(sender))
  end

  # The inviter's session receives the peer's answer as a message.
  defp hear_answer(state) do
    assert_receive {:social, {:answered, _ref, _result} = answer}, 2_000
    {:noreply, state} = SocialHandler.info(answer, state)
    state
  end

  test "a whisper prefers the exact spelling, then the lowest id, and reports nobody", %{
    peer: peer
  } do
    sender = player("Whisperer")
    name = "Eira#{System.unique_integer([:positive])}"
    online_on(peer, player(name), :first)
    online_on(peer, player(String.upcase(name)), :second)

    whisper(sender, String.upcase(name))
    assert_receive {:second, %ChatLine{text: "psst", sender_name: "Whisperer"}}, 2_000
    whisper(sender, String.downcase(name))
    assert_receive {:first, %ChatLine{text: "psst"}}, 2_000
    refute_received {_tag, %ChatLine{}}

    for _copy <- 1..2, do: assert_received({:send, :world, {:chat_line, %ChatLine{}}})
    whisper(sender, name <> "x")
    assert_received {:send, :world, {:chat_notice, %ChatNotice{kind: :ERROR}}}
    refute_received {:send, :world, {:chat_line, _line}}
  end

  test "a party invite is taken or refused by the session on the other node", %{peer: peer} do
    leader = insert(:starting_character, name: "Farleader")
    {:ok, %{party_id: party_id}} = PartyManager.create("Farparty", leader)
    target = insert(:starting_character, name: "Farguest")
    session = online_on(peer, PlayerState.new(target), :guest)
    state = state_for(PlayerState.new(leader))

    by_name = %PartyInviteRequest{target_char_id: 0, target_name: "farguest"}
    {:noreply, state} = PartyHandler.handle_invite_request(by_name, state)
    refute_received {:send, :gameplay, {:party_action_result, _early}}
    state = hear_answer(state)

    assert_receive {:guest, %PartyInviteNotify{party_id: ^party_id, inviter_name: "Farleader"}},
                   2_000

    assert_received {:send, :gameplay,
                     {:party_action_result,
                      %PartyActionResult{success: true, target_name: "Farguest"}}}

    by_id = %PartyInviteRequest{target_char_id: target.id, target_name: ""}
    {:noreply, state} = PartyHandler.handle_invite_request(by_id, state)
    state = hear_answer(state)

    assert_received {:send, :gameplay,
                     {:party_action_result,
                      %PartyActionResult{success: false, error: :ALREADY_IN_PARTY}}}

    refute_received {:guest, %PartyInviteNotify{}}

    true = Process.exit(session, :kill)
    assert_eventually(fn -> Directory.whereis(target.id) == {:error, :not_online} end, 20_000)
    {:noreply, _state} = PartyHandler.handle_invite_request(by_id, state)

    assert_received {:send, :gameplay,
                     {:party_action_result,
                      %PartyActionResult{success: false, error: :TARGET_OFFLINE}}}
  end

  test "a guild invite is taken or refused by the session on the other node", %{peer: peer} do
    master = insert(:starting_character, name: "Farmaster")
    {:ok, %{guild_id: guild_id}} = GuildManager.create("Farguild", master)
    target = insert(:starting_character, name: "Farrecruit")
    online_on(peer, PlayerState.new(target), :recruit)
    state = state_for(PlayerState.new(master))

    by_id = %GuildInviteRequest{target_char_id: target.id, target_name: ""}
    {:noreply, state} = GuildHandler.handle_invite_request(by_id, state)
    state = hear_answer(state)
    assert_receive {:recruit, %GuildInviteNotify{guild_id: ^guild_id}}, 2_000
    assert_received {:send, :gameplay, {:guild_action_result, %GuildActionResult{success: true}}}

    by_name = %GuildInviteRequest{target_char_id: 0, target_name: "farRECRUIT"}
    {:noreply, state} = GuildHandler.handle_invite_request(by_name, state)
    hear_answer(state)

    assert_received {:send, :gameplay,
                     {:guild_action_result,
                      %GuildActionResult{success: false, error: :GUILD_ERR_ALREADY_IN_GUILD}}}
  end

  test "a session that never answers is given up after the wait, once", %{peer: peer} do
    leader = insert(:starting_character, name: "Patient")
    {:ok, _party} = PartyManager.create("Patience", leader)
    target = insert(:starting_character, name: "Silent")
    session = silent_on(peer, PlayerState.new(target))

    {:noreply, state} =
      PartyHandler.handle_invite_request(
        %PartyInviteRequest{target_char_id: target.id, target_name: ""},
        state_for(PlayerState.new(leader))
      )

    assert_receive {:social, {:unanswered, ref} = unanswered}, 7_000
    {:noreply, state} = SocialHandler.info(unanswered, state)

    assert_received {:send, :gameplay,
                     {:party_action_result,
                      %PartyActionResult{success: false, error: :TARGET_OFFLINE}}}

    assert {:noreply, ^state} = SocialHandler.info({:answered, ref, :ok}, state)
    refute_received {:send, :gameplay, _late}

    assert {:messages, [{:social, {:request, :party_invite, _invite, _reply_to}}]} =
             :erpc.call(peer, Process, :info, [session, :messages])
  end

  test "Zeny, items, a rental and repairs from a GM change the target on the other node", %{
    peer: peer
  } do
    ZonePeer.use_database(peer)
    name = "Grantee #{System.unique_integer([:positive])}"
    row = build(:starting_character, name: name, zeny: 500)
    %{id: id} = character = :erpc.call(peer, Repo, :insert!, [row])
    broken = %InventoryItem{char_id: id, nameid: 1_201, amount: 1, identify: 1, attribute: 1}
    inventory = %{0 => :erpc.call(peer, Repo, :insert!, [broken])}
    session = online_on(peer, %{PlayerState.new(character) | inventory: inventory}, :grantee)

    ctx = %{game_state: player("Granter"), connection_pid: self()}
    [first, second] = name |> String.downcase() |> String.split()

    assert {:ok, _reply} = Zeny.execute(["5", first, second], ctx)
    assert {:ok, _reply} = Item.execute(["501", "2", "#{id}"], ctx)
    assert {:ok, _reply} = RepairAll.execute([first, second], ctx)
    assert {:error, "Player not online"} = RepairAll.execute([second], ctx)
    assert :ok = Rentitem.execute(["1201", "3600", first, second], ctx)

    # The rental's outcome comes back as a message, once the grants before it ran.
    assert_receive {:"$gen_cast", {:send_packet, %ChatNotice{kind: :INFO, text: rented}}}, 5_000
    assert rented =~ name

    # `{item, amount, broken flag, rented?}`
    expected = [{501, 2, 0, false}, {1_201, 1, 0, false}, {1_201, 1, 0, true}]
    target = :sys.get_state(session).game_state
    assert target.zeny == 505
    assert target.inventory |> Map.values() |> carried() == expected
    assert peer |> :erpc.call(Persistence, :load_inventory, [id]) |> carried() == expected
    assert_eventually(fn -> :erpc.call(peer, Repo, :get, [Character, id]).zeny == 505 end)
  end

  defp carried(items),
    do: Enum.sort(for i <- items, do: {i.nameid, i.amount, i.attribute, i.expire_time != nil})

  describe "an area of a map another node runs" do
    setup %{map: map} do
      down = "#{map}_down"
      :ok = Placement.reload(config: [], maps: [map, down], castle_maps: [])
      # A read of this node's spatial tables for either map raises.
      Owner.set_guard(true)

      on_exit(fn ->
        Owner.set_guard(false)
        Placement.reload(maps: [])
      end)

      %{down: down}
    end

    test "its owner picks the observers and each hears it once", %{peer: peer, map: map} do
      [near, far, excluded] =
        for {tag, x} <- [near: 12, far: 40, excluded: 10] do
          observer = player("Observer#{System.unique_integer([:positive])}")
          online_on(peer, observer, tag)
          id = observer.character_id
          :erpc.call(peer, SpatialIndex, :add_player, [id, x, 10, map])
          on_exit(fn -> :erpc.call(peer, SpatialIndex, :remove_unit, [:player, id]) end)
          observer
        end

      assert_eventually(fn -> Owner.lookup(map) == {:remote, peer} end, 20_000)

      line = %ChatLine{text: "crossing"}
      opts = [exclude_id: excluded.character_id]
      assert :ok = Broadcast.to_in_range(map, 10, 10, 5, line, opts)
      assert_receive {:near, ^line}, 2_000
      refute_receive {_tag, ^line}, 200

      # Out of range, but still reached by id.
      for id <- [far.character_id, near.character_id], do: Broadcast.to_player(id, line)
      assert_receive {:far, ^line}, 2_000
      assert_receive {:near, ^line}, 2_000
      refute_receive {_tag, ^line}, 200
    end

    test "nothing is sent for a map no node runs", %{down: down} do
      assert Owner.lookup(down) == :down
      assert :ok = Broadcast.to_in_range(down, 10, 10, 5, %ChatLine{text: "nobody"})
    end
  end
end
