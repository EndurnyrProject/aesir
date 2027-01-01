defmodule Aesir.ZoneServer.Npc.RelocationServicesTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.ZoneServer.Factory
  alias Aesir.Net.NpcBuyRequest
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcShopHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Shop, as: ShopCore

  setup :set_mimic_from_context

  defp install(catalog, rows) do
    original = :persistent_term.get(catalog, nil)
    :persistent_term.put(catalog, %{by_map: %{"prontera" => rows}})

    on_exit(fn ->
      Relocation.clear_map("prontera")

      if original,
        do: :persistent_term.put(catalog, original),
        else: :persistent_term.erase(catalog)
    end)
  end

  test "a moved vendor rechecks range without replacing stock" do
    shop = %Shop{
      id: "Tools",
      map: "prontera",
      x: 10,
      y: 10,
      dir: 4,
      sprite: 85,
      items: [%{nameid: 501, price: 50}]
    }

    install(Shops, [shop])
    gid = MoveTarget.gid(shop)
    stub(ShopCore, :build_open, fn _, _ -> {[], []} end)
    stub(ShopCore, :compute_buy, fn _, _, _ -> flunk("out of range") end)
    player = build(:player_state, map_name: "prontera", x: 10, y: 10)
    state = build(:session_state, game_state: player, connection_pid: self())
    assert {:noreply, %{npc_shop: ^gid} = opened} = NpcShopHandler.open_window(state, shop)
    assert :ok = Relocation.move({:shop, gid, "prontera"}, 80, 80, nil)
    assert {:ok, %{x: 80} = live} = Shop.Registry.fetch(gid)
    assert live.items == shop.items
    assert {:ok, ^live} = Shop.Registry.by_cell("prontera", 80, 80)
    assert :error = Shop.Registry.by_cell("prontera", 10, 10)
    assert {:noreply, ^state} = NpcShopHandler.open_window(state, live)
    assert {:noreply, %{npc_shop: nil}} = NpcShopHandler.buy(opened, %NpcBuyRequest{unit_id: gid})
  end

  test "moving an entrance preserves destination and overlap order" do
    a = %Warp{
      id: "one",
      map: "prontera",
      x: 20,
      y: 20,
      xs: 2,
      ys: 1,
      to_map: "alberta",
      to_x: 3,
      to_y: 4,
      trigger_on_hidden: true
    }

    b = %{a | id: "two", gid: 0x4000_0000, trigger_on_hidden: false}
    install(Warps, [a, b])
    gid = MoveTarget.gid(a)
    player = build(:player_state, map_name: "prontera", x: 22, y: 21)
    assert TouchHandler.warp_underfoot(player) == a
    assert :ok = Relocation.move({:warp, gid, "prontera"}, 50, 50, 5)
    assert TouchHandler.warp_underfoot(player) == b
    moved = %{a | gid: gid, x: 50, y: 50, dir: 5}
    assert {:ok, ^moved} = Warps.fetch(gid)
    assert TouchHandler.warp_underfoot(%{player | x: 52, y: 51}) == moved
    assert TouchHandler.warp_underfoot(%{player | x: 53, y: 51}) == nil
  end
end
