defmodule Aesir.ZoneServer.Unit.Player.Handlers.TouchAppearedActionBlockTest do
  @moduledoc """
  An NPC or warp that appears over a player whose NPC clicks are blocked
  (enabled, unhidden or uncloaked) still touches that player, for that NPC
  alone: a warp moves them, a touch label enters and claims without running,
  and an NPC without one is clicked and answers busy. The end of a concealing
  status touches nothing.
  """

  # Reloads the global NPC registry and warp index.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SystemNotice
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Touch
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @char_id 9201
  @npc_click 0x100

  defmodule OnceNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 62, y: 50, sprite: 58, name: "Once", trigger: {1, 1}}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch_", ctx) do
      send(:touch_appeared_probe, :touched_once)
      ctx
    end
  end

  defmodule PlainNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 70, y: 50, sprite: 58, name: "Plain", trigger: {1, 1}}]

    @impl true
    def on_talk(ctx) do
      send(:touch_appeared_probe, :talked)
      ctx
    end
  end

  @npcs [OnceNpc, PlainNpc]

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    Aesir.TestProbe.register!(:touch_appeared_probe)
    NpcRegistry.reload(@npcs)
    previous_warps = :persistent_term.get(Warps, nil)
    :persistent_term.put(Warps, %{by_map: %{@map => [open_warp(), shut_warp()]}})
    gids = Enum.map(@npcs, &gid_for/1) ++ Enum.map([open_warp(), shut_warp()], &warp_gid/1)

    on_exit(fn ->
      :persistent_term.erase(NpcRegistry)
      :persistent_term.put(Warps, previous_warps)
      Enum.each(gids, &:ets.delete(:npc_session_flags, &1))
      Enum.each(gids, &:ets.delete(Touch.table(), &1))
    end)

    :ok
  end

  test "an enabled warp moves the blocked player; another warp on the cell does not" do
    gid = warp_gid(shut_warp())
    state = blocked_player(80, 80)

    appeared = appear(gid, :set_enabled, true)

    {:noreply, _state} = MovementHandler.recheck_touch(state, appeared, gid)

    assert_receive {:"$gen_cast", {:movement, {:warp, "izlude", 150, 190}}}
    refute_received {:"$gen_cast", {:movement, {:warp, _map, _x, _y}}}
  end

  test "an enabled OnTouch_ NPC is claimed and entered, and its script does not run" do
    gid = gid_for(OnceNpc)
    state = blocked_player(61, 50)

    appeared = appear(gid, :set_enabled, true)

    {:noreply, touched} = MovementHandler.recheck_touch(state, appeared, gid)

    assert Touch.toucher(gid) == @char_id
    assert MapSet.member?(touched.game_state.inside_npc_areas, gid)
    assert touched.interaction_lock == nil
    refute_receive :touched_once, 50
  end

  test "an unhidden NPC without a touch label is clicked and answers busy" do
    gid = gid_for(PlainNpc)
    state = blocked_player(71, 50)

    appeared = appear(gid, :set_hidden, false)

    {:noreply, clicked} = MovementHandler.recheck_touch(state, appeared, gid)

    assert_receive {:send, :gameplay, {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}
    assert clicked.interaction_lock == nil
    refute_receive :talked, 50
  end

  test "the end of a concealing status inside a touch area touches nothing" do
    gid = gid_for(OnceNpc)
    state = blocked_player(61, 50)

    {:noreply, rechecked} = MovementHandler.recheck_touch(state, {@map, 61, 50})

    assert Touch.toucher(gid) == nil
    refute MapSet.member?(rechecked.game_state.inside_npc_areas, gid)
    refute_receive :touched_once, 50
  end

  # Flips `flag` on the NPC's own state, as its session does, and returns the
  # position the recheck it sends to the player names.
  defp appear(gid, flag, value) do
    hidden = %NpcSession{
      gid: gid,
      on_fire: fn _gid, _label -> :ok end,
      enabled?: flag != :set_enabled,
      hidden?: true
    }

    {:reply, :ok, _state} = NpcSession.handle_call({flag, value}, {self(), make_ref()}, hidden)

    assert_receive {:"$gen_cast", {:movement, {:recheck_touch, position, ^gid}}}
    position
  end

  defp gid_for(module) do
    {^module, placement} = Enum.find(NpcRegistry.entries(), fn {mod, _} -> mod == module end)
    NpcRegistry.entity_id(placement)
  end

  # A registered, blocked player standing at `{x, y}`; the test process stands
  # in for its session and connection.
  defp blocked_player(x, y) do
    game_state =
      character()
      |> PlayerState.new()
      |> Map.merge(%{map_name: @map, x: x, y: y, pending_map_load: nil})
      |> ActionBlocks.set(@npc_click, true)

    UnitRegistry.register_unit(:player, @char_id, PlayerState, game_state, self())
    SpatialIndex.add_player(@char_id, x, y, @map)

    %SessionState{game_state: game_state, connection_pid: self()}
  end

  # Both warps cover the player's cell at 80,80; the enabled one comes first,
  # so it is the one the cell resolves to, and the disabled one appears.
  defp open_warp, do: warp("appeared_open", "geffen", {81, 1}, nil)
  defp shut_warp, do: warp("appeared_shut", "izlude", {80, 0}, :disabled)

  defp warp_gid(warp), do: Warp.Registry.entity_id(warp)

  defp warp(id, to_map, {x, span}, state) do
    %Warp{
      id: id,
      map: @map,
      to_map: to_map,
      x: x,
      y: 80,
      xs: span,
      ys: span,
      to_x: 150,
      to_y: 190,
      sprite: 45,
      name: id,
      state: state
    }
  end

  defp character do
    %Character{
      id: @char_id,
      account_id: 100,
      name: "Appeared",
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
