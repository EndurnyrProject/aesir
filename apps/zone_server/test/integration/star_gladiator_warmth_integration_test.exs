defmodule Aesir.ZoneServer.Integration.StarGladiatorWarmthIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.MoveRequest
  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusStorage

  setup :set_mimic_from_context

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stop_supervised!({:integration_default, Manager})
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> make_ref() end})
    Process.put({Manager, :server}, manager)

    character =
      insert(:character,
        class: 4047,
        base_level: 90,
        job_level: 50,
        sp: 100,
        hp: 3000,
        max_hp: 3000,
        int: 60,
        last_map: "prontera",
        sg_feel_star: "prontera",
        learned_skills: %{"430" => 3}
      )

    player =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    %{player: player, id: character.id, manager: manager}
  end

  test "Star follows the caster over protected ground, pays once per push and ends on disconnect",
       %{player: player, id: id, manager: manager} do
    sage = start_mob_session(position: {150, 151}, max_hp: 50_000)

    assert :ok =
             Executor.execute(get_mob_state(sage.pid), %{
               skill: "SA_LANDPROTECTOR",
               skill_id: 288,
               target: :self,
               level: 5
             })

    StatusStorage.apply_status(:player, id, :sc_fusion, val1: 1)
    stats = get_player_state(player.pid).stats
    charge = div(stats.derived_stats.max_hp * 2, 100)
    target = start_mob_session(position: {154, 150}, max_hp: 50_000, vit: 0, agi: 0, luk: 0)
    cast = %SkillCast{skill_id: 430, level: 3, target_id: id}
    simulate_incoming_message(player.pid, cast)

    assert_eventually(fn ->
      sp(player) == 90 and StatusStorage.has_status?(:player, id, :sc_warm)
    end)

    %{val4: gid} = StatusStorage.get_status(:player, id, :sc_warm)
    simulate_incoming_message(player.pid, cast)
    simulate_incoming_message(player.pid, %MoveRequest{dest_x: 153, dest_y: 150})
    assert_eventually(fn -> Storage.get(gid).center == {153, 150} end)
    assert sp(player) == 90
    Manager.tick(manager)
    assert_eventually(fn -> get_mob_state(target.pid).x in 156..159 end)
    assert sp(player) == 88

    assert_eventually(fn ->
      get_player_state(player.pid).stats.current_state.hp == stats.current_state.hp - charge
    end)

    assert get_mob_state(target.pid).hp < 50_000
    end_player_session(player)
    assert_eventually(fn -> is_nil(Storage.get(gid)) end)
  end

  test "monster Warmth drains five times and never damages player HP", %{
    player: player,
    manager: manager
  } do
    mob = start_mob_session(position: {151, 150}, max_hp: 50_000)
    hp = get_player_state(player.pid).stats.current_state.hp

    assert :ok =
             Executor.execute(get_mob_state(mob.pid), %{
               skill: "SG_SUN_WARM",
               skill_id: 428,
               target: :self,
               level: 1
             })

    Manager.tick(manager)
    assert_eventually(fn -> sp(player) == 50 end)
    assert get_player_state(player.pid).stats.current_state.hp == hp
  end

  defp sp(player), do: get_player_state(player.pid).stats.current_state.sp
end
