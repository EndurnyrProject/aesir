defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKaensinTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @center {150, 150}
  @flame_cell {151, 150}
  @now 1_000

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager, name: nil, clock: fn -> @now end, schedule_tick: fn _pid, _interval -> :ok end}
      )

    Process.put({Manager, :server}, manager)
    stub(Manager, :default_clock, fn -> @now end)
    stub(Cell, :traversable?, fn _map, _x, _y -> true end)
    stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)
    allow(Cell, self(), manager)
    allow(Combat, self(), manager)

    {:ok, manager: manager}
  end

  test "lays the full square except the caster's cell" do
    caster = build(:player_state)

    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 10, @center)
    assert length(group.cells) == 24
    refute @center in group.cells
    assert {148, 148} in group.cells
    assert {152, 152} in group.cells
    assert group.map_name == @map
  end

  test "a cell strikes one enemy five times at level 1, then only that cell disappears", %{
    manager: manager
  } do
    caster = build(:player_state)
    watch_strikes(caster, 1)
    id = stand_mob(@flame_cell)
    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 1, @center)
    refute_received {:strike, _}

    for pass <- 1..5 do
      assert :ok = Manager.tick(manager, @now + 100 * pass)
      assert_received {:strike, ^id}
      refute_received {:strike, _}
    end

    refute @flame_cell in Storage.get(group.group_id).cells
    assert length(Storage.get(group.group_id).cells) == 23
    assert :ok = Manager.tick(manager, @now + 600)
    refute_received {:strike, _}
  end

  test "two enemies share one cell's budget in newest-first order", %{manager: manager} do
    caster = build(:player_state)
    watch_strikes(caster, 1)
    b = stand_mob(@flame_cell)
    a = stand_mob(@flame_cell)
    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 1, @center)

    for pass <- 1..2 do
      assert :ok = Manager.tick(manager, @now + 100 * pass)
      assert_received {:strike, first}
      assert_received {:strike, second}
      assert {first, second} == {a, b}
    end

    assert :ok = Manager.tick(manager, @now + 300)
    assert_received {:strike, ^a}
    refute_received {:strike, _}
    refute @flame_cell in Storage.get(group.group_id).cells
  end

  test "level 10 spends nine strikes and a missing caster leaves the remaining cells to expire",
       %{
         manager: manager
       } do
    caster = build(:player_state)
    watch_strikes(caster, 10)
    id = stand_mob(@flame_cell)
    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 10, @center)

    for pass <- 1..9 do
      assert :ok = Manager.tick(manager, @now + 100 * pass)
      assert_received {:strike, ^id}
    end

    refute @flame_cell in Storage.get(group.group_id).cells
    stand_mob({150, 151})
    stub(Combat, :resolve_combatant, fn :player, _id -> {:error, :not_found} end)

    assert :ok = Manager.tick(manager, @now + 19_999)
    refute_received {:strike, _}
    assert Storage.get(group.group_id)
    assert :ok = Manager.tick(manager, @now + 20_000)
    refute_received {:strike, _}
    refute Storage.get(group.group_id)
  end

  test "a dead player can still strike until disconnect", %{manager: manager} do
    caster = stand_player(@center)
    caster_id = caster.character_id
    stand_mob(@flame_cell)
    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 1, @center)

    dead = put_in(%{caster | action_state: :dead}.stats.current_state.hp, 0)
    assert :ok = UnitRegistry.update_unit_state(:player, caster_id, dead)
    assert :ok = Lifecycle.publish_death(:player, caster_id, @map)
    assert :ok = Manager.tick(manager, @now + 100)
    assert Storage.get(group.group_id)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, _, %{skill_id: 535}}}}
    assert damage > 0

    stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, nil} end)
    stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, nil} end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _ -> :ok end)
    stub(StatusPersistence, :save_statuses, fn ^caster_id -> :ok end)

    session = build(:session_state, game_state: dead, connection_monitor_ref: make_ref())
    assert :ok = PlayerSession.terminate(:normal, session)
    assert :ok = Manager.tick(manager, @now + 200)
    refute Storage.get(group.group_id)
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, %{skill_id: 535}}}}
  end

  test "a resolvable dead mob spends admitted strikes without damaging its enemy", %{
    manager: manager
  } do
    caster_id = stand_mob(@center)
    assert {:ok, {MobState, caster, _pid}} = UnitRegistry.get_unit(:mob, caster_id)
    stand_player(@flame_cell)
    assert {:ok, group} = Unit.place(caster, :nj_kaensin, 1, @center)

    assert :ok = UnitRegistry.update_unit_state(:mob, caster_id, %{caster | hp: 0, is_dead: true})
    assert :ok = Lifecycle.publish_death(:mob, caster_id, @map)

    for pass <- 1..4 do
      assert :ok = Manager.tick(manager, @now + 100 * pass)
      assert @flame_cell in Storage.get(group.group_id).cells
    end

    assert :ok = Manager.tick(manager, @now + 500)
    refute @flame_cell in Storage.get(group.group_id).cells
    refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, %{skill_id: 535}}}}
  end

  test "replaces its old formation and Deluge without inheriting their lifetimes" do
    caster = build(:player_state)
    assert {:ok, old} = Unit.place(caster, :nj_kaensin, 1, @center)
    assert {:ok, deluge} = Unit.place(caster, :sa_deluge, 1, {170, 170})
    assert {:ok, next} = Unit.place(caster, :nj_kaensin, 1, @center)

    refute Storage.get(old.group_id)
    refute Storage.get(deluge.group_id)
    assert Storage.get(next.group_id).expires_at == @now + 20_000
  end

  test "cast completion spends SP and a stone and clears old fields even with no reachable cells" do
    caster =
      build(:player_state,
        stats: %{progression: %{learned_skills: %{535 => 1}}},
        inventory: %{1 => %InventoryItem{nameid: 7521, amount: 2, identify: 1}}
      )

    assert {:ok, old} = Unit.place(caster, :nj_kaensin, 1, @center)
    assert {:ok, deluge} = Unit.place(caster, :sa_deluge, 1, {170, 170})
    stub(Cell, :traversable?, fn _map, _x, _y -> false end)

    assert {:ok, paid} = Interpreter.complete_cast(caster, 535, 1, :self)
    assert paid.stats.current_state.sp == caster.stats.current_state.sp - 25
    assert paid.inventory[1].amount == 1
    refute Storage.get(old.group_id)
    refute Storage.get(deluge.group_id)
    assert Storage.get_groups_by_caster(:player, caster.character_id) == []
  end

  test "a later Land Protector from another caster sweeps the formation" do
    assert {:ok, group} = Unit.place(build(:player_state), :nj_kaensin, 1, @center)

    assert {:ok, _protector} =
             Unit.place(build(:player_state), :sa_landprotector, 1, @center)

    refute Storage.get(group.group_id)
  end

  defp watch_strikes(caster, level) do
    test = self()
    id = caster.character_id

    combatant = build(:player_combatant, unit_id: id, map_name: @map, position: @center)
    stub(Combat, :resolve_combatant, fn :player, ^id -> {:ok, combatant} end)

    stub(Combat, :apply_skill_unit_damage, fn ^combatant,
                                              :mob,
                                              target,
                                              535,
                                              ^level,
                                              :fire,
                                              50,
                                              [] ->
      send(test, {:strike, target})
      :ok
    end)
  end

  defp stand_player({x, y}) do
    player =
      build(:player_state,
        x: x,
        y: y,
        stats: %{
          combat_stats: %CombatStats{
            matk: 200,
            matk_min: 200,
            matk_max: 200,
            mdef: 0,
            soft_mdef: 0
          },
          derived_stats: %{aspd: 150},
          progression: %{base_level: 90, job_level: 50}
        }
      )

    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    SpatialIndex.add_unit(:player, player.character_id, x, y, @map)
    player
  end

  defp stand_mob({x, y}) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        map_name: @map,
        x: x,
        y: y
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    SpatialIndex.add_unit(:mob, mob.instance_id, x, y, @map)
    mob.instance_id
  end
end
