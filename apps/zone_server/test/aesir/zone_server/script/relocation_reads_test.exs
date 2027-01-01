defmodule Aesir.ZoneServer.Script.RelocationReadsTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Announcement
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Navigation.Target
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl.Announce
  alias Aesir.ZoneServer.Script.Dsl.Reads
  alias Aesir.ZoneServer.Script.Dsl.Visuals
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler

  defmodule Guide do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", name: "Guide#run", x: 10, y: 10, sprite: 85}]

    @impl true
    def on_talk(ctx), do: ctx
  end

  setup :set_mimic_from_context

  setup do
    Registry.reload([Guide])

    on_exit(fn ->
      Registry.reload([])
      :persistent_term.erase(Registry)
    end)

    {:ok, {_, gid, _} = target} = MoveTarget.resolve("Guide#run")
    :ok = Relocation.move(target, 100, 120, nil)
    %{gid: gid, ctx: Ctx.detached(Guide, gid)}
  end

  test "a click uses current distance without restarting an open dialog", %{gid: gid} do
    player = build(:player_state, map_name: "prontera", x: 100, y: 120)
    state = build(:session_state, game_state: player, connection_pid: self())

    for far <- [%{player | x: 10, y: 10}, %{player | map_name: "alberta"}] do
      assert {:noreply, ^state} = NpcInteractionHandler.talk_to_npc(gid, far, state)
    end

    assert {:noreply, %{interaction_lock: {_, _, ^gid}} = opened} =
             NpcInteractionHandler.talk_to_npc(gid, player, state)

    assert :ok = Relocation.move({:script, gid, "prontera"}, 101, 120, nil)
    assert {:noreply, ^opened} = NpcInteractionHandler.talk_to_npc(gid, player, opened)
    room = %WaitingRoom{owner: {:npc, gid}, room_id: gid, title: "Group", limit: 5}
    assert {:ok, {"prontera", 101, 120}} = WaitingRoomHandler.owner_position(room)
  end

  test "queries and effects follow a confirmed move", %{gid: gid, ctx: ctx} do
    assert Reads.getmapxy(ctx, :npc) == {"prontera", 100, 120}
    assert Reads.getmapxy(ctx, :npc, "Guide#run") == {"prontera", 100, 120}
    assert Reads.getmapxy(ctx, :npc, gid) == {"prontera", 100, 120}

    assert {:ok, [{"prontera", {100, 120}}]} =
             Target.resolve({:npc, "Guide#run"}, build(:player_state))

    stub(Announcement, :to_area, fn map, rect, _ -> send(self(), {map, rect}) end)
    stub(Broadcast, :to_in_range, fn map, x, y, _, _, _ -> send(self(), {map, x, y}) end)
    Announce.announce(ctx, "test", 10)
    assert_received {"prontera", {86, 106, 114, 134}}
    Visuals.specialeffect(ctx, 1, :area, "Guide#run")
    assert_received {"prontera", 100, 120}
  end
end
