defmodule Aesir.ZoneServer.Unit.Player.MemberDeliveryDistributedTest do
  @moduledoc """
  Party and guild events and chat lines reach the current session of every
  member once, whichever node it runs on, and nobody else.
  """
  use Aesir.DataCase, async: false

  import Aesir.Factory, only: [insert: 2]
  import Aesir.TestWait

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  setup do
    on_exit(&ClusterTestHelper.clear_all/0)
  end

  test "members on one node" do
    check_party(node())
    check_guild(node())
  end

  @tag :distributed
  test "members on two nodes" do
    map = "members_#{System.unique_integer([:positive])}"
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [map])

    check_party(peer)
    check_guild(peer)
  end

  defp check_party(peer) do
    players = insert_players()
    {:ok, %{party_id: id}} = PartyManager.create("Delivery", players.leader)

    check(peer, PartyManager, id, players, fn
      {:updated, state} -> {:party_updated, state}
      {:disbanded, reason} -> {:party_disbanded, id, reason}
    end)
  end

  defp check_guild(peer) do
    players = insert_players()
    {:ok, %{guild_id: id}} = GuildManager.create("Delivery", players.leader)

    check(peer, GuildManager, id, players, fn
      {:updated, state} -> {:guild_updated, state}
      {:disbanded, reason} -> {:guild_disbanded, id, reason}
    end)
  end

  defp check(peer, manager, id, players, event) do
    for member <- [players.remote, players.moved, players.offline],
        do: {:ok, _state} = manager.add_member(id, member)

    online_on(node(), players.moved, :left_behind)

    sessions = [
      online_on(node(), players.leader, :leader),
      online_on(peer, players.remote, :remote),
      online_on(peer, players.outsider, :outsider),
      move_to(peer, players.moved, :moved)
    ]

    await_visible(peer, manager, id, sessions)

    for {publisher, line} <- [{node(), "here"}, {peer, "there"}] do
      :ok = :erpc.call(publisher, manager, :deliver, [id, {:social, {:chat_line, line}}])
      assert_heard([:leader, :moved, :remote], {:chat_line, line})
    end

    hold_registry(peer, fn ->
      {:ok, state} = manager.remove_member(id, players.moved.id)
      assert_heard([:leader, :moved, :remote], event.({:updated, state}))

      {:ok, seen_by_peer} = :erpc.call(peer, manager, :get, [id])
      assert Map.has_key?(seen_by_peer.members, players.moved.id) == (peer != node())

      :ok = :erpc.call(peer, manager, :deliver, [id, {:social, {:chat_line, "private"}}])
      assert_heard([:leader, :remote], {:chat_line, "private"})
    end)

    {:ok, state} = manager.add_member(id, players.outsider)
    assert_heard([:leader, :remote], event.({:updated, state}))

    :ok = manager.disband(id, "over")
    assert_heard([:leader, :outsider, :remote], event.({:disbanded, "over"}))
  end

  # Keeps `peer` on the member list it already has while `fun` runs. This node's
  # own registry cannot be held: the entry waits for it on every change.
  defp hold_registry(peer, fun) when peer == node(), do: fun.()

  defp hold_registry(peer, fun) do
    :ok = :erpc.call(peer, :sys, :suspend, [Cluster.registry()])
    fun.()
    :ok = :erpc.call(peer, :sys, :resume, [Cluster.registry()])
  end

  defp insert_players do
    for tag <- [:leader, :remote, :moved, :offline, :outsider], into: %{} do
      {tag, insert(:starting_character, name: "#{tag}#{System.unique_integer([:positive])}")}
    end
  end

  # A session on `peer` whose messages arrive here as `{tag, message}`.
  defp online_on(peer, character, tag) do
    session = Node.spawn_link(peer, ZonePeer, :report, [self(), tag])
    player = PlayerState.new(character)
    :ok = :erpc.call(peer, DirectoryHelpers, :register_player, [player, session])

    # A peer is stopped with the test, before this runs, and its rows go with it.
    if peer == node(),
      do: on_exit(fn -> UnitRegistry.unregister_player(character.id, session) end)

    {character.id, session}
  end

  # The player's next session takes its directory entry over; the last one stays alive.
  defp move_to(peer, character, tag) do
    session = Node.spawn_link(peer, ZonePeer, :report, [self(), tag])
    key = {:player, ServerInfo.cluster_id(), character.id}
    [{entry, identity}] = Horde.Registry.lookup(Cluster.registry(), key)
    :ok = Entry.rebind(entry, %{identity | pid: session}, session)
    {character.id, session}
  end

  defp await_visible(peer, manager, id, sessions) do
    {:ok, state} = manager.get(id)

    for reader <- [node(), peer] do
      assert_eventually(
        fn ->
          :erpc.call(reader, manager, :get, [id]) == {:ok, state} and
            Enum.all?(sessions, fn {char_id, session} ->
              Enum.any?(
                :erpc.call(reader, Directory, :list, []),
                &(&1.char_id == char_id and &1.pid == session)
              )
            end)
        end,
        20_000
      )
    end
  end

  defp assert_heard(tags, event) do
    for tag <- tags, do: assert_receive({^tag, {:social, ^event}}, 2_000)
    refute_receive {_recipient, _event}, 100
  end
end
