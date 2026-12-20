defmodule Aesir.ZoneServer.Npc.WarpsVerifierTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory
  import Mimic

  @moduletag :capture_log

  import ExUnit.CaptureLog

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps

  setup :set_mimic_from_context

  defp index(warps_by_map), do: %{by_map: warps_by_map}

  describe "sanitize/1 drops invalid warps without raising" do
    test "drops and warns when a warp's source map is not in MapCache" do
      stub(MapCache, :get, fn "prontera" -> {:error, :not_found} end)

      logs =
        capture_log(fn ->
          assert %{by_map: by_map} =
                   Warps.sanitize(
                     index(%{
                       "prontera" => [
                         build(:warp,
                           map: "prontera",
                           to_map: "izlude",
                           x: 1,
                           y: 1,
                           to_x: 1,
                           to_y: 1
                         )
                       ]
                     })
                   )

          refute Map.has_key?(by_map, "prontera")
        end)

      assert logs =~ ~r/unknown source map "prontera"/
      assert logs =~ "dropping"
    end

    test "drops and warns when a warp's destination map is not in MapCache" do
      stub(MapCache, :get, fn
        "prontera" -> {:ok, MapData.new("prontera", 1, 1)}
        "nowhere" -> {:error, :not_found}
      end)

      logs =
        capture_log(fn ->
          assert %{by_map: by_map} =
                   Warps.sanitize(
                     index(%{
                       "prontera" => [
                         build(:warp, map: "prontera", to_map: "nowhere", x: 1, y: 1)
                       ]
                     })
                   )

          refute Map.has_key?(by_map, "prontera")
        end)

      assert logs =~ ~r/unknown destination map "nowhere"/
      assert logs =~ "dropping"
    end

    test "drops and warns when a warp's own cell is not walkable" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 1, 1)} end)
      stub(MapData, :walkable?, fn %MapData{}, 5, 5 -> false end)

      logs =
        capture_log(fn ->
          assert %{by_map: by_map} =
                   Warps.sanitize(
                     index(%{
                       "prontera" => [build(:warp, map: "prontera", to_map: "izlude", x: 5, y: 5)]
                     })
                   )

          refute Map.has_key?(by_map, "prontera")
        end)

      assert logs =~ ~r/non-walkable cell \(5, 5\)/
      assert logs =~ "dropping"
    end

    test "keeps the walkable warps on a map and only drops the invalid one" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 1, 1)} end)
      stub(MapData, :walkable?, fn %MapData{}, x, _ -> x != 9 end)

      kept = build(:warp, map: "prontera", to_map: "izlude", id: "ok", x: 5, y: 5)
      dropped = build(:warp, map: "prontera", to_map: "izlude", id: "bad", x: 9, y: 9)

      assert %{by_map: %{"prontera" => [%Warp{id: "ok"}]}} =
               Warps.sanitize(index(%{"prontera" => [kept, dropped]}))
    end
  end

  describe "sanitize/1 keeps valid warps, warning on soft issues" do
    test "keeps the warp but warns when its destination cell is not walkable" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 1, 1)} end)

      stub(MapData, :walkable?, fn
        %MapData{}, 1, 1 -> true
        %MapData{}, 9, 9 -> false
      end)

      capture_log(fn ->
        assert %{by_map: %{"prontera" => [%Warp{}]}} =
                 Warps.sanitize(
                   index(%{
                     "prontera" => [
                       build(:warp,
                         map: "prontera",
                         to_map: "izlude",
                         x: 1,
                         y: 1,
                         to_x: 9,
                         to_y: 9
                       )
                     ]
                   })
                 )
      end)
    end

    test "warns when two warps on the same map have intersecting trigger areas" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 1, 1)} end)
      stub(MapData, :walkable?, fn _, _, _ -> true end)

      a = build(:warp, map: "prontera", to_map: "izlude", id: "a", x: 150, y: 20, xs: 1, ys: 1)
      b = build(:warp, map: "prontera", to_map: "izlude", id: "b", x: 151, y: 20, xs: 1, ys: 1)

      capture_log(fn ->
        assert %{by_map: %{"prontera" => [_ | _]}} =
                 Warps.sanitize(index(%{"prontera" => [a, b]}))
      end)
    end

    test "warns only when overlapping triggers lead to different landing cells" do
      stub(MapCache, :get, fn map -> {:ok, MapData.new(map, 10, 10)} end)

      left = build(:warp, id: "left", x: 2, xs: 1)
      middle = build(:warp, id: "middle", x: 4, xs: 1)
      right = build(:warp, id: "right", x: 6, xs: 1, to_x: 1)
      other = build(:warp, id: "other", x: 8, xs: 1, to_x: 1, to_map: "nav_c")
      warps = index(%{left.map => [left, middle, right, other]})

      logs =
        capture_log([level: :warning], fn ->
          assert Warps.sanitize(warps) == warps
        end)

      refute logs =~ ~s(warps "left" and "middle")
      assert logs =~ ~s(warps "middle" and "right")
      assert logs =~ ~s(warps "right" and "other")
    end

    test "does not warn when two warps on the same map do not overlap" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 1, 1)} end)
      stub(MapData, :walkable?, fn _, _, _ -> true end)

      a = build(:warp, map: "prontera", to_map: "izlude", id: "a", x: 10, y: 10, xs: 0, ys: 0)
      b = build(:warp, map: "prontera", to_map: "izlude", id: "b", x: 20, y: 20, xs: 0, ys: 0)

      capture_log(fn ->
        assert %{by_map: %{"prontera" => [_, _]}} =
                 Warps.sanitize(index(%{"prontera" => [a, b]}))
      end)
    end
  end
end
