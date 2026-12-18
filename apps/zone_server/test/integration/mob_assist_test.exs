defmodule Aesir.ZoneServer.Integration.MobAssistTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations

  setup :set_mimic_from_context

  test "a passive pack mate joins the attack on its next think, even after a miss" do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)
    player = start_player_session(map_name: "prontera", position: {150, 150})
    target = {:player, player.character.id}
    modes = [:can_attack, :assist]
    attacker = start_mob_session(position: {149, 150}, modes: modes)
    ally = start_mob_session(position: {149, 151}, modes: modes, awake: true)

    assert get_mob_state(ally.pid).target_ref == nil
    send(attacker.pid, {:attack_intent, target})
    tick = get_mob_state(attacker.pid).last_attack_time
    assert is_integer(tick)

    assert_eventually(fn -> get_mob_state(ally.pid).target_ref == target end)
    assert get_mob_state(ally.pid).last_linktime == tick
    MobSession.hard_think(ally.pid, player.character.id)
    assert_eventually(fn -> is_integer(get_mob_state(ally.pid).last_attack_time) end)
    assert get_mob_state(ally.pid).attack_target == target
  end
end
