defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKamaitachiTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.MagicDefense
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKamaitachi
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "kamaitachi_lane"
  @wind_stone 7523

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  setup do
    true = :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)

    :ok
  end

  defp player(id, {x, y}, adjust \\ & &1) do
    state =
      Aesir.Factory.build(:character,
        id: id,
        account_id: id,
        class: 25,
        last_map: @map,
        last_x: x,
        last_y: y,
        int: 50,
        hp: 100,
        sp: 100
      )
      |> PlayerState.new()
      |> adjust.()

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, id, x, y, @map)
    state
  end

  defp enemy(id, {x, y}, element \\ {:neutral, 1}) do
    mob =
      build(:mob_state,
        instance_id: id,
        mob_data: TestMob.definition(element: element, hp: 100_000),
        map_name: @map,
        x: x,
        y: y
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
  end

  defp struck do
    receive do
      {:broadcast, %SkillDamage{target_id: id}} -> [id | struck()]
      {:broadcast, _other} -> struck()
    after
      0 -> []
    end
  end

  defp cast(caster, target, level),
    do: NjKamaitachi.cast(caster, {:unit, target}, level, NjKamaitachi.definition())

  defp ninja do
    player(1001, {10, 10}, fn state ->
      %{
        state
        | stats: %{
            state.stats
            | progression: %{state.stats.progression | learned_skills: %{542 => 1}},
              current_state: %{state.stats.current_state | sp: 100}
          },
          inventory: %{1 => %InventoryItem{nameid: @wind_stone, amount: 2}}
      }
    end)
  end

  defp paid(caster), do: {caster.stats.current_state.sp, caster.inventory[1].amount}

  test "the level 1 lane is five cells long and three wide, starting at the caster's cell" do
    caster = player(1001, {10, 10})
    enemy(2001, {14, 10})
    enemy(2002, {10, 11})
    enemy(2003, {15, 10})
    enemy(2004, {12, 12})

    assert {:ok, ^caster} = cast(caster, 2001, 1)
    assert Enum.sort(struck()) == [2001, 2002]
  end

  test "a lane with no enemy strikes the primary once" do
    caster = player(1001, {10, 10})
    enemy(2001, {15, 10})

    assert {:ok, ^caster} = cast(caster, 2001, 1)
    assert struck() == [2001]
  end

  test "a lane that damaged one enemy does not strike a primary outside it" do
    caster = player(1001, {10, 10})
    enemy(2001, {15, 10})
    enemy(2002, {12, 10})

    assert {:ok, ^caster} = cast(caster, 2001, 1)
    assert struck() == [2002]
  end

  test "a lane of wind-immune enemies strikes the primary in it a second time" do
    caster = player(1001, {10, 10})
    enemy(2001, {13, 10}, {:wind, 2})
    enemy(2002, {11, 9}, {:wind, 2})

    assert {:ok, ^caster} = cast(caster, 2001, 1)
    assert Enum.frequencies(struck()) == %{2001 => 2, 2002 => 1}
  end

  describe "a fixed strike" do
    setup do
      test_pid = self()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, opts ->
        send(test_pid, {:ratio, opts[:skill_ratio]})
        {:ok, %{damage: 1234, is_critical: false}}
      end)

      enemy(2001, {12, 10})
      %{caster: player(1001, {10, 10})}
    end

    test "the ratio is 200 to 600 percent by level", %{caster: caster} do
      ratios =
        for level <- 1..5 do
          assert {:ok, ^caster} = cast(caster, 2001, level)
          assert_received {:ratio, ratio}
          ratio
        end

      assert ratios == [200, 300, 400, 500, 600]
    end

    @tag game_mode: :renewal
    test "renewal splits the hit into five equal divisions, flooring the total", %{caster: c} do
      assert {:ok, ^c} = cast(c, 2001, 1)
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 1230, _source, _metadata}}}
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal deals the hit whole", %{caster: caster} do
      assert {:ok, ^caster} = cast(caster, 2001, 1)
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 1234, _source, _metadata}}}
    end
  end

  test "the cast end spends SP on a present target and the stone only on a strike" do
    :ok = MapFlags.set_runtime(@map, :pvp, true)

    ninja = ninja()
    player(2001, {13, 10}, &%{&1 | action_state: :dead})

    player(2002, {12, 10}, fn state ->
      update_in(state.stats.modifiers.equipment, &Map.put(&1, :no_magic_damage, 100))
    end)

    enemy(2003, {11, 11})

    assert {:error, :target_not_found} = Interpreter.complete_cast(ninja, 542, 1, {:unit, 2009})

    assert {:skipped, dead, :target_dead} =
             Interpreter.complete_cast(ninja, 542, 1, {:unit, 2001})

    assert paid(dead) == {76, 2}
    assert struck() == []

    assert {:ok, immune} = Interpreter.complete_cast(ninja, 542, 1, {:unit, 2002})
    assert paid(immune) == {76, 2}
    assert_received {:broadcast, %SkillDamage{target_id: 2002, damage: 0}}

    assert {:ok, struck_once} = Interpreter.complete_cast(ninja, 542, 1, {:unit, 2003})
    assert paid(struck_once) == {76, 1}
  end

  test "a primary that leaves the map between the skill's check and its lane keeps the stone" do
    :ok = MapFlags.set_runtime(@map, :pvp, true)
    ninja = ninja()
    player(2002, {12, 10})

    stub(MagicDefense, :full_immunity?, fn primary ->
      :ok = SpatialIndex.remove_unit(:player, 2002)
      call_original(MagicDefense, :full_immunity?, [primary])
    end)

    assert {:ok, caster} = Interpreter.complete_cast(ninja, 542, 1, {:unit, 2002})
    assert paid(caster) == {76, 2}
    assert struck() == []
  end

  test "a target dead or gone by the time the skill strikes keeps the stone" do
    caster = player(1001, {10, 10})
    player(2001, {13, 10}, &%{&1 | action_state: :dead})

    assert {:ok, ^caster, :no_consume} = cast(caster, 2001, 1)
    assert {:ok, ^caster, :no_consume} = cast(caster, 2009, 1)
    assert struck() == []
  end

  describe "skill units in the lane" do
    setup do
      now = System.monotonic_time(:millisecond)

      manager =
        start_supervised!(
          {Manager,
           name: nil,
           clock: fn -> now end,
           schedule_tick: fn _, _ -> :ok end,
           unit_available?: fn _, _, _ -> true end}
        )

      Process.put({Manager, :server}, manager)
      owner = player(1101, {30, 8})
      {:ok, group} = Unit.place(owner, :ht_landmine, 1, {12, 8})
      [trap] = Storage.get_cells_by_group(group.group_id)
      test_pid = self()

      stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, target, _opts ->
        send(test_pid, {:struck, {target.unit_type, target.unit_id}})
        {:ok, %{damage: 10, is_critical: false}}
      end)

      %{trap: trap}
    end

    test "a monster's lane strikes an enemy trap, so the primary outside it is spared" do
      caster = build(:mob_state, instance_id: 2101, map_name: @map, x: 8, y: 8)
      :ok = UnitRegistry.register_unit(:mob, 2101, MobState, caster, self())
      :ok = SpatialIndex.add_unit(:mob, 2101, 8, 8, @map)

      assert {:ok, ^caster} = cast(caster, 1101, 1)
      assert_received {:struck, {:skill_unit, _id}}
      refute_received {:struck, _other}
    end

    test "a player's cast at a trap strikes it only through the fallback", %{trap: trap} do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      caster = player(1001, {8, 8})

      assert {:ok, ^caster} = cast(caster, {:skill_unit, trap.cell_id}, 1)
      assert_received {:struck, {:skill_unit, _id}}
      refute_received {:struck, _other}
    end

    test "a player's lane passes over an enemy trap and falls back to the primary" do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      caster = player(1001, {8, 8})
      enemy(2001, {30, 9})

      assert {:ok, ^caster} = cast(caster, 2001, 1)
      assert_received {:struck, {:mob, 2001}}
      refute_received {:struck, _other}
    end
  end
end
