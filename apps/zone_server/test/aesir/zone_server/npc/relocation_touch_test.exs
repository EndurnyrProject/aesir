defmodule Aesir.ZoneServer.Npc.RelocationTouchTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Proximity
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Unit.Mob.Touch
  alias Aesir.ZoneServer.Unit.Player.Handlers.TouchHandler

  defmodule Gates do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{name: "Gate#1", map: "prontera", x: 10, y: 10, sprite: 10, trigger: {1, 1}},
        %{name: "Gate#2", map: "prontera", x: 10, y: 10, sprite: 10, trigger: {1, 1}},
        %{name: "Gate#3", map: "prontera", x: 20, y: 20, sprite: 10}
      ]

    @impl true
    def on_talk(ctx), do: ctx
    @impl true
    def on_event("OnTouch", ctx), do: ctx
  end

  setup :set_mimic_from_context

  setup do
    Registry.reload([Gates])

    on_exit(fn ->
      Registry.reload([])
      :persistent_term.erase(Registry)
    end)

    {:ok, {_, id, _} = target} = MoveTarget.resolve("Gate#1")

    stub(Events, :trigger_unit, fn gid, "OnTouchNPC", _ ->
      send(self(), {:triggered, gid})
      :ok
    end)

    %{target: target, id: id}
  end

  test "overlapping footprints survive without a synthetic step", %{target: target, id: id} do
    assert :ok = Relocation.move(target, 20, 20, nil)
    refute_received {:triggered, _}
    assert [{_, %{unique_name: "Gate#2"}}] = Registry.entries_at("prontera", 10, 10)

    assert [{_, %{gid: ^id}}, {_, %{unique_name: "Gate#3"}}] =
             Registry.entries_at("prontera", 20, 20)

    assert {:ok, {_, %{unique_name: "Gate#3"}}} = Registry.module_at("prontera", 20, 20)
    assert [{^id, 19..21, 19..21}, {_, 9..11, 9..11}] = Registry.touch_rects("prontera")
    mob = build(:mob_state, map_name: "prontera", x: 19, y: 21)
    assert Touch.step(mob).areanpc_id == id
    assert_received {:triggered, ^id}
    assert :ok = Relocation.move(target, 10, 10, nil)
    assert Touch.step(%{mob | x: 10, y: 10}).areanpc_id == id
    assert Touch.step(mob).areanpc_id == nil
  end

  test "pending touch and release use the new bounds", %{target: target, id: id} do
    player = build(:player_state, map_name: "prontera", x: 40, y: 40)
    state = build(:session_state, game_state: player, interaction_lock: {self(), make_ref(), 1})
    :ok = Relocation.move(target, 40, 40, nil)
    entered = TouchHandler.scan(state)
    assert [{^id, "OnTouch", _}] = entered.npc_event_queue
    assert id in TouchHandler.leave_areas(entered).game_state.inside_npc_areas
    assert Proximity.npc_near?("prontera", 40, 40)
    assert TaekwonRunning.occupied?("prontera", 40, 40)
    :ok = Relocation.move(target, 60, 60, nil)
    refute id in TouchHandler.leave_areas(entered).game_state.inside_npc_areas
    refute Proximity.npc_near?("prontera", 40, 40)
    refute TaekwonRunning.occupied?("prontera", 40, 40)
  end
end
