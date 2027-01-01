defmodule Aesir.ZoneServer.NpcRelocationIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session

  defmodule Picture do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{name: "Picture#1", map: "prontera", x: 1, y: 1, sprite: 85},
        %{name: "Picture#2", map: "prontera", x: 1, y: 1, sprite: 85}
      ]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnShow", ctx) do
      ctx |> initnpctimer() |> movenpc("Picture#1", 96, 28)
    end

    def on_event("OnTimer62000", ctx) do
      ctx |> movenpc("Picture#1", 1, 1) |> stopnpctimer()
    end
  end

  @tag :capture_log
  test "a detached timer returns the same visible duplicate to its start" do
    NpcRegistry.reload([Picture])
    {:ok, {_, gid, _} = target} = MoveTarget.resolve("Picture#1")
    {:ok, {_, sibling, _}} = MoveTarget.resolve("Picture#2")

    on_exit(fn ->
      :persistent_term.erase(NpcRegistry)
      :ets.delete(:npc_session_flags, gid)
    end)

    home = observer("Home", {3, 3})
    first = observer("First", {94, 28})
    second = observer("Second", {98, 28})
    assert gid in get_player_state(home).visible_npcs
    assert sibling in get_player_state(home).visible_npcs
    assert :ok = Events.trigger("Picture#1::OnShow")
    assert_receive {:packet_sent, %UnitDespawn{gid: ^gid}, _}, 1000

    for viewer <- [first, second] do
      assert_receive {:packet_sent, %UnitSpawn{gid: ^gid, x: 96, y: 28}, _}, 1000
      assert_eventually(fn -> gid in get_player_state(viewer).visible_npcs end)
    end

    assert Session.visible?(gid)
    assert {:ok, %{x: 96, y: 28}} = Relocation.current(target)
    refute gid in get_player_state(home).visible_npcs
    assert sibling in get_player_state(home).visible_npcs

    timer = Session.ensure_started(gid)
    %{armed: {ref, _, 62_000}} = :sys.get_state(timer)
    send(timer, {:timer_fire, ref, "OnTimer62000"})

    for viewer <- [first, second] do
      assert_receive {:packet_sent, %UnitDespawn{gid: ^gid}, _}, 1000
      assert_eventually(fn -> gid not in get_player_state(viewer).visible_npcs end)
    end

    assert_eventually(fn -> gid in get_player_state(home).visible_npcs end)
    assert sibling in get_player_state(home).visible_npcs
    assert Session.visible?(gid)
    assert {:ok, %{x: 1, y: 1}} = Relocation.current(target)
    assert Relocation.snapshot("prontera") == %{}
  end

  defp observer(name, position) do
    player =
      start_player_session(
        id: System.unique_integer([:positive]),
        name: name,
        map_name: "prontera",
        position: position
      )

    on_exit(fn -> end_player_session(player) end)
    player.pid
  end
end
