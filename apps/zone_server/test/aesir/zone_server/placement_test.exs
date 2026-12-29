defmodule Aesir.ZoneServer.PlacementTest do
  # Replaces the node-wide placement cache.
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Placement

  @maps ~w(prontera gl_cas01 gl_knt01 aldeg_cas01 aldeg_cas02 pay_fild01)
  @castles ~w(aldeg_cas01 aldeg_cas02)

  setup do
    on_exit(fn -> Placement.reload(maps: []) end)
  end

  defp load(zone, zones) do
    Placement.reload(config: [zone: zone, zones: zones], maps: @maps, castle_maps: @castles)
  end

  test "expands exact names, patterns, @castles and @world" do
    load("castles", %{"castles" => ["@castles", "gl_*"], "core" => ["prontera", "@world"]})

    assert :ok = Placement.validate!()

    assert Enum.sort(Placement.local_declared()) ==
             ~w(aldeg_cas01 aldeg_cas02 gl_cas01 gl_knt01)

    assert Placement.assignment("gl_knt01") == {:zone, "castles"}
    assert Placement.assignment("prontera") == {:zone, "core"}
    assert Placement.assignment("@world") == {:zone, "core"}
    assert Placement.assignment("pay_fild01") == :auto
    assert Placement.automatic() == ["pay_fild01"]
    refute Placement.automatic_node?()
  end

  test "placed?/1 knows the maps the table was built from and the world unit" do
    load(nil, %{"castles" => ["@castles"]})

    assert Placement.placed?("prontera")
    assert Placement.placed?("aldeg_cas01")
    assert Placement.placed?("@world")
    refute Placement.placed?("made_up_later")
  end

  test "with no table every map is automatic and the node is unnamed" do
    load(nil, %{})

    assert :ok = Placement.validate!()
    assert Placement.zone_name() == nil
    assert Placement.automatic_node?()
    assert Placement.local_declared() == []
    assert Enum.sort(Placement.automatic()) == Enum.sort(["@world" | @maps])
  end

  describe "validate!/0" do
    test "raises when an entry matches no map" do
      load(nil, %{"castles" => ["nowhere_*"]})

      assert_raise ArgumentError, ~r/nowhere_\*.*castles/, &Placement.validate!/0
    end

    test "raises when two zones match the same map" do
      load(nil, %{"a" => ["gl_*"], "b" => ["gl_cas01"]})

      assert_raise ArgumentError, ~r/gl_cas01/, &Placement.validate!/0
    end

    test "raises when a zone lists nothing" do
      load(nil, %{"empty" => []})

      assert_raise ArgumentError, ~r/empty/, &Placement.validate!/0
    end

    test "raises when the zone name is not a key of the table" do
      load("castle", %{"castles" => ["@castles"]})

      assert_raise ArgumentError, ~r/zone "castle" is not in/, &Placement.validate!/0
    end
  end

  describe "owner_among/2" do
    @nodes [:a@host, :b@host, :c@host]

    test "picks the same node whatever the order of nodes" do
      for map <- @maps do
        assert Placement.owner_among(map, @nodes) ==
                 Placement.owner_among(map, Enum.reverse(@nodes))
      end

      assert Placement.owner_among("prontera", []) == nil
    end

    test "removing a node moves only that node's maps" do
      maps = for n <- 1..200, do: "map#{n}"
      survivors = @nodes -- [:b@host]

      for map <- maps, (owner = Placement.owner_among(map, @nodes)) != :b@host do
        assert Placement.owner_among(map, survivors) == owner
      end
    end
  end

  test "the fingerprint changes with the table and not with the map cache" do
    table = %{"castles" => ["@castles"]}
    load(nil, table)
    fingerprint = Placement.fingerprint()

    Placement.reload(config: [zone: nil, zones: table], maps: ["prontera"], castle_maps: [])
    assert Placement.fingerprint() == fingerprint

    load(nil, %{"castles" => ["@castles", "gl_*"]})
    refute Placement.fingerprint() == fingerprint
  end
end
