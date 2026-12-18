defmodule Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombatTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.MobSkill.Importer
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnBowlingbash
  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McCartrevolution
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcSelfdestruction
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgRaid
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmMagnum
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "trap_combat"
  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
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

    player =
      PlayerState.new(%Character{
        id: 1,
        account_id: 1,
        name: "TrapOwner",
        last_map: @map,
        last_x: 8,
        last_y: 8,
        class: 11,
        sex: "F",
        base_level: 20,
        job_level: 20,
        hp: 100,
        sp: 100,
        str: 20,
        dex: 20,
        vit: 10,
        agi: 10,
        int: 10,
        luk: 0
      })

    UnitRegistry.register_unit(:player, 1, PlayerState, player, self())
    %{manager: manager, now: now, player: player}
  end

  test "a trap push moves its registered cell without resetting its identity or lifetime", %{
    manager: manager,
    player: player
  } do
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {10, 10})
    [original] = Storage.get_cells_by_group(group.group_id)
    deadline = Storage.get(group.group_id).expires_at

    assert {:ok, {13, 10}} = Knockback.knockback(:skill_unit, original.cell_id, 9, 10, 3)
    assert {:ok, moved} = Manager.targetable_cell(manager, original.cell_id)
    assert {moved.x, moved.y, moved.hp, moved.cell_id} == {13, 10, 3_500, original.cell_id}

    assert %{cells: [{13, 10}], center: {13, 10}, expires_at: ^deadline} =
             Storage.get(group.group_id)

    assert {:ok, {13, 10, @map}} = SpatialIndex.get_unit_position(:skill_unit, original.cell_id)
    assert {:ok, {_, ^moved, ^manager}} = UnitRegistry.get_unit(:skill_unit, original.cell_id)
    assert Storage.get_groups_at_cell(@map, 10, 10) == []
    assert [%{group_id: id}] = Storage.get_groups_at_cell(@map, 13, 10)
    assert id == group.group_id

    assert {:ok, %{hp: 0}} =
             Manager.damage_targetable_cell(manager, original.cell_id, 3_500, {:player, 1})

    assert {:ok, {16, 10}} = Knockback.knockback(:skill_unit, original.cell_id, 12, 10, 3)
    assert {:ok, %{x: 16, y: 10, hp: 0}} = Manager.targetable_cell(manager, original.cell_id)
    assert {:ok, {16, 10, @map}} = SpatialIndex.get_unit_position(:skill_unit, original.cell_id)
    assert {:ok, {_, %{hp: 0}, ^manager}} = UnitRegistry.get_unit(:skill_unit, original.cell_id)
  end

  test "a stale trap push is ignored and a wall bounds the next push", %{
    manager: manager,
    player: player
  } do
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {10, 10})
    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, {14, 10}} =
             Knockback.knockback(:skill_unit, cell.cell_id, 9, 10, 3, position: {11, 10})

    assert {:ok, ^cell} = Manager.targetable_cell(manager, cell.cell_id)

    map = MapData.new(@map, 40, 40) |> MapData.set_cell(12, 10, GatType.wall())
    :ets.insert(EtsTable.table_for(:map_cache), {@map, map})
    assert {:ok, {11, 10}} = Knockback.knockback(:skill_unit, cell.cell_id, 9, 10, 5)
    assert {:ok, %{x: 11, y: 10}} = Manager.targetable_cell(manager, cell.cell_id)
  end

  test "Ankle Snare and Ice Wall refuse knockback", %{manager: manager, player: player} do
    for {skill, position} <- [{:ht_anklesnare, {10, 10}}, {:wz_icewall, {20, 20}}] do
      assert {:ok, group} = Unit.place(player, skill, 1, position)
      [cell | _] = Storage.get_cells_by_group(group.group_id)

      assert {:ok, {cell.x, cell.y}} ==
               Knockback.knockback(:skill_unit, cell.cell_id, cell.x - 1, cell.y, 3)

      assert {:ok, ^cell} = Manager.targetable_cell(manager, cell.cell_id)
    end
  end

  test "a real trap stays targetable after lethal durability damage until the cell timer marks it used",
       %{manager: manager, now: now, player: player} do
    reject(&Coordinator.drop_items/4)

    assert {:ok, group} =
             Unit.place(player, :ht_landmine, 1, {10, 10},
               origin: :normal,
               state: %{paid_return?: true}
             )

    assert [cell] = Storage.get_cells_by_group(group.group_id)
    stored = Storage.get(group.group_id)
    Storage.update(%{stored | expires_at: now + 200})
    assert {:ok, %{hp: 3_500}} = Manager.targetable_cell(manager, cell.cell_id)

    assert {:ok, %{hp: 0}} =
             Manager.damage_targetable_cell(manager, cell.cell_id, 3_500, {:player, 1})

    assert {:ok, _, pending, :skill_unit} = TargetResolver.resolve(:skill_unit, cell.cell_id)
    assert :ok = TargetResolver.ensure_targetable(pending, :skill_unit)

    assert :ok = Manager.tick(manager, now + 100)
    assert %{state: %{trap: %{phase: :used}}, expires_at: deadline} = Storage.get(group.group_id)
    assert deadline == now + 1_600
    assert {:error, _} = Manager.targetable_cell(manager, cell.cell_id)
    assert :ok = Manager.tick(manager, deadline)
    assert Storage.get(group.group_id) == nil
  end

  test "a mob's Raid and splash hit a trap without wearing its durability", %{player: player} do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {9, 8})
    [cell] = Storage.get_cells_by_group(group.group_id)
    ref = {:skill_unit, cell.cell_id}
    caster = PlayerState.to_combatant(player)
    assert SplashTargets.select(@map, {9, 8}, 1, caster, false, target_skill_units: true) == [ref]

    mob = register_mob(3, {8, 8})
    assert {:ok, ^mob} = RgRaid.cast(mob, :self, 1, RgRaid.definition())

    assert Combat.execute_splash_attack(mob, {9, 8}, 1,
             skill_id: 137,
             skill_level: 1,
             skill_ratio: 100,
             ignore_flee: true,
             target_skill_units: true,
             typed_results: true
           ) == [ref]

    assert Storage.get_cell(cell.cell_id).hp == 3_500
  end

  test "a delayed hit on an Ice Wall cell lands, and a destroyed cell discards it", %{
    manager: manager,
    player: player
  } do
    stub(Config, :delay_battle_damage?, fn -> true end)
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    player = %{player | pending_map_load: nil}
    assert {:ok, group} = Unit.place(player, :wz_icewall, 1, {9, 8})
    cell = Enum.find(Storage.get_cells_by_group(group.group_id), &(&1.x == 9 and &1.y == 8))
    bash = [skill_id: 5, skill_level: 1, skill_ratio: 130, skip_range: true]

    assert :ok = Combat.execute_skill_attack(player, {:skill_unit, cell.cell_id}, bash)
    assert Storage.get_cell(cell.cell_id).hp == cell.hp
    assert_receive {:combat, {:land_hits, at}}, 2_000

    {:noreply, _landed} =
      CombatActionHandler.land_hits(build(:session_state, game_state: player), at)

    worn = Storage.get_cell(cell.cell_id).hp
    assert worn < cell.hp

    assert :ok = Combat.execute_skill_attack(player, {:skill_unit, cell.cell_id}, bash)
    assert_receive {:combat, {:land_hits, at}}, 2_000
    :ok = Manager.destroy(manager, group.group_id)
    reject(&Manager.damage_targetable_cell/4)

    {:noreply, _landed} =
      CombatActionHandler.land_hits(build(:session_state, game_state: player), at)

    assert Storage.get_cell(cell.cell_id) == nil
  end

  test "Magnum Break strikes an Ice Wall for any caster; only a player wears it down", %{
    player: player
  } do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(Interpreter, :apply_status, fn _, _, _, _ -> :ok end)
    assert {:ok, group} = Unit.place(player, :wz_icewall, 1, {9, 8})
    cells = Storage.get_cells_by_group(group.group_id)
    in_reach = for cell <- cells, abs(cell.y - 8) <= 2, do: cell.cell_id

    assert {:ok, ^player} = SmMagnum.cast(player, :self, 1, SmMagnum.definition())
    worn = Map.new(cells, &{&1.cell_id, Storage.get_cell(&1.cell_id).hp})
    assert Enum.all?(in_reach, &(worn[&1] < 400))

    mob = register_mob(4, {8, 8})
    test_pid = self()

    stub(Combat, :execute_splash_attack, fn caster, center, radius, opts ->
      struck = call_original(Combat, :execute_splash_attack, [caster, center, radius, opts])
      send(test_pid, {:magnum, opts[:skill_ratio], struck})
      struck
    end)

    assert Importer.classify(7) == :castable
    row = build(:mob_skill_row, skill: "SM_MAGNUM", skill_id: 7, level: 1, target: :self)
    refute match?({:error, _}, Executor.execute(mob, row, :cast_end))

    assert_received {:magnum, 120, struck}
    assert Enum.all?(in_reach, &(&1 in struck))
    assert Map.new(cells, &{&1.cell_id, Storage.get_cell(&1.cell_id).hp}) == worn
  end

  test "a summon's Self Destruction strikes a trap without wearing its durability", %{
    player: player
  } do
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {9, 8})
    [cell] = Storage.get_cells_by_group(group.group_id)
    summon = %{register_mob(5, {8, 8}) | owner_player_id: 1}

    assert {:ok, ^summon} =
             NpcSelfdestruction.cast(summon, :self, 1, NpcSelfdestruction.definition())

    assert Storage.get_cell(cell.cell_id).hp == 3_500
  end

  test "Magnum Break wears down a trap in reach", %{player: player} do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(Interpreter, :apply_status, fn _, _, _, _ -> :ok end)
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {9, 8})
    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, _player} = SmMagnum.cast(player, :self, 1, SmMagnum.definition())
    assert Storage.get_cell(cell.cell_id).hp < 3_500
  end

  test "Cart Revolution wears down a trap beside its target", %{player: player} do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    register_mob(7, {9, 8})
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {10, 8})
    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, _player} =
             McCartrevolution.cast(player, {:unit, {:mob, 7}}, 1, McCartrevolution.definition())

    assert Storage.get_cell(cell.cell_id).hp < 3_500
  end

  @tag game_mode: :renewal
  test "renewal Bowling Bash wears down a trap beside its target", %{player: player} do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    register_mob(7, {9, 8})
    assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {10, 8})
    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, _player} =
             KnBowlingbash.cast(player, {:unit, {:mob, 7}}, 1, KnBowlingbash.definition())

    assert Storage.get_cell(cell.cell_id).hp < 3_500
  end

  test "Self Destruction strikes an Ice Wall in reach", %{player: player} do
    assert {:ok, group} = Unit.place(player, :wz_icewall, 1, {9, 8})
    cells = Storage.get_cells_by_group(group.group_id)
    full = Map.new(cells, &{&1.cell_id, &1.hp})

    assert {:ok, _player} =
             NpcSelfdestruction.cast(player, :self, 1, NpcSelfdestruction.definition())

    assert Enum.all?(cells, &(Storage.get_cell(&1.cell_id).hp < full[&1.cell_id]))
  end

  describe "classic Bowling Bash chain" do
    setup do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
      test_pid = self()

      stub(Combat, :execute_skill_attack, fn caster, ref, opts ->
        result =
          if elem(ref, 0) == :skill_unit,
            do: call_original(Combat, :execute_skill_attack, [caster, ref, opts]),
            else: :ok

        send(test_pid, {:struck, ref, result})
        result
      end)

      :ok
    end

    test "a monster's roll collides with an Ice Wall, which takes the hit and stays put", %{
      player: player
    } do
      walls = place_ice_wall(player)
      target = %{player | character_id: 2, x: 11, y: 10}
      UnitRegistry.register_unit(:player, 2, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, 2, 11, 10, @map)
      caster = %{register_mob(3, {10, 10}) | dir: 6}

      bowl(caster, %{unit_type: :player, unit_id: 2}, 3, fn 8 -> 6 end)

      struck = struck()
      assert Enum.count(struck, &(&1 == {{:player, 2}, :ok})) == 2

      for {{:skill_unit, cell_id} = ref, {x, y}} <- walls do
        assert {ref, :ok} in struck
        assert {:ok, {^x, ^y, @map}} = SpatialIndex.get_unit_position(:skill_unit, cell_id)
      end
    end

    test "a player's roll passes an Ice Wall by", %{player: player} do
      place_ice_wall(player)
      register_mob(7, {11, 10})
      :ok = SpatialIndex.add_unit(:mob, 7, 11, 10, @map)
      caster = %{player | x: 10, y: 10, dir: 6}

      bowl(caster, %{unit_type: :mob, unit_id: 7}, 3, fn _ -> flunk("no chained enemy") end)

      assert struck() == [{{:mob, 7}, :ok}, {{:mob, 7}, :ok}]
    end

    test "a monster's roll bowls a live trap, pushing and striking it without wearing it", %{
      manager: manager,
      player: player
    } do
      assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {13, 10})
      [cell] = Storage.get_cells_by_group(group.group_id)
      target = %{player | character_id: 2, x: 11, y: 10}
      UnitRegistry.register_unit(:player, 2, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, 2, 11, 10, @map)
      caster = %{register_mob(3, {10, 10}) | dir: 6}

      bowl(caster, %{unit_type: :player, unit_id: 2}, 3, fn 8 -> 6 end)

      assert struck() == [
               {{:skill_unit, cell.cell_id}, :ok},
               {{:skill_unit, cell.cell_id}, :ok},
               {{:player, 2}, :ok},
               {{:player, 2}, :ok}
             ]

      assert {:ok, %{x: 14, y: 10, hp: 3_500}} = Manager.targetable_cell(manager, cell.cell_id)
    end

    test "a rolling mine stops at its first landing before it can bowl the next player", %{
      manager: manager,
      player: player
    } do
      assert {:ok, group} = Unit.place(player, :ht_landmine, 1, {13, 10})
      [cell] = Storage.get_cells_by_group(group.group_id)
      target = %{player | character_id: 2, x: 16, y: 10}
      UnitRegistry.register_unit(:player, 2, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, 2, 16, 10, @map)
      caster = %{register_mob(3, {12, 10}) | dir: 6}
      pause_first_move(manager)

      bowl(caster, %{unit_type: :skill_unit, unit_id: cell.cell_id}, 10, fn 8 -> 6 end)

      assert {:ok, %{x: 14, y: 10}} = Manager.targetable_cell(manager, cell.cell_id)
      assert struck() == List.duplicate({{:skill_unit, cell.cell_id}, :ok}, 2)
    end
  end

  # Hold the mine off the index until the caster asks for its landing or scans without it.
  defp pause_first_move(manager) do
    caster = self()
    pending = make_ref()
    Process.put(pending, true)

    stub(SpatialIndex, :remove_skill_unit, fn id ->
      :ok = call_original(SpatialIndex, :remove_skill_unit, [id])

      if self() == manager and is_nil(Process.put(pending, true)) do
        send(caster, :off_index)
        assert_receive :resume_move, 1_000
      end

      :ok
    end)

    stub(Manager, :targetable_cell, fn pid, id ->
      if Process.delete(pending), do: send(manager, :resume_move)
      call_original(Manager, :targetable_cell, [pid, id])
    end)

    stub(SpatialIndex, :get_all_units_in_range, fn map, x, y, radius ->
      if self() == caster and x == 14, do: assert_receive(:off_index, 1_000)
      refs = call_original(SpatialIndex, :get_all_units_in_range, [map, x, y, radius])

      if self() == caster and Process.delete(pending) do
        send(manager, :resume_move)
        :sys.get_state(manager)
      end

      refs
    end)
  end

  defp place_ice_wall(player) do
    assert {:ok, group} = Unit.place(player, :wz_icewall, 1, {13, 10})

    walls =
      for cell <- Storage.get_cells_by_group(group.group_id),
          cell.x in 11..13 and cell.y in 9..11,
          into: %{},
          do: {{:skill_unit, cell.cell_id}, {cell.x, cell.y}}

    assert map_size(walls) > 0
    walls
  end

  defp bowl(caster, primary, level, rng) do
    KnBowlingbash.cast_at(
      :pre_renewal,
      caster,
      primary,
      level,
      KnBowlingbash.definition(),
      rng
    )
  end

  defp struck do
    receive do
      {:struck, ref, result} -> [{ref, result} | struck()]
    after
      0 -> []
    end
  end

  defp register_mob(id, {x, y}) do
    {:ok, data} = Mobs.by_id(1002)

    mob =
      %MobState{
        instance_id: id,
        mob_id: 1002,
        mob_data: data,
        spawn_ref: nil,
        x: x,
        y: y,
        map_name: @map,
        hp: 55,
        sp: 1,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 55, max_sp: 1)

    UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    mob
  end

  test "exhausting a captured Ankle Snare ends the hold on the next timer pass", %{
    manager: manager,
    now: now,
    player: player
  } do
    assert {:ok, group} = Unit.place(player, :ht_anklesnare, 1, {10, 10})
    target = %{player | character_id: 2, x: 10, y: 10}
    UnitRegistry.register_unit(:player, 2, PlayerState, target, self())

    assert :ok =
             Interpreter.apply_status(:player, 2, :sc_ankle,
               val1: 1,
               val2: group.group_id,
               caster_id: 1,
               duration: 5_000,
               no_avoid: true
             )

    stored = Storage.get(group.group_id)

    state =
      stored.state
      |> Map.put(:trap, %{stored.state.trap | phase: :captured})
      |> Map.put(:caught, {:player, 2})

    Storage.update(%{stored | state: state, visibility: :public})
    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, %{hp: 0}} =
             Manager.damage_targetable_cell(manager, cell.cell_id, 3_500, {:player, 1})

    assert StatusStorage.has_status?(:player, 2, :sc_ankle)
    Manager.tick(manager, now + 100)
    assert Storage.get(group.group_id) == nil
    refute StatusStorage.has_status?(:player, 2, :sc_ankle)
  end

  test "a gone-off Talkie Box is a used trap and no longer an attack target", %{
    manager: manager,
    player: player
  } do
    assert {:ok, group} =
             Unit.place(player, :ht_talkiebox, 1, {10, 10}, state: %{message: "Hello"})

    [cell] = Storage.get_cells_by_group(group.group_id)

    assert {:ok, %{hp: 1}} =
             Manager.damage_targetable_cell(manager, cell.cell_id, 9_999, {:player, 1})

    stored = Storage.get(group.group_id)
    state = Map.put(stored.state, :trap, %{stored.state.trap | phase: :used})
    Storage.update(%{stored | state: state})
    assert {:error, :not_targetable} = Manager.targetable_cell(manager, cell.cell_id)

    assert {:error, :not_targetable} =
             Manager.damage_targetable_cell(manager, cell.cell_id, 9_999, {:player, 1})
  end

  test "a trap whose natural deadline meets its exhaustion never returns an item", %{
    manager: manager,
    now: now,
    player: player
  } do
    reject(&Coordinator.drop_items/4)

    assert {:ok, group} =
             Unit.place(player, :ht_landmine, 1, {10, 10},
               origin: :normal,
               state: %{paid_return?: true}
             )

    stored = Storage.get(group.group_id)
    Storage.update(%{stored | expires_at: now + 100})
    [cell] = Storage.get_cells_by_group(group.group_id)
    Manager.damage_targetable_cell(manager, cell.cell_id, 3_500, {:player, 1})
    Manager.tick(manager, now + 100)
    assert Storage.get(group.group_id) == nil
  end
end
