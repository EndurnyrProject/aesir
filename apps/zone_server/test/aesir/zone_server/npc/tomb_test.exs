defmodule Aesir.ZoneServer.Npc.TombTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.BossRespawn
  alias Aesir.Net.NameResponse
  alias Aesir.Net.NpcDialog
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning
  alias Aesir.ZoneServer.Npc.Proximity
  alias Aesir.ZoneServer.Npc.Tomb
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NameHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  # The tomb registry is shared by the whole VM, so each test has its own map.
  setup do
    %{row: row("tomb_test_#{System.unique_integer([:positive])}")}
  end

  test "a player in view is told of the tomb by reveal and hide only", %{row: row} do
    enter(row, 105, 100)

    gid = Tomb.place(row)
    refute_received {:"$gen_cast", {:send_packet, _packet}}

    assert Tomb.reveal(gid) == :ok

    assert_received {:"$gen_cast",
                     {:send_packet,
                      %UnitSpawn{gid: ^gid, job: 565, name: "Tomb", x: 100, y: 100, dir: 3}}}

    assert Tomb.hide(gid) == :ok
    assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^gid}}}

    assert Tomb.reveal(gid) == :ok
    refute_received {:"$gen_cast", {:send_packet, _packet}}
  end

  test "a player out of view is not told of the tomb", %{row: row} do
    enter(row, 101 + Config.view_range(), 100)

    row |> Tomb.show() |> Tomb.hide()

    refute_received {:"$gen_cast", {:send_packet, _packet}}
  end

  test "a player walking into view sees a tomb that was not revealed yet", %{row: row} do
    player = enter(row, 105, 100)
    gid = Tomb.place(row)

    seen = MovementHandler.handle_visibility_update(player)
    assert MapSet.member?(seen.visible_npcs, gid)
    assert_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid, job: 565}}}

    Tomb.hide(gid)
    gone = MovementHandler.handle_visibility_update(seen)
    refute MapSet.member?(gone.visible_npcs, gid)
  end

  test "a click tells who died, when and by whose hand without holding the player", %{row: row} do
    state = build(:session_state, game_state: enter(row, 105, 100))
    gid = Tomb.place(row)

    assert NpcInteractionHandler.handle_talk(gid, state) == {:noreply, state}

    {_date, {hour, minute, _second}} =
      :calendar.universal_time_to_local_time({{2026, 3, 4}, {12, 34, 56}})

    time = "#{pad(hour)}:#{pad(minute)}"

    assert_received {:send, _channel, {_tag, %NpcDialog{npc_id: ^gid, expect: :CLOSE} = dialog}}

    assert dialog.text ==
             "[ ^EE0000Baphomet^000000 ]\nHas met its demise\n" <>
               "Time of death : ^EE0000#{time}^000000\nDefeated by\n[^EE0000Sigrun^000000]"

    Tomb.hide(gid)
    assert NpcInteractionHandler.handle_talk(gid, state) == {:noreply, state}
    refute_received {:send, _channel, {_tag, %NpcDialog{}}}
  end

  test "a boss no player is credited for was defeated by Unknown", %{row: row} do
    assert {:ok, dialog} = Tomb.dialog(Tomb.place(%{row | tomb_killer: nil}))
    assert dialog.text =~ "Defeated by\n[^EE0000Unknown^000000]"
  end

  test "a name request is answered with the tomb's name", %{row: row} do
    state = build(:session_state, game_state: enter(row, 105, 100))
    gid = Tomb.place(row)

    NameHandler.handle_name_request(gid, state)

    assert_received {:send, _channel, {_tag, %NameResponse{gid: ^gid, name: "Tomb"}}}
  end

  test "a tomb keeps stalls away and stops a run like any other NPC", %{row: row} do
    gid = Tomb.place(row)

    assert Proximity.npc_near?(row.map_name, 103, 97)
    refute Proximity.npc_near?(row.map_name, 104, 100)
    assert TaekwonRunning.occupied?(row.map_name, 100, 100)
    refute TaekwonRunning.occupied?(row.map_name, 101, 100)

    Tomb.hide(gid)
    refute Proximity.npc_near?(row.map_name, 100, 100)
    refute TaekwonRunning.occupied?(row.map_name, 100, 100)
  end

  test "bosses that died together on one cell leave separate tombs", %{row: row} do
    first = Tomb.place(row)
    second = Tomb.place(row)

    assert first != second
    assert length(Tomb.for_map(row.map_name)) == 2

    Tomb.hide(first)
    assert [{Tomb, _placement}] = Tomb.for_map(row.map_name)
    assert {:ok, _dialog} = Tomb.dialog(second)
  end

  defp row(map_name) do
    %BossRespawn{
      map_name: map_name,
      tomb_x: 100,
      tomb_y: 100,
      tomb_dir: 3,
      tomb_mob: "Baphomet",
      tomb_killer: "Sigrun",
      killed_at: ~U[2026-03-04 12:34:56.123456Z]
    }
  end

  defp enter(row, x, y) do
    player = build(:player_state, map_name: row.map_name, x: x, y: y)
    UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    SpatialIndex.add_player(player.character_id, x, y, row.map_name)
    player
  end

  defp pad(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")
end
