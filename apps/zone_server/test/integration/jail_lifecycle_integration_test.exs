defmodule Aesir.ZoneServer.Integration.JailLifecycleIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.Models.Character
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "logout is not discharge: restore a partial minute and return once" do
    start_per_test_map("sec_pri")
    character = insert(:castle_owner_character, name: "Sentence", class: 7)

    session =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    PlayerSession.apply_damage(session.pid, 1_000_000, nil)
    assert get_player_state(session.pid).action_state == :dead

    :sys.replace_state(session.pid, fn state ->
      {state, {:ok, 1, :moved}} = SanctionHandler.jail(state, {:jailfor, 1})
      state
    end)

    assert %{map_name: "sec_pri", action_state: :idle} = get_player_state(session.pid)

    StatusStorage.update_next_tick(
      :player,
      character.id,
      :sc_jailed,
      System.monotonic_time(:millisecond) + 35_000
    )

    GenServer.stop(session.pid)
    saved = Repo.get!(Character, character.id)
    assert saved.last_map == "sec_pri"
    back = start_player_session(character: saved)
    on_exit(fn -> end_player_session(back) end)

    assert %{val1: 1, return_map: "prontera", next_tick_at: due, generation: gen} =
             StatusStorage.get_status(:player, character.id, :sc_jailed)

    assert (due - System.monotonic_time(:millisecond)) in 1..35_000
    now = System.monotonic_time(:millisecond)
    StatusStorage.update_next_tick(:player, character.id, :sc_jailed, now)
    for _ <- 1..2, do: send(back.pid, {:sanction_tick, :sc_jailed, gen, now})
    assert %{map_name: "prontera", x: 150, y: 150} = get_player_state(back.pid)
    refute StatusStorage.get_status(:player, character.id, :sc_jailed)
  end
end
