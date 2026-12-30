defmodule Aesir.ZoneServer.Unit.Player.Handlers.NpcActionBlockTest do
  @moduledoc """
  A player whose NPC interactions are blocked: NPC and shop clicks answer the
  busy notice in both modes, its steps fire no warp and touch no area, and
  touch events queued for or handed to it do not run, while leaving a held
  `OnTouch_` area still releases the claim.
  """

  # Reloads the global NPC registry.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SystemNotice
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Touch
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcEventQueue
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcShopHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @char_id 9101
  @npc_click 0x100

  defmodule PlainNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 100, y: 100, sprite: 58, name: "Plain"}]

    @impl true
    def on_talk(ctx) do
      send(:npc_block_probe, :talked)
      ctx
    end

    @impl true
    def on_event("OnMyMobDead", ctx) do
      send(:npc_block_probe, :mob_dead)
      ctx
    end
  end

  defmodule TouchNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 60, y: 50, sprite: 58, name: "Toucher", trigger: {1, 1}}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch", ctx) do
      send(:npc_block_probe, :touched)
      ctx
    end
  end

  defmodule OnceNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 62, y: 50, sprite: 58, name: "Once", trigger: {1, 1}}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch_", ctx) do
      send(:npc_block_probe, :touched_once)
      ctx
    end
  end

  @npcs [PlainNpc, TouchNpc, OnceNpc]

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    Aesir.TestProbe.register!(:npc_block_probe)
    NpcRegistry.reload(@npcs)
    gids = Enum.map(@npcs, &gid_for/1)

    on_exit(fn ->
      :persistent_term.erase(NpcRegistry)
      Enum.each(gids, &:ets.delete(:npc_session_flags, &1))
      Enum.each(gids, &:ets.delete(Touch.table(), &1))
    end)

    stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
    stub(SpatialIndex, :get_units_in_range, fn _, _, _, _, _ -> [] end)
    stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)
    stub(Broadcast, :to_players, fn _, _, _ -> :ok end)
    stub(Warps, :for_map, fn _ -> :error end)

    :ok
  end

  describe "clicks" do
    test "a near, visible NPC answers busy and starts nothing; a far one answers nothing" do
      gid = gid_for(PlainNpc)
      near = %SessionState{game_state: blocked_player(100, 102), connection_pid: self()}

      {:noreply, clicked} = NpcInteractionHandler.handle_talk(gid, near)

      assert_receive {:send, :gameplay,
                      {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

      assert clicked.interaction_lock == nil
      refute_receive :talked, 50

      far_x = 100 + Config.view_range() + 2
      far = %SessionState{game_state: blocked_player(far_x, 100), connection_pid: self()}
      {:noreply, _far} = NpcInteractionHandler.handle_talk(gid, far)

      refute_received {:send, _channel, {:system_notice, _}}
    end

    test "a shop in range answers busy and opens no window; one out of range answers nothing" do
      shop = %Shop{
        id: "blocked_tool_dealer",
        map: @map,
        x: 152,
        y: 151,
        dir: 4,
        sprite: 85,
        name: "Tool Dealer",
        items: [%{nameid: 501, price: 50}]
      }

      near = %{game_state: blocked_player(150, 150), connection_pid: self()}
      {:noreply, clicked} = NpcShopHandler.open_window(near, shop)

      assert_receive {:send, :gameplay,
                      {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

      refute_received {:send, _channel, {:npc_shop_open, _}}
      refute Map.has_key?(clicked, :npc_shop)

      far = %{game_state: blocked_player(10, 10), connection_pid: self()}
      {:noreply, _far} = NpcShopHandler.open_window(far, shop)

      refute_received {:send, _channel, {:system_notice, _}}
    end
  end

  describe "the player's own steps" do
    test "stepping onto a warp does not warp and the walk goes on" do
      stub(Warps, :for_map, fn
        @map -> {:ok, [warp_at(51, 50)]}
        _other -> :error
      end)

      state = walking_state(50, 50, [{51, 50}, {52, 50}])
      {:noreply, stepped} = MovementHandler.handle_movement_tick(state)

      refute_received {:"$gen_cast", {:movement, {:warp, _map, _x, _y}}}
      assert {stepped.game_state.x, stepped.game_state.y} == {51, 50}
      assert stepped.game_state.walk_path == [{52, 50}]
    end

    test "stepping into an OnTouch area runs nothing and does not enter it" do
      gid = gid_for(TouchNpc)
      state = walking_state(57, 50, [{58, 50}, {59, 50}])

      {:noreply, state} = MovementHandler.handle_movement_tick(state)
      {:noreply, state} = MovementHandler.handle_movement_tick(state)

      refute_receive :touched, 50
      refute MapSet.member?(state.game_state.inside_npc_areas, gid)
      assert state.interaction_lock == nil
    end

    test "leaving a held OnTouch_ area still releases the claim" do
      gid = gid_for(OnceNpc)
      :ok = Touch.claim(gid, @char_id)

      state = walking_state(63, 50, [{64, 50}])
      state = put_in(state.game_state.inside_npc_areas, MapSet.new([gid]))

      {:noreply, left} = MovementHandler.handle_movement_tick(state)

      assert Touch.toucher(gid) == nil
      refute MapSet.member?(left.game_state.inside_npc_areas, gid)
    end
  end

  describe "touch events" do
    test "an OnTouch_ handoff claims and enters the area without running, and the queue moves on" do
      gid = gid_for(OnceNpc)
      mob_gid = gid_for(PlainNpc)

      state =
        walking_state(63, 50, [])
        |> Map.put(:npc_event_queue, [{mob_gid, "OnMyMobDead", nil}])

      handed = TouchHandler.handle_handoff(state, gid, MapSet.new())

      assert Touch.toucher(gid) == @char_id
      assert MapSet.member?(handed.game_state.inside_npc_areas, gid)
      assert handed.interaction_lock == nil
      refute_receive :touched_once, 50
      assert_receive {:npc, {:run_queued_event, ^mob_gid, "OnMyMobDead", nil}}, 500
    end

    test "queued touches are dropped in turn and a non-touch event behind them starts" do
      touch_gid = gid_for(TouchNpc)
      once_gid = gid_for(OnceNpc)
      mob_gid = gid_for(PlainNpc)

      state =
        walking_state(61, 50, [])
        |> Map.put(:npc_event_queue, [
          {once_gid, "OnTouch_", nil},
          {mob_gid, "OnMyMobDead", nil}
        ])

      first = NpcEventQueue.run_queued(state, touch_gid, "OnTouch")
      assert first.interaction_lock == nil
      assert_receive {:npc, {:run_queued_event, ^once_gid, "OnTouch_", nil}}, 500

      second = NpcEventQueue.run_queued(first, once_gid, "OnTouch_")
      assert second.interaction_lock == nil
      assert_receive {:npc, {:run_queued_event, ^mob_gid, "OnMyMobDead", nil}}, 500

      ran = NpcEventQueue.run_queued(second, mob_gid, "OnMyMobDead")

      assert_receive :mob_dead
      assert {_pid, _ref, ^mob_gid} = ran.interaction_lock
      refute_received :touched
      refute_received :touched_once
    end
  end

  defp gid_for(module) do
    {^module, placement} = Enum.find(NpcRegistry.entries(), fn {mod, _} -> mod == module end)
    NpcRegistry.entity_id(placement)
  end

  defp blocked_player(x, y) do
    character()
    |> PlayerState.new()
    |> Map.merge(%{x: x, y: y, pending_map_load: nil})
    |> ActionBlocks.set(@npc_click, true)
  end

  # A registered, blocked player at `{x, y}` about to walk `path`; the test
  # process stands in for its session and connection.
  defp walking_state(x, y, path) do
    game_state =
      x
      |> blocked_player(y)
      |> Map.merge(%{
        walk_path: path,
        movement_state: if(path == [], do: :standing, else: :moving)
      })

    UnitRegistry.register_unit(:player, @char_id, PlayerState, game_state, self())
    SpatialIndex.add_unit(:player, @char_id, x, y, @map)
    Movement.drain_dirty(@map)

    %{game_state: game_state, connection_pid: self(), interaction_lock: nil}
  end

  defp warp_at(x, y) do
    %Warp{
      id: "blocked_test_warp",
      map: @map,
      to_map: "izlude",
      x: x,
      y: y,
      xs: 0,
      ys: 0,
      to_x: 150,
      to_y: 190,
      sprite: 45,
      name: "Izlude"
    }
  end

  defp character do
    %Character{
      id: @char_id,
      account_id: 100,
      name: "Blocked",
      last_map: @map,
      last_x: 50,
      last_y: 50,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 1,
      job_level: 1,
      class: 0
    }
  end
end
