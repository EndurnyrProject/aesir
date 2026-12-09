defmodule Aesir.ZoneServer.Navigation.PortalGraph.BuilderTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.DbTestSetup
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Navigation.Exclusions
  alias Aesir.ZoneServer.Navigation.Flood
  alias Aesir.ZoneServer.Navigation.PortalGraph
  alias Aesir.ZoneServer.Navigation.PortalGraph.Builder
  alias Aesir.ZoneServer.Navigation.PortalGraph.Edge
  alias Aesir.ZoneServer.Npc.Warps

  @moduletag :tmp_dir

  setup %{tmp_dir: root} do
    setup_ets_tables(%{})

    :ok = DbTestSetup.stub_root(root)

    warp_source = write_file(root, mode_path("warps", "fixture.yml"), "[]")
    exclusion_source = write_file(root, "navigation.yml", "[]")
    map_flags_source = write_file(root, "map_flags.yml", "[]")

    scripts_source =
      write_file(root, Layout.rel_path("map_flags/scripts.yml", GameMode.mode()), "[]")

    castle_source = write_file(root, mode_path("castles", "fixture.yml"), "[]")
    map_source = write_file(root, "maps.mcache", "fixture")

    for source <- [
          warp_source,
          exclusion_source,
          map_flags_source,
          scripts_source,
          castle_source,
          map_source
        ] do
      File.touch!(source, 1_000_000)
    end

    :persistent_term.put(Exclusions, MapSet.new())
    :persistent_term.erase(PortalGraph)

    on_exit(fn ->
      :persistent_term.erase(PortalGraph)
      :persistent_term.erase(Exclusions)
      :persistent_term.put(Warps, %{by_map: %{}})
    end)

    {:ok, warp_source: warp_source, exclusion_source: exclusion_source, map_source: map_source}
  end

  test "walk edges carry the weighted flood cost", %{map_source: map_source} do
    cache_map(build(:map_data, name: "nav_start", width: 7, height: 7))
    middle = cache_map(build(:map_data, name: "nav_middle", width: 7, height: 7))
    cache_map(build(:map_data, name: "nav_end", width: 7, height: 7))

    put_warps([
      warp("enter_middle", "nav_start", {1, 1}, "nav_middle", {0, 0}),
      warp("leave_middle", "nav_middle", {4, 2}, "nav_end", {1, 1})
    ])

    graph = Builder.load(map_cache_path: map_source)
    :persistent_term.put(PortalGraph, graph)

    expected =
      Flood.costs(middle, {0, 0}, MapSet.new([{4, 2}]), terrain: :static)[{4, 2}]

    assert [%Edge{kind: :walk, to: "leave_middle", cost: cost}] =
             PortalGraph.edges_from("enter_middle")

    assert_in_delta cost, expected, 1.0e-12
    assert graph.edges["leave_middle"] == []
  end

  test "a blocked landing is nudged to its nearest walkable cell", %{map_source: map_source} do
    cache_map(build(:map_data, name: "nav_start", width: 7, height: 7))

    middle =
      build(:map_data, name: "nav_middle", width: 7, height: 7)
      |> MapData.set_cell(2, 2, GatType.wall())
      |> cache_map()

    cache_map(build(:map_data, name: "nav_end", width: 7, height: 7))

    put_warps([
      warp("blocked_landing", "nav_start", {1, 1}, "nav_middle", {2, 2}),
      warp("middle_exit", "nav_middle", {5, 2}, "nav_end", {1, 1})
    ])

    graph = Builder.load(map_cache_path: map_source)
    [%Edge{kind: :walk, cost: cost}] = graph.edges["blocked_landing"]

    expected =
      Flood.costs(middle, {1, 1}, MapSet.new([{5, 2}]), terrain: :static)[{5, 2}]

    assert_in_delta cost, expected, 1.0e-12
  end

  test "runtime terrain does not change the built graph", %{
    map_source: map_source,
    warp_source: warp_source
  } do
    cache_map(build(:map_data, name: "nav_start", width: 6, height: 4))

    middle =
      for x <- 0..4,
          y <- [0, 2],
          reduce: build(:map_data, name: "nav_middle", width: 6, height: 4) do
        map_data -> MapData.set_cell(map_data, x, y, GatType.wall())
      end
      |> cache_map()

    cache_map(build(:map_data, name: "nav_end", width: 6, height: 4))

    put_warps([
      warp("enter_middle", "nav_start", {1, 1}, "nav_middle", {0, 1}),
      warp("leave_middle", "nav_middle", {4, 1}, "nav_end", {1, 1})
    ])

    without_blocker = Builder.load(map_cache_path: map_source)

    :ok = Cell.put("nav_middle", 2, 1, :ice_wall, 1, blocks_movement: true)
    File.write!(warp_source, "[changed]\n")

    with_blocker = Builder.load(map_cache_path: map_source)

    assert with_blocker.edges == without_blocker.edges
    assert [%Edge{kind: :walk, cost: 4.0}] = with_blocker.edges["enter_middle"]
    refute Map.has_key?(Flood.costs(middle, {0, 1}, MapSet.new([{4, 1}])), {4, 1})
  end

  test "portals touching a statically excluded map are absent", %{map_source: map_source} do
    for map_name <- ["nav_allowed", "nav_hidden", "nav_other"] do
      cache_map(build(:map_data, name: map_name, width: 5, height: 5))
    end

    :persistent_term.put(Exclusions, MapSet.new(["nav_hidden"]))

    put_warps([
      warp("into_hidden", "nav_allowed", {1, 1}, "nav_hidden", {1, 1}),
      warp("out_of_hidden", "nav_hidden", {2, 2}, "nav_other", {1, 1})
    ])

    graph = Builder.load(map_cache_path: map_source)
    :persistent_term.put(PortalGraph, graph)

    assert PortalGraph.exits_on("nav_hidden") == []
    assert PortalGraph.landings_on("nav_hidden") == []
    assert PortalGraph.exits_on("nav_allowed") == []
    assert PortalGraph.landings_on("nav_other") == []
    assert PortalGraph.fetch("into_hidden") == :error
    assert PortalGraph.fetch("out_of_hidden") == :error
  end

  describe "graph cache" do
    setup do
      for name <- ["nav_a", "nav_b"] do
        cache_map(build(:map_data, name: name))
      end

      :ok
    end

    test "unchanged inputs reuse the ETF graph", %{map_source: map_source} do
      put_warps([warp("first", "nav_a", {1, 1}, "nav_b", {1, 1})])

      first = Builder.load(map_cache_path: map_source)

      put_warps([
        warp("first", "nav_a", {1, 1}, "nav_b", {1, 1}),
        warp("second", "nav_b", {2, 2}, "nav_a", {2, 2})
      ])

      second = Builder.load(map_cache_path: map_source)

      assert first == second
      refute Map.has_key?(second.portals, "second")
    end

    test "changing a warp source within the same POSIX second invalidates the cache", %{
      map_source: map_source,
      warp_source: warp_source
    } do
      put_warps([warp("first", "nav_a", {1, 1}, "nav_b", {1, 1})])
      _graph = Builder.load(map_cache_path: map_source)

      put_warps([
        warp("first", "nav_a", {1, 1}, "nav_b", {1, 1}),
        warp("second", "nav_b", {2, 2}, "nav_a", {2, 2})
      ])

      mtime = File.stat!(warp_source, time: :posix).mtime
      File.write!(warp_source, "[changed]\n")
      File.touch!(warp_source, mtime)

      assert File.stat!(warp_source, time: :posix).mtime == mtime

      rebuilt = Builder.load(map_cache_path: map_source)

      assert Map.has_key?(rebuilt.portals, "second")
    end

    test "changing maps.mcache contents invalidates the cache", %{map_source: map_source} do
      put_warps([warp("first", "nav_a", {1, 1}, "nav_b", {1, 1})])
      _graph = Builder.load(map_cache_path: map_source)

      put_warps([
        warp("first", "nav_a", {1, 1}, "nav_b", {1, 1}),
        warp("second", "nav_b", {2, 2}, "nav_a", {2, 2})
      ])

      File.write!(map_source, "changed")

      rebuilt = Builder.load(map_cache_path: map_source)

      assert Map.has_key?(rebuilt.portals, "second")
    end

    test "changing a static exclusion source invalidates the cache", %{
      exclusion_source: exclusion_source,
      map_source: map_source
    } do
      put_warps([warp("first", "nav_a", {1, 1}, "nav_b", {1, 1})])
      _graph = Builder.load(map_cache_path: map_source)

      put_warps([
        warp("first", "nav_a", {1, 1}, "nav_b", {1, 1}),
        warp("second", "nav_b", {2, 2}, "nav_a", {2, 2})
      ])

      File.write!(exclusion_source, "[changed]\n")

      rebuilt = Builder.load(map_cache_path: map_source)

      assert Map.has_key?(rebuilt.portals, "second")
    end

    test "a corrupt ETF cache is rebuilt", %{map_source: map_source, tmp_dir: root} do
      put_warps([warp("first", "nav_a", {1, 1}, "nav_b", {1, 1})])
      _graph = Builder.load(map_cache_path: map_source)

      put_warps([
        warp("first", "nav_a", {1, 1}, "nav_b", {1, 1}),
        warp("second", "nav_b", {2, 2}, "nav_a", {2, 2})
      ])

      File.write!(cache_path(root), "not an external term")

      rebuilt = Builder.load(map_cache_path: map_source)

      assert Map.has_key?(rebuilt.portals, "second")
      assert %{graph: ^rebuilt} = cache_path(root) |> File.read!() |> :erlang.binary_to_term()
    end
  end

  defp cache_path(root) do
    Path.join([root, Layout.rel_path("warps", GameMode.mode()), ".cache", "portal_graph.etf"])
  end

  defp mode_path(domain, file) do
    Path.join(Layout.rel_path(domain, GameMode.mode()), file)
  end

  defp warp(id, map, {x, y}, to_map, {to_x, to_y}) do
    build(:warp, id: id, map: map, x: x, y: y, to_map: to_map, to_x: to_x, to_y: to_y)
  end

  defp put_warps(warps) do
    :persistent_term.put(Warps, %{by_map: Enum.group_by(warps, & &1.map)})
  end

  defp cache_map(map_data) do
    :ets.insert(EtsTable.table_for(:map_cache), {map_data.name, map_data})
    map_data
  end

  defp write_file(root, relative_path, contents) do
    path = Path.join(root, relative_path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, contents)
    path
  end
end
