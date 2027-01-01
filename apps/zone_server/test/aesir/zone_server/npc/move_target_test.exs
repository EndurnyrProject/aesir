defmodule Aesir.ZoneServer.Npc.MoveTargetTest do
  use ExUnit.Case, async: false
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps

  setup do
    for module <- [Registry, Shops, Warps], do: :persistent_term.erase(module)
    on_exit(fn -> for module <- [Registry, Shops, Warps], do: :persistent_term.erase(module) end)
  end

  @tag :capture_log
  test "same cell and name retain two independently addressable destinations" do
    warp = %Warp{
      id: "Portal#west",
      map: "prontera",
      x: 41,
      y: 60,
      to_map: "alberta",
      to_x: 8,
      to_y: 9
    }

    for _ <- 1..2 do
      records =
        MoveTarget.assign(:warp, [{%{warp | to_x: 10}, 2, "1_3_41_60"}, {warp, 1, warp.id}])

      :persistent_term.put(Warps, %{by_map: %{"prontera" => records}})
      assert {:ok, first} = MoveTarget.resolve(warp.id)
      assert {:ok, second} = MoveTarget.resolve("1_3_41_60")
      assert {:ok, %{to_x: 8}} = MoveTarget.base(first)
      assert {:ok, %{to_x: 10}} = MoveTarget.base(second)
      assert elem(first, 1) == Warp.Registry.entity_id(warp)
      assert elem(second, 1) != elem(first, 1)
      assert :not_found = MoveTarget.resolve("Portal")
      assert [10, 8] == Enum.map(records, & &1.to_x)
    end
  end

  @tag :capture_log
  test "all active ids are unique and unaffected hashes survive" do
    lazy = catalog()
    assert lazy != []
    groups = Enum.group_by(lazy, &MoveTarget.gid(%{&1 | gid: nil}))
    ids = Enum.map(lazy, &MoveTarget.gid/1)
    assert length(ids) == MapSet.size(MapSet.new(ids))
    for {id, [p]} <- groups, do: assert(MoveTarget.gid(p) == id)

    for label <- Registry.labels(), {module, gid} <- Registry.entries_for_label(label) do
      assert {:ok, {^module, _}} = Registry.module_for_unit(gid)
    end

    Registry.reload()
    Shops.reload()
    Warps.reload()
    assert lazy == catalog()
  end

  test "a duplicate shop or script has independent identity at the same origin" do
    for {kind, p} <- [
          script: %Placement{unique_name: "P", map: "test", x: 1, y: 2, sprite: 10},
          shop: %Shop{id: "P", map: "test", x: 1, y: 2, sprite: 10, dir: 1}
        ] do
      [a, b] = MoveTarget.assign(kind, [{p, 0, "P"}, {p, 1, "1_0_1_2"}])
      assert MoveTarget.gid(a) != MoveTarget.gid(b)
      assert MoveTarget.gid(a) == MoveTarget.gid(%{a | x: 3})
    end
  end

  defp catalog do
    Enum.map(Registry.entries(), &elem(&1, 1)) ++
      Shop.Registry.entries() ++ List.flatten(Map.values(Warps.all()))
  end
end
