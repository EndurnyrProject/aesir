defmodule Aesir.ZoneServer.Map.OwnerTest do
  # Flips the node-wide locality guard.
  use ExUnit.Case, async: false

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Placement

  defp unique_map, do: "owner_test_#{System.unique_integer([:positive])}"

  defp run_here(map) do
    {:ok, _owner} = Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, map}, nil)
    map
  end

  defp run_elsewhere(map, node) do
    opts = [key: Owner.cluster_key(map), value: %{node: node, zone: nil}, anchor: self()]
    {:ok, _pid} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
    map
  end

  test "lookup/1 answers local, remote and down" do
    here = run_here(unique_map())
    elsewhere = run_elsewhere(unique_map(), :other@host)

    assert Owner.lookup(here) == :local
    assert Owner.local?(here)

    assert Owner.lookup(elsewhere) == {:remote, :other@host}
    refute Owner.local?(elsewhere)

    assert Owner.lookup(unique_map()) == :down
  end

  test "a map name with the .gat suffix is the same map" do
    here = run_here(unique_map())
    elsewhere = run_elsewhere(unique_map(), :other@host)

    assert Owner.local?(here <> ".gat")
    assert Owner.lookup(here <> ".gat") == :local
    assert Owner.lookup(elsewhere <> ".gat") == {:remote, :other@host}
  end

  test "serves?/1 is true for a map that runs here and for a map the placement table does not know" do
    on_exit(fn -> Placement.reload(maps: []) end)
    placed = unique_map()
    Placement.reload(config: [], maps: [placed, "prontera"], castle_maps: [])

    refute Owner.serves?(placed)
    refute Owner.serves?(placed <> ".gat")
    assert Owner.serves?(run_here(placed))
    assert Owner.serves?(unique_map())
  end

  test "a map of another game cluster is not this cluster's map" do
    map = unique_map()

    opts = [
      key: {:map, "another_world", map},
      value: %{node: :other@host, zone: nil},
      anchor: self()
    ]

    {:ok, _pid} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, opts})
    here = run_here(unique_map())

    assert Owner.lookup(map) == :down
    refute MapSet.member?(Owner.registered(), map)
    assert Owner.local?(here, ServerInfo.cluster_id())
    refute Owner.local?(here, "another_world")
  end

  test "registered/0 lists the maps with a cluster entry" do
    elsewhere = run_elsewhere(unique_map(), :other@host)

    assert MapSet.member?(Owner.registered(), elsewhere)
    refute MapSet.member?(Owner.registered(), unique_map())
  end

  test "ensure_local!/1 raises only when the guard is on and the map is not local" do
    on_exit(fn -> Owner.set_guard(false) end)
    here = run_here(unique_map())
    absent = unique_map()

    assert :ok = Owner.ensure_local!(absent)

    :ok = Owner.set_guard(true)

    assert :ok = Owner.ensure_local!(here)
    assert_raise ArgumentError, ~r/#{absent}/, fn -> Owner.ensure_local!(absent) end
  end
end
