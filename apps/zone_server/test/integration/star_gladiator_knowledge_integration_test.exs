defmodule Aesir.ZoneServer.Integration.StarGladiatorKnowledgeIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "a marked login doubles capacity until the rearmed effect ends away from home" do
    start_per_test_map("izlude")

    character =
      insert(:character,
        class: 4047,
        base_level: 80,
        job_level: 50,
        sg_feel_star: "prontera",
        last_map: "prontera",
        learned_skills: %{"443" => 10}
      )

    session =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    id = character.id
    limit = fn -> Weight.max_weight(get_player_state(session.pid).stats) end
    doubled = limit.()
    entry = StatusStorage.get_status(:player, id, :sc_knowledge)
    assert Interpreter.renewed?(:player, id, entry)
    PlayerSession.warp(session.pid, "izlude", 100, 100)
    assert_eventually(fn -> get_player_state(session.pid).map_name == "izlude" end)
    timed = StatusStorage.get_status(:player, id, :sc_knowledge)
    assert timed.expires_at - timed.started_at == 600_000
    refute Interpreter.renewed?(:player, id, timed)
    Interpreter.remove_status_if_current(:player, id, :sc_knowledge, timed)
    assert_eventually(fn -> limit.() * 2 == doubled end)
    PlayerSession.warp(session.pid, "prontera", 150, 150)
    assert_eventually(fn -> get_player_state(session.pid).map_name == "prontera" end)
    refute StatusStorage.has_status?(:player, id, :sc_knowledge)
  end
end
