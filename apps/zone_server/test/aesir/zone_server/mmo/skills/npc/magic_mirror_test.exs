defmodule Aesir.ZoneServer.Mmo.Skills.Npc.MagicMirrorTest do
  use ExUnit.Case, async: true

  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :disable_delay

  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 103,
        y: 100,
        mob_data: TestMob.definition()
      )
      |> TestMob.publish()

    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    {:ok, mob: mob}
  end

  test "cast durations and rates repeat the five strengths for short casts", %{mob: mob} do
    for {level, strength, rate, duration} <- [
          {1, 1, 20, 30_000},
          {3, 3, 60, 30_000},
          {5, 5, 100, 30_000},
          {6, 1, 20, 2_000},
          {10, 5, 100, 2_000}
        ] do
      cast(mob, level)

      assert %{val1: ^strength, val2: ^rate} =
               entry = StatusStorage.get_status(:mob, mob.instance_id, :sc_magicmirror)

      assert entry.expires_at - entry.started_at == duration
    end
  end

  test "reflection priority lets Mirror return a boss field but not excluded or spent hits", %{
    mob: mob
  } do
    cast(mob, 5)
    caster = %{MobState.to_combatant(mob) | class: :boss, unit_id: 2001}
    target = {:mob, mob.instance_id}
    assert {:reflect, :magic_mirror, 100, _} = settle(target, caster, %{from_caster?: false})

    assert {:deliver, 100, _} =
             settle(target, caster, %{from_caster?: false, reflectable?: false})

    assert {:deliver, 0, _} = settle(target, caster, %{}, 0)
    assert {:deliver, 100, _} = settle(target, caster, %{reflected: true})
  end

  test "reflection priority checks equipment, then Mirror, then Kaite only on a failed roll", %{
    mob: mob
  } do
    player = player(%{magic_damage_return: 100})
    target = {:player, player.character_id}
    caster = MobState.to_combatant(mob)

    for status <- [:sc_kaite, :sc_magicmirror] do
      :ok =
        Interpreter.apply_status(:player, player.character_id, status, val1: 5, duration: 30_000)
    end

    assert {:reflect, :equipment, 100, _} = settle(target, caster, %{})
    player(%{})
    assert {:reflect, :magic_mirror, 100, _} = settle(target, caster, %{})
    assert %{val2: 2} = StatusStorage.get_status(:player, player.character_id, :sc_kaite)
    :ok = Interpreter.remove_status(:player, player.character_id, :sc_magicmirror)

    :ok =
      Interpreter.apply_status(:player, player.character_id, :sc_magicmirror,
        val1: 3,
        duration: 30_000
      )

    stub(Resistance, :roll_success, fn rate -> rate > 60 end)
    assert {:reflect, :kaite, 100, _} = settle(target, caster, %{})
    assert %{val2: 1} = StatusStorage.get_status(:player, player.character_id, :sc_kaite)
  end

  test "reflection suppression preserves immunity and only Kyomu lets Kaite work", %{mob: mob} do
    player = player(%{magic_damage_return: 100, no_magic_damage: 100})
    id = player.character_id
    target = {:player, id}
    caster = MobState.to_combatant(mob)
    :ok = StatusStorage.apply_status(:player, id, :sc_kyomu)
    assert {:deliver, 0, %{immune?: true}} = settle(target, caster, %{})

    player(%{magic_damage_return: 100})
    :ok = StatusStorage.apply_status(:player, id, :sc_magicmirror, val1: 5, val2: 100)
    assert {:deliver, 100, _} = settle(target, caster, %{})
    :ok = Interpreter.apply_status(:player, id, :sc_kaite, val1: 5, duration: 30_000)
    assert {:reflect, :kaite, 100, _} = settle(target, caster, %{})
    :ok = StatusStorage.apply_status(:player, id, :sc_deadly_defeasance)
    assert {:deliver, 100, _} = settle(target, caster, %{})
  end

  test "returned damage and effects use the caster's reduction and weapon flags only in renewal",
       %{mob: mob} do
    cast(mob, 5)
    caster = player(%{reduce_damage_return: 40})
    target = {:mob, mob.instance_id}
    opts = [skill_id: 19, skill_level: 1, element: :neutral, skip_range: true]
    assert {:ok, {:player, 7201}} = MagicAttack.execute_magic_damage(caster, target, 103, opts)

    assert_received {:"$gen_cast",
                     {:unit, {:apply_damage, amount, ^target, %{reflected: true} = hit}}}

    case GameMode.mode() do
      :renewal ->
        assert amount == 62
        assert hit.proc_event.attack_flag == BattleFlags.build(:weapon, :short, false)

      :pre_renewal ->
        assert amount == 103
        assert hit.proc_event.attack_flag == BattleFlags.build(:magic, :long, true)
    end

    :ok = StatusStorage.apply_status(:player, 7201, :sc_magicrod, val1: 5, val2: 100)
    assert {:ok, {:player, 7201}} = MagicAttack.execute_magic_damage(caster, target, 103, opts)
    assert_received {:"$gen_cast", {:unit, {:restore_sp, 12}}}
  end

  defp player(equipment) do
    state =
      PlayerStateFixture.build(%{
        character_id: 7201,
        account_id: 7201,
        map_name: "prontera",
        x: 100,
        y: 100,
        stats: %{
          current_state: %{hp: 1000, sp: 100},
          derived_stats: %{max_hp: 1000, max_sp: 100, aspd: 150},
          combat_stats: %CombatStats{},
          modifiers: %{equipment: equipment}
        }
      })

    :ok = UnitRegistry.register_player(state, self())
    state
  end

  defp settle({type, id}, caster, opts, damage \\ 100) do
    hit =
      Map.merge(
        %{
          dmg_type: :magic,
          is_short: false,
          from_caster?: true,
          skill_id: 19,
          skill_level: 1,
          div: 1,
          proc: %{attacker: caster}
        },
        opts
      )

    DamageApplication.prepare_reflectable(
      type,
      id,
      damage,
      hit,
      {caster.unit_type, caster.unit_id},
      fn _ -> :ok end
    )
  end

  defp cast(mob, level) do
    row = %{
      skill: "NPC_MAGICMIRROR",
      skill_id: 671,
      level: level,
      target: :self,
      condition: %{type: :always}
    }

    assert :ok = Executor.execute(mob, row)
  end
end
