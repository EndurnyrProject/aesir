defmodule Aesir.ZoneServer.Mmo.Skills.Npc.MonsterStatusSkillsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Combat.AtkPercent
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.MobSkill.Db
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrDevotion
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.Handlers.StatsHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        hp: 1000,
        mob_data: TestMob.definition(hp: 1000, modes: [:can_move, :can_attack])
      )
      |> TestMob.publish()
      |> MobState.set_target(2001)

    :ok = UnitRegistry.register_unit(:mob, 1001, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, 1001, 100, 100, mob.map_name)
    target = player(2001, 101)
    %{mob: mob, target: target}
  end

  test "Reverse Orcish transforms the selected enemy for twenty minutes", %{mob: mob} do
    cast(mob, 294, 1, :target)

    assert %{source_type: :mob, source_id: 1001} =
             entry = StatusStorage.get_status(:player, 2001, :sc_orcish)

    assert entry.expires_at - entry.started_at == 1_200_000
    refute StatusStorage.has_status?(:mob, 1001, :sc_orcish)
  end

  test "Invisible cloaks a monster for ten seconds through swings and casts, but not active damage",
       %{mob: mob} do
    cast(mob, 353, 1, :self)
    assert %{val1: 10, val4: 6} = entry = StatusStorage.get_status(:mob, 1001, :sc_cloaking)
    assert entry.expires_at - entry.started_at == 10_000
    Interpreter.on_committed_action(:mob, 1001, :normal_attack)
    Interpreter.on_committed_action(:mob, 1001, {:skill, 179})
    assert StatusStorage.has_status?(:mob, 1001, :sc_cloaking)

    Interpreter.on_damage(:mob, 1001, %{
      damage: 5,
      hp_after: 995,
      max_hp: 1000,
      attacker: {:player, 2001},
      element: :neutral
    })

    refute StatusStorage.has_status?(:mob, 1001, :sc_cloaking)
  end

  test "Dark Blessing requests an HP-only coma, never a held effect", %{mob: mob} do
    cast(mob, 203, 10, :target)

    assert_received {:"$gen_cast",
                     {:unit, {:apply_coma, nil, %{passive?: true, preserve_sp: true}}}}

    refute StatusStorage.has_status?(:player, 2001, :sc_coma)
  end

  test "Hell Power rolls per level and survives death", %{mob: mob} do
    expect(Resistance, :roll_rate, fn 2000 -> false end)
    cast(mob, 683, 1, :target)
    refute StatusStorage.has_status?(:player, 2001, :sc_hellpower)
    cast(mob, 683, 5, :target)
    Interpreter.remove_on_death(:player, 2001)
    assert entry = StatusStorage.get_status(:player, 2001, :sc_hellpower)
    assert entry.expires_at - entry.started_at == 180_000
  end

  test "Hell Power blocks new Devotion links without removing an existing one", %{mob: mob} do
    caster = player(2004, 102)
    assert {:ok, _} = CrDevotion.cast(caster, {:unit, 2001}, 1, CrDevotion.definition())
    cast(mob, 683, 5, :target)
    assert StatusStorage.has_status?(:player, 2001, :sc_devotion)
    Interpreter.remove_status(:player, 2001, :sc_devotion)

    assert {:failed, _, :invalid_target} =
             CrDevotion.cast(caster, {:unit, 2001}, 1, CrDevotion.definition())

    refute StatusStorage.has_status?(:player, 2001, :sc_devotion)
  end

  test "Hell Dignity affects enemies through the fourteen-cell corner", %{mob: mob} do
    player(2002, 114)
    player(2003, 115)
    cast(mob, 684, 1, :self)
    assert %{val2: 1001} = entry = StatusStorage.get_status(:player, 2002, :sc_hellpower)
    assert entry.expires_at - entry.started_at == 180_000
    refute StatusStorage.has_status?(:player, 2003, :sc_hellpower)
    refute StatusStorage.has_status?(:mob, 1001, :sc_hellpower)
  end

  test "Invincible gives infinite defense, doubled attack and strongest movement and attack haste",
       %{mob: mob} do
    cast(mob, 685, 1, :self)
    assert entry = StatusStorage.get_status(:mob, 1001, :sc_invincible)
    assert entry.expires_at - entry.started_at == 300_000
    {:noreply, buffed} = StatsHandler.handle_status_changed(:sc_invincible, :apply, mob)
    assert buffed.calculated.speed == div(mob.base.speed, 2)
    assert buffed.calculated.aspd_rate == mob.base.aspd_rate - 700
    assert AtkPercent.percent(:mob, nil, ModifierCalculator.get_all_modifiers(:mob, 1001)) == 200

    for kind <- [:weapon, :magic, :misc] do
      assert Combatant.infinite_defense?(
               MobState.to_combatant(buffed),
               BattleFlags.build(kind, :short, true)
             )
    end

    Interpreter.remove_status(:mob, 1001, :sc_invincible)

    refute Combatant.infinite_defense?(
             MobState.to_combatant(mob),
             BattleFlags.build(:weapon, :short, false)
           )
  end

  test "a level three Rebirth revives once with sixty percent HP, not a second time", %{mob: mob} do
    stub(Coordinator, :mob_died, fn _, _, _ -> send(self(), :final_death) end)
    row = build(:mob_skill_row, skill_id: 208, level: 3, state: :dead, target: :self)
    stub(Db, :rows_for, fn _ -> [row] end)
    killer = System.unique_integer([:positive])
    DirectoryHelpers.receive_as(killer)
    assert {:noreply, reborn} = CombatHandler.handle_apply_damage(1000, {:player, killer}, mob)
    refute reborn.is_dead
    assert reborn.hp == 600
    assert reborn.skill_state == :idle
    assert reborn.reborn
    assert [%{contributor: {:mob, 1001}, damage: 400}] = MobState.typed_damage_log(reborn)
    assert_received {:loot, {:mob_killed, _}}
    refute_received {:loot, {:mission_kill, _}}
    refute_received :final_death
    cast(reborn, 208, 3, :self)
    refute StatusStorage.has_status?(:mob, 1001, :sc_rebirth)
    assert {:noreply, dead} = CombatHandler.handle_apply_damage(600, {:player, killer}, reborn)
    assert dead.is_dead
    assert_received {:loot, {:mission_kill, _}}
    refute_received {:loot, {:mob_killed, _}}
    assert_received :final_death
  end

  defp cast(mob, id, level, target) do
    row = build(:mob_skill_row, skill_id: id, level: level, target: target)
    assert :ok = Executor.execute(mob, row)
  end

  defp player(id, pos) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Status#{id}",
        class: 0,
        base_level: 1,
        hp: 1000,
        sp: 100,
        last_map: "prontera",
        last_x: pos,
        last_y: pos
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, pos, pos, player.map_name)
    player
  end
end
