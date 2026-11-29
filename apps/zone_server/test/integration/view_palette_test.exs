defmodule Aesir.ZoneServer.Integration.ViewPaletteTest do
  @moduledoc """
  The view clothes palette across session boundaries: a hidden view never
  reaches the persisted colour, a relog loads the view from it, a warp sends
  the owner the palette it draws, and a look-redrawing status's end shows the
  saved colour again.
  """

  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.SpriteChange
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @moduletag :capture_log

  test "view_palette_relog: a relog loads the view from the unchanged persisted colour" do
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)

    hide_view(session.pid)
    end_player_session(session)

    reloaded = Repo.get!(Character, character.id)
    assert reloaded.clothes_color == 3

    relogged = start_player_session(character: reloaded)
    on_exit(fn -> end_player_session(relogged) end)

    assert get_player_state(relogged.pid).view_clothes_color == 3
  end

  test "view_palette_warp_resend: after a warp the owner receives its hidden palette" do
    start_per_test_map("ein_dun01")
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)

    hide_view(session.pid)
    flush_packets()

    PlayerSession.warp(session.pid, "ein_dun01", 261, 262)
    assert_eventually(fn -> get_player_state(session.pid).map_name == "ein_dun01" end)
    simulate_incoming_message(session.pid, %MapLoaded{})

    gid = character.id
    sprites = collect_packets_of_type(SpriteChange, 500)
    assert Enum.any?(sprites, &match?(%SpriteChange{gid: ^gid, type: 7, val: 0}, &1))
  end

  test "view_palette_send_look: Summer ending shows the saved colour over a hidden view" do
    character = Aesir.Factory.insert(:character, clothes_color: 3)
    session = start_player_session(character: character)
    on_exit(fn -> end_player_session(session) end)

    hide_view(session.pid)

    :ok = Interpreter.apply_status(:player, character.id, :sc_summer, duration: 60_000)
    flush_packets()
    :ok = Interpreter.remove_status(:player, character.id, :sc_summer)

    assert_eventually(fn -> get_player_state(session.pid).view_clothes_color == 3 end)
    gid = character.id
    sprites = collect_packets_of_type(SpriteChange, 200)
    assert Enum.any?(sprites, &match?(%SpriteChange{gid: ^gid, type: 7, val: 3}, &1))
  end

  # No status hides the palette yet, so the session's view is set directly.
  defp hide_view(pid) do
    :sys.replace_state(pid, fn state -> put_in(state.game_state.view_clothes_color, 0) end)
    assert get_player_state(pid).view_clothes_color == 0
  end
end
