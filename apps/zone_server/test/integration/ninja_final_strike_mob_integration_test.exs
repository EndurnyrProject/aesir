defmodule Aesir.ZoneServer.Integration.NinjaFinalStrikeMobIntegrationTest do
  @moduledoc "Final Strike through the mob cast timer and a player's movement commit."
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillCast
  alias Aesir.Net.UnitHp
  alias Aesir.ZoneServer.Mmo.MobSkill.Db
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @tag game_mode: :renewal, integration_pre_re: false
  test "a Wanderer's cast hits the player and nearby clients see the landed mob at one percent" do
    target =
      start_player_session(
        map_name: "prontera",
        character: insert(:character, base_level: 90, hp: 3000),
        position: {152, 150}
      )

    _observer =
      start_player_session(
        map_name: "prontera",
        character: insert(:character, base_level: 80),
        position: {155, 150}
      )

    mob = start_mob_session(mob_id: 2477, max_hp: 6000, position: {150, 150})
    hp = get_player_state(target.pid).stats.current_state.hp
    row = Enum.find(Db.rows_for(2477), &(&1.skill_id == 544))
    flush_packets()

    :sys.replace_state(mob.pid, fn state ->
      state = %{
        MobState.set_target(state, target.character.id)
        | skill_state: :berserk,
          target_ref: {:player, target.character.id}
      }

      now = System.system_time(:millisecond)
      {:cast, ^row} = Selector.select(state, [row], now: now, rng: fn _ -> 1 end)
      {:ok, casting} = CastingHandler.begin_cast(state, row, now)
      casting
    end)

    assert_eventually(fn -> get_player_state(target.pid).stats.current_state.hp < hp end)
    assert %{x: 154, y: 150, hp: 60} = get_mob_state(mob.pid)
    id = mob.unit_id
    assert_receive {:packet_sent, %UnitHp{id: ^id, hp: 60, max_hp: 6000}, :world}, 1000
  end

  test "Pneuma blocks the player's hit but not the slide, HP set, or Nen end" do
    char =
      insert(:character,
        class: 25,
        base_level: 80,
        hp: 1000,
        sp: 200,
        int: 80,
        learned_skills: %{"544" => 10}
      )

    player = start_player_session(map_name: "prontera", character: char, position: {150, 150})
    mob = start_mob_session(position: {152, 150}, max_hp: 50_000)
    StatusStorage.apply_status(:player, char.id, :sc_nen)
    StatusStorage.apply_status(:mob, mob.unit_id, :sc_pneuma)
    cap = get_player_state(player.pid).stats.derived_stats.max_hp
    expected = if GameMode.mode() == :renewal, do: max(div(cap, 100), 1), else: 1

    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: 544,
      level: 10,
      target_id: mob.unit_id
    })

    assert_eventually(fn ->
      state = get_player_state(player.pid)
      {state.x, state.y, state.stats.current_state.hp} == {154, 150, expected}
    end)

    refute StatusStorage.has_status?(:player, char.id, :sc_nen)
    assert get_mob_state(mob.pid).hp == 50_000
  end
end
