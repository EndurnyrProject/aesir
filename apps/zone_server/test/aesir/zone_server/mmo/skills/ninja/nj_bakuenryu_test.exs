defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjBakuenryuTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjBakuenryu
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @skill 536
  @flame_stone 7521
  @now 1_000
  @map "prontera"

  setup :set_mimic_from_context

  defp group(level) do
    %Group{
      group_id: 1,
      skill_id: 536,
      skill_name: :nj_bakuenryu,
      level: level,
      caster_id: 1000,
      caster_type: :player,
      map_name: "prontera",
      center: {150, 150},
      cells: [],
      interval: 1_000,
      state: %{}
    }
  end

  describe "cast end and field passes" do
    setup context do
      setup_ets_tables(context)

      manager =
        start_supervised!(
          {Manager, name: nil, clock: fn -> @now end, schedule_tick: fn _, _ -> :ok end}
        )

      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> @now end)
      stub(Cell, :traversable?, fn _, _, _ -> true end)
      stub(Cell, :blocks_projectiles?, fn _, _, _ -> false end)
      allow(Cell, self(), manager)

      caster =
        build(:player_state,
          x: 147,
          y: 150,
          stats: %{combat_stats: %CombatStats{}, progression: %{learned_skills: %{@skill => 1}}},
          inventory: %{1 => %InventoryItem{nameid: @flame_stone, amount: 2, identify: 1}}
        )

      :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
      %{caster: caster, manager: manager}
    end

    test "a skill-immune target refuses the cast after SP but before the Flame Stone", %{
      caster: caster
    } do
      id = stand_mob(150, [:skill_immune])

      assert {:failed, paid, :skill_not_allowed, :type1_only} =
               Interpreter.complete_cast(caster, @skill, 1, {:unit, {:mob, id}})

      assert paid.stats.current_state.sp == caster.stats.current_state.sp - 20
      assert paid.inventory[1].amount == 2
      assert Storage.get_groups_by_caster(:player, caster.character_id) == []
    end

    test "a pass before expiry hits both enemies once and floors each strike", %{
      caster: caster,
      manager: manager
    } do
      target = stand_mob(150)
      neighbor = stand_mob(152)
      immune = stand_mob(149, [:skill_immune])
      outside = stand_mob(153)
      test_pid = self()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _source, defender, opts ->
        send(test_pid, {:strike, defender.unit_id, opts[:skill_ratio]})
        {:ok, %{damage: 302}}
      end)

      allow(MagicDamageCalculator, self(), manager)
      assert {:ok, paid} = Interpreter.complete_cast(caster, @skill, 1, {:unit, {:mob, target}})
      assert paid.inventory[1].amount == 1

      assert [%{center: {150, 150}} = group] =
               Storage.get_groups_by_caster(:player, caster.character_id)

      refute_received {:strike, _, _}

      assert :ok = Manager.tick(manager, group.created_at + 50)
      assert_received {:strike, ^target, 300}
      assert_received {:strike, ^neighbor, 300}
      refute_received {:strike, ^outside, _}
      refute_received {:strike, ^immune, _}

      assert_received {:"$gen_cast",
                       {:combat, {:apply_damage, 300, _, %{skill_id: @skill, div: 3}}}}

      assert_received {:"$gen_cast",
                       {:combat, {:apply_damage, 300, _, %{skill_id: @skill, div: 3}}}}

      assert :ok = Manager.tick(manager, group.created_at + 75)
      refute_received {:strike, _, _}
    end

    test "the first pass at exactly 100 ms expires without a strike", %{
      caster: caster,
      manager: manager
    } do
      target = stand_mob(150)
      assert {:ok, _paid} = Interpreter.complete_cast(caster, @skill, 1, {:unit, {:mob, target}})
      assert [group] = Storage.get_groups_by_caster(:player, caster.character_id)

      assert :ok = Manager.tick(manager, group.created_at + 100)
      refute Storage.get(group.group_id)
      refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, %{skill_id: @skill}}}}
    end

    test "an empty footprint still spends one Flame Stone", %{caster: caster} do
      target = stand_mob(150)
      stub(Cell, :traversable?, fn _, _, _ -> false end)

      assert {:ok, paid} = Interpreter.complete_cast(caster, @skill, 1, {:unit, {:mob, target}})
      assert paid.inventory[1].amount == 1
      assert Storage.get_groups_by_caster(:player, caster.character_id) == []
    end
  end

  defp stand_mob(x, modes \\ []) do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, x: x, y: 150)
    mob = put_in(mob.calculated.mode, MobMode.mask(modes))
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, 150, @map)
    id
  end

  test "the field is the 5x5 square on the target's cell, one 100 ms pass" do
    assert {:ok, placement} = NjBakuenryu.on_place(group(1))
    assert length(placement.cells) == 25
    assert {148, 148} in placement.cells and {152, 152} in placement.cells

    assert %{duration: 100, interval: 1_000, unit_range: 0, path_check: true} = placement
  end

  test "each enemy is struck for 300..900 percent in three floored divisions" do
    test_pid = self()
    stub(Combat, :resolve_combatant, fn :player, 1000 -> {:ok, %{unit_id: 1000}} end)

    stub(Combat, :apply_skill_unit_damage, fn _c, :mob, 7, 536, level, :fire, ratio, opts ->
      send(test_pid, {:hit, level, ratio, opts[:hit_divisions]})
      :ok
    end)

    for level <- 1..5, do: NjBakuenryu.on_unit_hit(group(level), {150, 150}, {:mob, 7}, 0)

    for {level, ratio} <- [{1, 300}, {2, 450}, {3, 600}, {4, 750}, {5, 900}],
        do: assert_received({:hit, ^level, ^ratio, -3})
  end
end
