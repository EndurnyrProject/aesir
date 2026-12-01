defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHyousyourakuTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @center {150, 150}
  @ice_stone 7522
  @meteor 539
  @now 1_000

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager, name: nil, clock: fn -> @now end, schedule_tick: fn _, _ -> :ok end}
      )

    Process.put({Manager, :server}, manager)
    stub(Manager, :default_clock, fn -> @now end)
    stub(Cell, :traversable?, fn _, _, _ -> true end)
    stub(Cell, :blocks_projectiles?, fn _, _, _ -> false end)
    allow(Cell, self(), manager)

    test_pid = self()

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _source, target, opts ->
      ratio = Keyword.fetch!(opts, :skill_ratio)
      send(test_pid, {:strike, target.unit_id, ratio})
      {:ok, %{damage: ratio}}
    end)

    allow(MagicDamageCalculator, self(), manager)
    allow(Resistance, self(), manager)

    caster =
      build(:player_state,
        stats: %{
          base_stats: %{luk: 0},
          combat_stats: %CombatStats{},
          progression: %{base_level: 1, learned_skills: %{@meteor => 5}}
        },
        inventory: %{1 => %InventoryItem{nameid: @ice_stone, amount: 2, identify: 1}}
      )

    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
    %{caster: caster, manager: manager}
  end

  test "strikes once, skipping an already-frozen enemy without refreshing it", %{
    caster: caster,
    manager: manager
  } do
    frozen_id = stand_mob({149, 150})
    target_id = stand_mob({151, 150})
    :ok = StatusStorage.apply_status(:mob, frozen_id, :sc_freeze, val1: 3, duration: 30_000)
    held = StatusStorage.get_status(:mob, frozen_id, :sc_freeze)
    test_pid = self()

    stub(Resistance, :roll_rate, fn rate ->
      send(test_pid, {:freeze_rate, rate})
      rate >= 2_000
    end)

    assert {:ok, paid} = Interpreter.complete_cast(caster, @meteor, 1, :self)
    assert paid.inventory[1].amount == 1

    assert [%{center: @center} = group] =
             Storage.get_groups_by_caster(:player, caster.character_id)

    refute_received {:strike, _, _}
    assert :ok = Manager.tick(manager, group.created_at + 50)

    assert_received {:strike, ^target_id, 150}
    refute_received {:strike, _, _}
    assert_received {:freeze_rate, 2_000}
    refute_received {:freeze_rate, _}
    assert StatusStorage.get_status(:mob, frozen_id, :sc_freeze) == held

    assert %{val1: 1, started_at: started_at, expires_at: expires_at} =
             StatusStorage.get_status(:mob, target_id, :sc_freeze)

    assert expires_at - started_at == if(GameMode.mode() == :renewal, do: 8_000, else: 5_000)

    assert :ok = Manager.tick(manager, group.created_at + 75)
    refute_received {:strike, _, _}
  end

  test "a draw above the level-five chance resists Freeze but not the hit", %{
    caster: caster,
    manager: manager
  } do
    target_id = stand_mob({153, 153})
    outside_id = stand_mob({154, 153})
    test_pid = self()

    stub(Resistance, :roll_rate, fn rate ->
      send(test_pid, {:freeze_rate, rate})
      rate >= 6_001
    end)

    assert {:ok, group} = Unit.place(caster, :nj_hyousyouraku, 5, @center)
    assert :ok = Manager.tick(manager, group.created_at + 50)
    assert_received {:strike, ^target_id, 350}
    refute_received {:strike, ^outside_id, _}
    assert_received {:freeze_rate, 6_000}
    refute StatusStorage.has_status?(:mob, target_id, :sc_freeze)
  end

  test "the first pass at the expiry boundary does not strike", %{
    caster: caster,
    manager: manager
  } do
    stand_mob({151, 150})
    assert {:ok, group} = Unit.place(caster, :nj_hyousyouraku, 1, @center)
    assert :ok = Manager.tick(manager, group.created_at + 100)
    refute_received {:strike, _, _}
    refute Storage.get(group.group_id)
  end

  test "spends one Ice Stone even when every cell is refused", %{caster: caster} do
    stub(Cell, :traversable?, fn _, _, _ -> false end)

    assert {:ok, paid} = Interpreter.complete_cast(caster, @meteor, 1, :self)
    assert paid.inventory[1].amount == 1
    assert caster.stats.current_state.sp - paid.stats.current_state.sp == 40
    assert Storage.get_groups_by_caster(:player, caster.character_id) == []
  end

  defp stand_mob({x, y}) do
    id = System.unique_integer([:positive])
    mob_data = put_in(TestMob.definition(hp: 1_000).stats.luk, 0)
    mob = build(:mob_state, instance_id: id, mob_data: mob_data, map_name: @map, x: x, y: y)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
    id
  end
end
