defmodule Aesir.ZoneServer.Integration.DelayedSkillHitIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillCast
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations

  @bash 5

  test "a player's Bash takes the monster's HP only after the attack motion" do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 25, is_critical: false}}
    end)

    session = start_player_session(character: swordman())
    on_exit(fn -> end_player_session(session) end)
    Mimic.allow(HitCalculations, self(), session.pid)
    Mimic.allow(DamageCalculator, self(), session.pid)
    mob = start_mob_session(position: {151, 150}, max_hp: 10_000)

    simulate_incoming_message(session.pid, %SkillCast{
      skill_id: @bash,
      level: 1,
      target_id: mob.unit_id
    })

    assert eventually(fn -> get_player_state(session.pid).stats.current_state.sp < 100 end)
    assert get_mob_state(mob.pid).hp == 10_000
    assert eventually(fn -> get_mob_state(mob.pid).hp == 10_000 - 25 end)
  end

  test "Bash pays its SP cost then drains once before the target loses HP" do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 25, is_critical: false}}
    end)

    session = start_player_session(character: swordman())
    on_exit(fn -> end_player_session(session) end)
    Mimic.allow(HitCalculations, self(), session.pid)
    Mimic.allow(DamageCalculator, self(), session.pid)
    mob = start_mob_session(position: {151, 150}, max_hp: 10_000)

    :sys.replace_state(session.pid, fn state ->
      state = put_in(state.game_state.stats.current_state.hp, 50)
      state = put_in(state.game_state.stats.current_state.sp, 100)

      put_in(state.game_state.stats.modifiers.equipment, %{
        hp_drain_rate: 1_000,
        hp_drain_percent: 20,
        sp_drain_value: 3
      })
    end)

    simulate_incoming_message(session.pid, %SkillCast{
      skill_id: @bash,
      level: 1,
      target_id: mob.unit_id
    })

    assert eventually(fn ->
             vitals = get_player_state(session.pid).stats.current_state
             vitals.hp == 55 and vitals.sp == 95
           end)

    assert get_mob_state(mob.pid).hp == 10_000
    assert eventually(fn -> get_mob_state(mob.pid).hp == 9_975 end)
    assert %{hp: 55, sp: 95} = get_player_state(session.pid).stats.current_state
  end

  defp swordman do
    id = System.unique_integer([:positive])

    account =
      Repo.insert!(%Account{userid: "dh#{id}", user_pass: "unused", email: "dh@test.local"})

    Repo.insert!(%Character{
      account_id: account.id,
      char_num: 0,
      name: "Basher#{id}",
      class: 1,
      base_level: 50,
      job_level: 40,
      str: 50,
      dex: 50,
      hp: 1_000,
      max_hp: 1_000,
      sp: 100,
      max_sp: 100,
      last_map: "prontera",
      last_x: 150,
      last_y: 150,
      learned_skills: %{"#{@bash}" => 1}
    })
  end
end
