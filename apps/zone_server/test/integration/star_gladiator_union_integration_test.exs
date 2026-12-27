defmodule Aesir.ZoneServer.Integration.StarGladiatorUnionIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  setup do
    c =
      insert(:character,
        class: 4047,
        base_level: 90,
        job_level: 50,
        int: 90,
        hp: 5000,
        max_hp: 5000,
        sp: 100,
        last_map: "prontera",
        learned_skills: %{"444" => 1}
      )

    s = start_player_session(character: c, map_name: "prontera", position: {150, 150})

    StatusStorage.apply_status(:player, c.id, :sc_spirit,
      val1: 1,
      val2: SoulLink.skill_id(:star_gladiator)
    )

    cast = %SkillCast{skill_id: 444, level: 1, target_id: c.id}
    simulate_incoming_message(s.pid, cast)

    assert_eventually(fn ->
      Fusion.active?(c.id) and get_player_state(s.pid).stats.current_state.sp == 0
    end)

    %{pid: s.pid, id: c.id, cast: cast}
  end

  test "one normal and one divided skill attack charge twice, then Union ends free", %{
    pid: pid,
    id: id,
    cast: cast
  } do
    assert_receive {:packet_sent,
                    %SkillEffect{skill_id: 444, src_id: ^id, target_id: ^id, result: 1}, _}

    mob = start_mob_session(position: {150, 151}, max_hp: 100_000)
    ref = {:mob, get_mob_state(mob.pid).instance_id}
    p = get_player_state(pid)
    hp = p.stats.current_state.hp
    cost = div(p.stats.derived_stats.max_hp * 2, 100)
    assert :ok = AutoAttack.execute_attack(p.stats, p, ref)
    assert_eventually(fn -> get_player_state(pid).stats.current_state.hp == hp - cost end)

    assert :ok =
             SkillAttack.execute_skill_attack(get_player_state(pid), ref,
               skill_id: 419,
               skill_level: 7,
               hit_divisions: -3,
               skill_ratio: 400
             )

    assert_eventually(fn -> get_player_state(pid).stats.current_state.hp == hp - 2 * cost end)

    assert_eventually(fn ->
      Aesir.ZoneServer.Unit.Player.PlayerState.act_ready?(
        get_player_state(pid),
        System.monotonic_time(:millisecond)
      )
    end)

    simulate_incoming_message(pid, cast)
    assert_eventually(fn -> not Fusion.active?(id) end)

    assert_receive {:packet_sent,
                    %SkillEffect{skill_id: 444, src_id: ^id, target_id: ^id, result: 1}, _}
  end

  test "a lethal charge goes through death without clearing Union", %{pid: pid, id: id} do
    for _ <- 1..13, do: PlayerSession.fusion_loss(pid, :player)
    assert_eventually(fn -> get_player_state(pid).action_state == :dead end)
    assert Fusion.active?(id)
  end
end
