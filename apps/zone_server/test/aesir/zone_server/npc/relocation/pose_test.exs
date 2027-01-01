defmodule Aesir.ZoneServer.Npc.Relocation.PoseTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Npc.Relocation.Pose

  test "narrowing precedes map bounds" do
    map = %MapData{name: "wall", xs: 6, ys: 9, cells: :binary.copy(<<1>>, 54)}
    assert Pose.next({0, 0, 5}, 32_768, 65_537, nil, map) == {0, 1, 5}
    assert Pose.next({0, 0, 5}, 10, 12, nil, map) == {5, 8, 5}
    assert Pose.next({0, 0, 5}, 3, 4, nil, map) == {3, 4, 5}
  end

  test "direction survives a move without a heading" do
    assert Pose.facing(1, 10) == 2
    assert Pose.facing(2, nil) == 2
    assert Pose.facing(2, 0) == 0
    assert Pose.facing(1, -1) == 255
  end
end
