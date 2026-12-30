defmodule Aesir.Commons.Cluster.EntryRebindTest do
  use ExUnit.Case, async: true

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.InterServer.Schemas.OnlineUser
  alias Aesir.Commons.SessionManager

  test "presence stays visible until the replacement anchor dies" do
    id = System.unique_integer([:positive])
    user = OnlineUser.new(id, "Traveler", :zone_server, id, "source")
    old = start_supervised!({Agent, fn -> nil end}, id: :old, restart: :temporary)
    new = start_supervised!({Agent, fn -> nil end}, id: :new, restart: :temporary)
    assert {:error, :not_found} = SessionManager.rebind_online(id, user, new)
    key = {:online, id}
    entry = start_supervised!({Entry, key: key, value: user, anchor: old})
    anchor_ref = :sys.get_state(entry).anchor_ref
    monitor = Process.monitor(entry)
    parent = self()

    reader =
      Task.async(fn ->
        assert [{^entry, ^user}] = Horde.Registry.lookup(Cluster.registry(), key)
        send(parent, :reading)
        read_until_moved(key, entry)
      end)

    assert_receive :reading
    moved = OnlineUser.put_map(user, "destination")
    assert :ok = SessionManager.rebind_online(id, moved, new)
    Agent.stop(old)
    send(entry, {:DOWN, anchor_ref, :process, old, :normal})
    assert Task.await(reader) == moved
    assert :sys.get_state(entry).value == moved
    Agent.stop(new)
    assert_receive {:DOWN, ^monitor, :process, ^entry, :normal}, 1_000
    assert {:error, :not_found} = SessionManager.get_online_user(id)
  end

  defp read_until_moved(key, entry) do
    assert [{^entry, user}] = Horde.Registry.lookup(Cluster.registry(), key)
    if user.map_name == "source", do: read_until_moved(key, entry), else: user
  end
end
