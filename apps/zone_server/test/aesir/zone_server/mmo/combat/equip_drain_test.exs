defmodule Aesir.ZoneServer.Mmo.Combat.EquipDrainTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Combat.EquipDrain
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionState

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "each hand rolls and rounds independently, ignoring ammunition and shield scripts" do
    program = [
      {:bonus, :hp_drain_rate, 1_000},
      {:bonus, :hp_drain_percent, 1},
      {:bonus, :sp_drain_rate, 1_000},
      {:bonus, :sp_drain_percent, -1},
      {:bonus, {:sp_drain_race, :all}, 3}
    ]

    mods =
      for slot <- [nil, :weapon, :arrow, :shield], reduce: %{} do
        acc ->
          result = EquipScript.evaluate(program, %{lr_flag: slot})
          Map.merge(acc, result.modifiers, fn _, a, b -> a + b end)
      end

    attacker = build(:player_combatant, equip_modifiers: mods)
    assert EquipDrain.roll(attacker, build(:mob_combatant), 10) == {2, 4}
    assert EquipDrain.roll(attacker, build(:mob_combatant), 0) == {0, 0}
    assert EquipDrain.roll(attacker, attacker, 10) == {0, 0}
  end

  test "caster gains cap per hit, spend SP down to zero and never heal after fatal loss" do
    caster = build(:player_state)
    caster = put_in(caster.stats.derived_stats.max_hp, 50)
    caster = put_in(caster.stats.derived_stats.max_sp, 100)
    caster = put_in(caster.stats.current_state.hp, 49)
    caster = put_in(caster.stats.current_state.sp, 95)

    spent = EquipDrain.settle(caster, [{10, 10}, {-5, -12}])
    assert %{hp: 45, sp: 88} = spent.stats.current_state
    assert spent.pending_drain_damages == [{5, 45}]

    dead = EquipDrain.settle(caster, [{-60, -110}, {20, 10}])
    assert %{hp: 0, sp: 0} = dead.stats.current_state
    assert dead.pending_drain_damages == [{49, 0}]
  end

  test "No Recovery does not block passive SP drain, and a negative bonus spends SP" do
    caster = build(:player_state)
    caster = put_in(caster.stats.derived_stats.max_sp, 100)
    caster = put_in(caster.stats.current_state.sp, 10)
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)
    :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_norecover_state)
    session = %SessionState{game_state: caster, connection_pid: self()}

    {:noreply, session} = PlayerSession.handle_info({:combat, {:restore_sp, 7}}, session)
    assert session.game_state.stats.current_state.sp == 17
    {:noreply, session} = PlayerSession.handle_info({:combat, {:restore_sp, -20}}, session)
    assert session.game_state.stats.current_state.sp == 0
  end

  test "only the three Ranger traps qualify without a weapon flag" do
    for id <- [2239, 2253, 2254] do
      assert EquipDrain.eligible?(%{skill_id: id, hit_info: %{dmg_type: :misc}})
    end

    refute EquipDrain.eligible?(%{skill_id: 2239, hit_info: %{dmg_type: :magic}})
    refute EquipDrain.eligible?(%{skill_id: 116, hit_info: %{dmg_type: :misc}})
  end

  test "sums signed flat bonuses for the target's race and class including all" do
    mods = %{
      {:hp_drain_race, :undead} => 2,
      {:left_hp_drain_class, :all} => 3,
      {:sp_drain_class, :boss} => 4,
      {:left_sp_drain_race, :all} => -2,
      hp_drain_value: 6,
      left_sp_drain_value: 2,
      sp_drain_value: -7
    }

    attacker = build(:player_combatant, equip_modifiers: mods)
    boss = build(:mob_combatant, race: :undead, class: :boss)
    assert EquipDrain.roll(attacker, boss, 50) == {11, -3}
    assert EquipDrain.roll(attacker, %{boss | race: :brute, class: :guardian}, 50) == {3, -2}
    assert EquipDrain.roll(%{boss | equip_modifiers: mods}, attacker, 50) == {0, 0}
  end
end
