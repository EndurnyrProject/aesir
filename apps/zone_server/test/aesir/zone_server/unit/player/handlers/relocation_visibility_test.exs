defmodule Aesir.ZoneServer.Unit.Player.Handlers.RelocationVisibilityTest do
  use ExUnit.Case, async: false
  import Aesir.ZoneServer.Factory
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Guide do
    use Aesir.ZoneServer.Npc,
      spawn: [%{name: "Moving Guide", map: "prontera", x: 30, y: 30, sprite: 85}]

    @impl true
    def on_talk(ctx), do: ctx
  end

  setup do
    Registry.reload([Guide])
    {:ok, {_, gid, _} = target} = MoveTarget.resolve("Moving Guide")

    player =
      build(:player_state,
        map_name: "prontera",
        x: 30,
        y: 30,
        character_id: 712_431,
        visible_npcs: MapSet.new([gid])
      )

    UnitRegistry.register_player(player, self())
    SpatialIndex.add_unit(:player, player.character_id, 30, 30, "prontera")

    on_exit(fn ->
      SpatialIndex.remove_unit(:player, player.character_id)
      UnitRegistry.unregister_player(player.character_id)
      Registry.reload([])
      :persistent_term.erase(Registry)
    end)

    %{
      state: build(:session_state, game_state: player, connection_pid: self()),
      gid: gid,
      target: target
    }
  end

  defp refresh(state) do
    assert_receive {:"$gen_cast", {:npc, {:relocated, _, _, _}} = msg}
    {:noreply, next} = PlayerSession.handle_cast(msg, state)
    next
  end

  test "a stationary observer sees only the latest pose after two moves", %{
    state: state,
    gid: gid,
    target: target
  } do
    for x <- [31, 32], do: assert(:ok == Relocation.move(target, x, 30, 4))
    assert gid in refresh(state).game_state.visible_npcs
    assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^gid}}}
    assert_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid, x: 32, dir: 4}}}
    refute_received {:"$gen_cast", {:send_packet, %UnitSpawn{x: 31}}}
    away = put_in(state.game_state.map_name, "alberta")
    assert refresh(away) == away
    :ok = Relocation.move(target, 33, 30, 4)
    UnitRegistry.unregister_player(state.game_state.character_id)
    assert refresh(state) == state
    refute_received {:"$gen_cast", {:send_packet, _}}
  end

  test "a hidden move stays hidden and a later arrival sees the sign and display", %{
    state: state,
    gid: gid,
    target: target
  } do
    on_exit(fn ->
      :ets.delete(:npc_session_flags, gid)
      :ets.delete(:npc_display_overrides, gid)
      WaitingRoom.delete(gid)
    end)

    :ets.insert(:npc_session_flags, {gid, true, true, false})
    :ok = Relocation.move(target, 31, 31, 5)
    hidden = refresh(state)
    refute gid in hidden.game_state.visible_npcs
    refute_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid}}}
    :ets.delete(:npc_session_flags, gid)
    :ets.insert(:npc_display_overrides, {gid, 85, "Greeter", 0})
    :ok = WaitingRoom.create(gid, "Room", 3, 0, nil, 0, 1, 99)
    visible = MovementHandler.handle_visibility_update(hidden.game_state)
    assert gid in visible.visible_npcs

    assert_received {:"$gen_cast",
                     {:send_packet, %UnitSpawn{gid: ^gid, x: 31, dir: 5, name: "Greeter"}}}

    assert_received {:"$gen_cast", {:send_packet, %{title: "Room"}}}
  end

  test "moving away removes a direct reveal even before the next visibility scan", %{
    state: state,
    gid: gid,
    target: target
  } do
    # A reveal broadcasts a spawn without inserting the GID in the player's scan set.
    revealed = put_in(state.game_state.visible_npcs, MapSet.new())
    :ok = Relocation.move(target, 100, 100, nil)
    assert refresh(revealed) == revealed
    assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^gid}}}
  end

  test "old and new audiences receive the right presentation", %{
    state: state,
    gid: gid,
    target: target
  } do
    :ok = Relocation.move(target, 100, 100, nil)
    gone = refresh(state)
    refute gid in gone.game_state.visible_npcs
    assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^gid}}}
    refute_received {:"$gen_cast", {:send_packet, %UnitSpawn{}}}
    :ok = Relocation.move(target, 30, 30, 1)
    assert gid in refresh(gone).game_state.visible_npcs
    assert_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid, dir: 1}}}
    shop = %Shop{id: "shop", map: "prontera", x: 50, y: 50, dir: 4, sprite: 85}
    warp = %Warp{id: "warp", map: "prontera", x: 50, y: 50, to_map: "alberta", to_x: 1, to_y: 1}

    for {catalog, p, type, key} <- [
          {Shops, shop, :shop, :visible_shops},
          {Warps, warp, :warp, :visible_warps}
        ] do
      old = :persistent_term.get(catalog)
      on_exit(fn -> :persistent_term.put(catalog, old) end)
      :persistent_term.put(catalog, %{by_map: %{"prontera" => [p]}})
      id = MoveTarget.gid(p)
      :ok = Relocation.move({type, id, "prontera"}, 30, 30, 3)
      assert id in Map.fetch!(refresh(state).game_state, key)
      assert_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^id, dir: 3}}}
    end
  end
end
