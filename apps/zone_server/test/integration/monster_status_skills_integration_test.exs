defmodule Aesir.ZoneServer.Integration.MonsterStatusSkillsIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  test "Dark Blessing leaves SP intact and Hell Power prevents resurrection until removed" do
    victim = start_player_session(id: 18_101, name: "Hexed", position: {150, 150})
    priest = start_player_session(id: 18_102, name: "Reviver", position: {150, 151})
    monster = start_mob_session(position: {151, 150}, modes: [:can_attack])
    id = victim.character.id
    caster = monster.pid |> get_mob_state() |> MobState.set_target(id)
    sp = get_player_state(victim.pid).stats.current_state.sp
    assert sp > 1

    assert :ok =
             Executor.execute(caster, %{
               skill_id: 203,
               skill: "NPC_DARKBLESSING",
               level: 10,
               target: :target
             })

    assert_eventually(fn -> get_player_state(victim.pid).stats.current_state.hp == 1 end)
    assert get_player_state(victim.pid).stats.current_state.sp == sp

    assert :ok =
             Executor.execute(caster, %{
               skill_id: 683,
               skill: "NPC_HELLPOWER",
               level: 5,
               target: :target
             })

    PlayerSession.apply_damage(victim.pid, 1000, priest.character.id)
    assert_eventually(fn -> get_player_state(victim.pid).action_state == :dead end)
    assert StatusStorage.has_status?(:player, id, :sc_hellpower)

    healer = get_player_state(priest.pid)

    resurrect = fn ->
      AllResurrection.cast(healer, {:unit, id}, 3, AllResurrection.definition())
    end

    assert {:ok, _} = resurrect.()
    assert get_player_state(victim.pid).action_state == :dead
    Interpreter.remove_status(:player, id, :sc_hellpower)
    assert {:ok, _} = resurrect.()
    assert_eventually(fn -> get_player_state(victim.pid).action_state == :idle end)
  end
end
