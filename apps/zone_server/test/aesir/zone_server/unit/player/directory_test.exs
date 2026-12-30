defmodule Aesir.ZoneServer.Unit.Player.DirectoryTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  defp player(name) do
    id = System.unique_integer([:positive, :monotonic])
    %PlayerState{character_id: id, account_id: id, character_name: name}
  end

  test "only one session registers, and delivery uses the cluster entry" do
    player = player("Receiver")
    id = player.character_id
    assert {:error, :not_online} = Directory.send(id, :offline)
    assert :ok = DirectoryHelpers.receive_as(id)
    assert {:error, :already_online} = Directory.register(player)
    assert :ok = Directory.send(id, :reward)
    assert_received :reward
    refute_received :reward
  end

  test "directory contains only this cluster's identities" do
    player = player("Traveler")
    id = player.character_id
    assert {:ok, _owner} = Directory.register(player)
    assert {:ok, identity} = Directory.by_account(id)

    assert identity == %{
             char_id: id,
             account_id: id,
             name: "Traveler",
             folded: "traveler",
             pid: self()
           }

    other = %{identity | char_id: id + 1, name: "Other", folded: "other"}
    start_supervised!({Entry, key: {:player, "another_world", id + 1}, value: other})
    assert identity in Directory.list()
    refute other in Directory.list()
    assert {:error, :not_online} = Directory.by_name("Other")
    assert {:ok, ^identity} = Directory.whereis(id)
    assert {:error, :not_online} = Directory.view(id)
  end

  test "exact spelling wins, only exact lookup breaks folded ties by id" do
    first = player("Cinder")
    second = player("CINDER")
    assert {:ok, _} = Directory.register(first)
    assert {:ok, %{name: "Cinder"}} = Directory.by_name_prefix("cin")
    assert {:ok, _} = Directory.register(second)
    assert {:ok, %{name: "CINDER"}} = Directory.by_name("CINDER")
    assert {:ok, %{name: "Cinder"}} = Directory.by_name("cinder")
    assert {:ok, %{name: "CINDER"}} = Directory.by_name_prefix("CINDER")
    assert {:error, :ambiguous} = Directory.by_name_prefix("cinder")
    assert {:error, :ambiguous} = Directory.by_name_prefix("Cin")
    assert {:error, :not_online} = Directory.by_name_prefix("CinX")
    assert {:error, :not_online} = Directory.by_name("Cin")
  end

  test "returning player outranks stale forwarding marks" do
    player = player("Back")
    id = player.character_id
    old = start_supervised!({Agent, fn -> nil end})
    :ok = UnitRegistry.mark_moved(id, old)
    assert {:moved, ^old} = Directory.run_here(id, :erlang, :error, [:ran])
    :ok = UnitRegistry.register_player(player, self())
    assert {:ok, %{pid: pid}} = Directory.whereis(id)
    assert pid == self()
    assert Directory.view(id) == {:ok, {player, self()}}
    assert Directory.on_node(id, :erlang, :self, []) == {:ok, self()}
    :ok = UnitRegistry.mark_moved(id, self())
    :ok = UnitRegistry.clear_moved(id, old)
    assert UnitRegistry.moved_to(id) == self()
    :ok = UnitRegistry.clear_moved(id, self())
    assert is_nil(UnitRegistry.moved_to(id))
  end
end
