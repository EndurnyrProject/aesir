defmodule Aesir.ZoneServer.Mmo.CombatKnockbackTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Mimic
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell, as: SkillUnitCell
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @map_name "prontera"
  @mob_id 2001
  @from {150, 150}

  defp mob_state(x, y, modes \\ []) do
    %MobState{
      instance_id: @mob_id,
      mob_id: 1002,
      mob_data: Aesir.TestMob.definition(modes: modes),
      spawn_ref: %{},
      x: x,
      y: y,
      map_name: @map_name,
      hp: 100,
      sp: 50,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish()
  end

  defp stub_movable_mob(opts \\ []) do
    {x, y} = Keyword.get(opts, :position, {151, 150})
    modes = Keyword.get(opts, :modes, [])
    traversable? = Keyword.get(opts, :traversable?, fn _from, _to -> true end)

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {x, y, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)
    stub(Cell, :traversable?, fn @map_name, tx, ty -> traversable?.({x, y}, {tx, ty}) end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(x, y, modes), self()}}
    end)
  end

  test "a push crosses a diagonal corner without a walking path check" do
    stub_movable_mob(position: {151, 151})
    stub(Cell, :traversable?, fn @map_name, x, y -> x == y end)
    stub(Cell, :step_traversable?, fn @map_name, _from, _to -> false end)

    assert {:ok, {153, 153}} = Knockback.knockback(:mob, @mob_id, 150, 150, 2)
  end

  test "a push stops at 25 cells" do
    stub_movable_mob()
    stub(Cell, :traversable?, fn @map_name, _x, _y -> true end)

    assert {:ok, {176, 150}} = Knockback.knockback(:mob, @mob_id, 150, 150, 30)
  end

  test "a caller-named current cell drives a second push before the first has landed" do
    stub_movable_mob(position: {151, 150})

    assert {:ok, {153, 150}} =
             Knockback.knockback(:mob, @mob_id, 151, 150, 1, position: {152, 150})

    assert_received {:"$gen_cast", {:movement, {:knockback, 152, 150, @map_name, 153, 150}}}
  end

  test "a push takes the eight-sector direction away from the source" do
    stub_movable_mob(position: {154, 151})

    assert {:ok, {155, 151}} = Knockback.knockback(:mob, @mob_id, 150, 150, 1)
  end

  test "a target on the source's own cell is pushed west" do
    stub_movable_mob(position: {151, 150})

    assert {:ok, {149, 150}} = Knockback.knockback(:mob, @mob_id, 151, 150, 2)
  end

  test "skill combines native and equipment distances into one displacement" do
    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => 2})

    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})

    stub_movable_mob()

    result = %{hit?: true, target_survives?: true, coma?: false}

    assert {:ok, {156, 150}} =
             Knockback.skill(attacker, target, 18, result, base_distance: 3)

    assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 156, 150}}}
    refute_received {:"$gen_cast", {:movement, _movement}}
  end

  test "skill native gates do not suppress equipment-only distance" do
    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => 2})

    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
    result = %{hit?: true, target_survives?: false, coma?: false}
    stub_movable_mob()

    gated_options = [
      [base_distance: 3, native_enabled: false],
      [base_distance: 3, native_target_types: [:player]],
      [base_distance: 3, native_requires_survival: true]
    ]

    for opts <- gated_options do
      assert {:ok, {153, 150}} = Knockback.skill(attacker, target, 18, result, opts)

      assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 153, 150}}}
      refute_received {:"$gen_cast", {:movement, _movement}}
    end
  end

  test "skill coma counts as surviving for the native survival gate" do
    attacker = build(:player_combatant, position: @from)
    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
    result = %{hit?: true, target_survives?: false, coma?: true}
    stub_movable_mob()

    assert {:ok, {154, 150}} =
             Knockback.skill(attacker, target, 18, result,
               base_distance: 3,
               native_requires_survival: true
             )

    assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 154, 150}}}
  end

  test "skill misses and zero final distance do not request knockback" do
    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})

    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => -3})

    reject(&SpatialIndex.get_unit_position/2)

    assert :ok =
             Knockback.skill(
               attacker,
               target,
               18,
               %{hit?: false, target_survives?: true, coma?: false},
               base_distance: 5
             )

    assert :ok =
             Knockback.skill(
               attacker,
               target,
               18,
               %{hit?: true, target_survives?: true, coma?: false},
               base_distance: 3
             )
  end

  test "skill preserves a caller-supplied knockback origin" do
    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => 2})

    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
    result = %{hit?: true, target_survives?: true, coma?: false}
    stub_movable_mob()

    assert {:ok, {149, 150}} =
             Knockback.skill(attacker, target, 18, result, origin: {152, 150})

    assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 149, 150}}}
  end

  describe "a Basilica caster" do
    setup do
      stub_movable_mob()

      :ok =
        StatusStorage.apply_status(:mob, @mob_id, :sc_basilica_caster,
          val1: 1,
          duration: 20_000
        )

      :ok
    end

    test "holds its ground against a non-boss source" do
      assert {:ok, {151, 150}} = Knockback.knockback(:mob, @mob_id, 150, 150, 2)
      assert {:ok, {151, 150}} = Knockback.knockback(:mob, @mob_id, 150, 150, 2, [])
      refute_received {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}}
    end

    test "resists a forced stop" do
      assert Knockback.stop_immune?({:mob, @mob_id})
    end

    test "is moved by a boss source" do
      assert {:ok, {153, 150}} =
               Knockback.knockback(:mob, @mob_id, 150, 150, 2, source_boss?: true)

      assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 153, 150}}}
    end

    test "a boss attacker's skill knockback moves it" do
      attacker =
        build(:mob_combatant, unit_id: 9_999, position: @from)
        |> Map.put(:class, :boss)

      target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
      result = %{hit?: true, target_survives?: true, coma?: false}

      assert {:ok, {153, 150}} = Knockback.skill(attacker, target, 18, result, base_distance: 2)
    end
  end

  test "skill keeps existing boss knockback immunity" do
    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => 2})

    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
    result = %{hit?: true, target_survives?: true, coma?: false}
    stub_movable_mob(modes: [:detector, :status_immune, :knockback_immune])

    assert {:ok, {151, 150}} = Knockback.skill(attacker, target, 18, result)
    refute_received {:"$gen_cast", {:movement, _movement}}
  end

  test "skill keeps existing blocked-cell collision behavior" do
    attacker =
      build(:player_combatant, position: @from)
      |> Map.put(:equip_modifiers, %{{:add_skill_blow, 18} => 2})

    target = build(:mob_combatant, unit_id: @mob_id, position: {151, 150})
    result = %{hit?: true, target_survives?: true, coma?: false}
    stub_movable_mob(traversable?: fn _from, _to -> false end)

    assert {:ok, {151, 150}} = Knockback.skill(attacker, target, 18, result)
    assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 151, 150}}}
    refute_received {:"$gen_cast", {:movement, _movement}}
  end

  test "knockback sends expected and landing cells to the owning session" do
    test_pid = self()

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    # A wall at x == 154: cells 152 and 153 are walkable, 154 is not.
    stub(Cell, :traversable?, fn @map_name, x, _y -> x < 154 end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(151, 150), test_pid}}
    end)

    reject(&Broadcast.to_in_range/5)

    {from_x, from_y} = @from
    assert {:ok, {153, 150}} = Combat.knockback(:mob, @mob_id, from_x, from_y, 5)

    assert_received {:"$gen_cast", {:movement, {:knockback, 151, 150, @map_name, 153, 150}}}
  end

  test "hostile knockback leaves a boss mob unchanged" do
    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok,
       {MobState, mob_state(151, 150, [:detector, :status_immune, :knockback_immune]), self()}}
    end)

    reject(&Cell.step_traversable?/3)
    reject(&Broadcast.to_in_range/5)

    {from_x, from_y} = @from
    assert {:ok, {151, 150}} = Combat.knockback(:mob, @mob_id, from_x, from_y, 5)
    refute_received {:"$gen_cast", {:movement, _movement}}
  end

  test "a plain pull moves a boss mob, as a Spider Web catch does" do
    map_data = MapData.new(@map_name, 10, 10)
    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id -> {:ok, {1, 5, @map_name}} end)
    stub(MapCache, :get, fn @map_name -> {:ok, map_data} end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(1, 5, [:detector, :status_immune, :knockback_immune]), self()}}
    end)

    assert {:ok, {8, 5}} = Combat.pull_to(:mob, @mob_id, 8, 5)
    assert_received {:"$gen_cast", {:movement, {:displace, 1, 5, @map_name, 8, 5}}}
  end

  test "a player with the no_knockback equipment flag is not blown away" do
    player_id = 3001

    player =
      PlayerStateFixture.build(%{
        character_id: player_id,
        stats: %{modifiers: %{equipment: %{no_knockback: 1}}}
      })

    stub(SpatialIndex, :get_unit_position, fn :player, ^player_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    stub(UnitRegistry, :get_unit, fn :player, ^player_id ->
      {:ok, {PlayerState, player, self()}}
    end)

    reject(&Cell.step_traversable?/3)
    reject(&Broadcast.to_in_range/5)

    {from_x, from_y} = @from
    assert {:ok, {151, 150}} = Combat.knockback(:player, player_id, from_x, from_y, 5)
    refute_received {:"$gen_cast", {:movement, _movement}}
  end

  test "knockback with no walkable cell leaves the unit in place" do
    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    stub(Cell, :traversable?, fn @map_name, _x, _y -> false end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(151, 150), self()}}
    end)

    {from_x, from_y} = @from
    assert {:ok, {151, 150}} = Combat.knockback(:mob, @mob_id, from_x, from_y, 5)
  end

  test "knockback rejects a corpse before traversing a movable path" do
    corpse = %{mob_state(151, 150) | hp: 0, is_dead: true}

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    expect(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, corpse, self()}}
    end)

    reject(&Cell.step_traversable?/3)
    reject(&Broadcast.to_in_range/5)

    {from_x, from_y} = @from
    assert {:error, :target_dead} = Combat.knockback(:mob, @mob_id, from_x, from_y, 5)
  end

  test "knockback rejects a corpse when source and target share a cell" do
    corpse = %{mob_state(151, 150) | hp: 0, is_dead: true}

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)

    expect(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, corpse, self()}}
    end)

    reject(&Cell.step_traversable?/3)
    reject(&Broadcast.to_in_range/5)

    assert {:error, :target_dead} = Combat.knockback(:mob, @mob_id, 151, 150, 5)
  end

  test "knockback sends a targetable cell's displacement to its owning manager" do
    test_pid = self()

    stub(SpatialIndex, :get_unit_position, fn :skill_unit, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)
    stub(Cell, :traversable?, fn _map_name, _x, _y -> true end)

    stub(UnitRegistry, :get_unit, fn :skill_unit, @mob_id ->
      cell = %SkillUnitCell{
        cell_id: @mob_id,
        group_id: 1,
        map_name: @map_name,
        x: 151,
        y: 150,
        hp: 3_500,
        flags: SkillUnitCell.targetable()
      }

      {:ok, {SkillUnitCell, cell, test_pid}}
    end)

    reject(&Broadcast.to_in_range/5)

    {from_x, from_y} = @from
    assert {:ok, {156, 150}} = Combat.knockback(:skill_unit, @mob_id, from_x, from_y, 5)
    assert_received {:"$gen_cast", {:displace_cell, @mob_id, {151, 150, @map_name}, {156, 150}}}
  end

  test "pull-to finds a valid detour around an obstacle" do
    test_pid = self()

    map_data =
      MapData.new(@map_name, 10, 10)
      |> MapData.set_cell(4, 5, GatType.wall())
      |> MapData.set_cell(5, 5, GatType.wall())
      |> MapData.set_cell(6, 5, GatType.wall())

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {1, 5, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, map_data} end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(1, 5), test_pid}}
    end)

    assert {:ok, {8, 5}} = Combat.pull_to(:mob, @mob_id, 8, 5)

    assert_received {:"$gen_cast", {:movement, {:displace, 1, 5, @map_name, 8, 5}}}
  end

  describe "a pull with blown immunity" do
    setup do
      map_data = MapData.new(@map_name, 10, 10)
      stub(MapCache, :get, fn @map_name -> {:ok, map_data} end)
      :ok
    end

    test "leaves a unit on siege ground in place while a plain pull still moves it" do
      stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id -> {:ok, {1, 5, @map_name}} end)

      stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
        {:ok, {MobState, mob_state(1, 5), self()}}
      end)

      :ok = MapFlags.set_runtime(@map_name, :gvg, true)
      on_exit(fn -> MapFlags.clear_runtime(@map_name, :gvg) end)

      assert {:ok, {1, 5}} = Knockback.pull_to(:mob, @mob_id, 8, 5, blown_immunity: true)
      refute_received {:"$gen_cast", {:movement, _movement}}

      assert {:ok, {8, 5}} = Knockback.pull_to(:mob, @mob_id, 8, 5)
      assert_received {:"$gen_cast", {:movement, {:displace, 1, 5, @map_name, 8, 5}}}
    end

    test "leaves a no-knockback player in place while a plain pull still moves it" do
      player_id = 3001

      player =
        PlayerStateFixture.build(%{
          character_id: player_id,
          stats: %{modifiers: %{equipment: %{no_knockback: 1}}}
        })

      stub(SpatialIndex, :get_unit_position, fn :player, ^player_id ->
        {:ok, {1, 5, @map_name}}
      end)

      stub(UnitRegistry, :get_unit, fn :player, ^player_id ->
        {:ok, {PlayerState, player, self()}}
      end)

      assert {:ok, {1, 5}} = Knockback.pull_to(:player, player_id, 8, 5, blown_immunity: true)
      refute_received {:"$gen_cast", {:movement, _movement}}

      assert {:ok, {8, 5}} = Knockback.pull_to(:player, player_id, 8, 5)
      assert_received {:"$gen_cast", {:movement, {:displace, 1, 5, @map_name, 8, 5}}}
    end
  end

  test "pull-to does not cut through a blocked diagonal corner" do
    map_data =
      MapData.new(@map_name, 2, 2)
      |> MapData.set_cell(1, 0, GatType.wall())
      |> MapData.set_cell(0, 1, GatType.wall())

    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {0, 0, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, map_data} end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(0, 0), self()}}
    end)

    assert {:ok, {0, 0}} = Combat.pull_to(:mob, @mob_id, 1, 1)
    refute_received {:"$gen_cast", {:movement, {:displace, _, _, _, _, _}}}
  end

  test "knockback returns an error when the owning session is unavailable" do
    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, @map_name}}
    end)

    stub(MapCache, :get, fn @map_name -> {:ok, :map} end)
    stub(Cell, :traversable?, fn @map_name, _x, _y -> true end)
    stub(UnitRegistry, :get_unit, fn :mob, @mob_id -> {:error, :not_found} end)

    {from_x, from_y} = @from

    assert {:error, :owner_unavailable} =
             Combat.knockback(:mob, @mob_id, from_x, from_y, 5)
  end

  test "knockback returns an error when the unit map is unavailable" do
    stub(SpatialIndex, :get_unit_position, fn :mob, @mob_id ->
      {:ok, {151, 150, "missing"}}
    end)

    stub(MapCache, :get, fn "missing" -> {:error, :not_found} end)

    stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
      {:ok, {MobState, mob_state(151, 150), self()}}
    end)

    {from_x, from_y} = @from
    assert {:error, :not_found} = Combat.knockback(:mob, @mob_id, from_x, from_y, 5)
  end

  describe "stop_immune?/1" do
    test "a unit on siege or battleground ground resists a forced stop" do
      stub(UnitRegistry, :get_unit, fn :mob, @mob_id ->
        {:ok, {MobState, mob_state(151, 150), self()}}
      end)

      refute Knockback.stop_immune?({:mob, @mob_id})

      for flag <- [:gvg, :gvg_te, :battleground] do
        :ok = MapFlags.set_runtime(@map_name, flag, true)
        immune? = Knockback.stop_immune?({:mob, @mob_id})
        MapFlags.clear_runtime(@map_name, flag)
        assert immune?, "expected #{flag} ground to resist a forced stop"
      end
    end

    test "a knockback-immune mob and a no_knockback player resist a forced stop" do
      player_id = 3001

      player =
        PlayerStateFixture.build(%{
          character_id: player_id,
          map_name: @map_name,
          stats: %{modifiers: %{equipment: %{no_knockback: 1}}}
        })

      stub(UnitRegistry, :get_unit, fn
        :mob, @mob_id -> {:ok, {MobState, mob_state(151, 150, [:knockback_immune]), self()}}
        :player, ^player_id -> {:ok, {PlayerState, player, self()}}
      end)

      assert Knockback.stop_immune?({:mob, @mob_id})
      assert Knockback.stop_immune?({:player, player_id})
    end

    test "a homunculus off siege ground does not resist a forced stop" do
      homunculus = build(:homunculus_state, world_gid: 700, map_name: @map_name, x: 151, y: 150)

      stub(UnitRegistry, :get_unit, fn :homunculus, 700 ->
        {:ok, {HomunculusState, homunculus, self()}}
      end)

      refute Knockback.stop_immune?({:homunculus, 700})
    end
  end
end
