defmodule Aesir.ZoneServer.Mmo.Combat.MobSkillUnitAttackTest do
  @moduledoc """
  A monster's normal attack on a skill-unit cell: which cells it may swing at,
  the damage it shows, and the cell's HP, which a monster's hit never lowers.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Cell, as: MapCell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map_name "prontera"
  @ice_wall_attrs %{hp: 400, max_hp: 400, flags: [:targetable, :blocks_movement, :icewall]}
  @attacker_stats %{str: 20, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
    end)

    :ok
  end

  test "a monster swing on an Ice Wall shows the damage and leaves its HP unchanged" do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    mob = monster({150, 150}, nil)
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)

    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, cell.cell_id})
    assert_received {:packet, %{damage: damage}}
    assert damage == pinned_damage()
    assert %{hp: 400} = Storage.get_cell(cell.cell_id)
  end

  test "a player's summon swing on an Ice Wall lands with no equipment break" do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    owner = build(:player_state, map_name: @map_name)
    :ok = UnitRegistry.register_player(owner, self())

    flora =
      monster({150, 150}, nil, [id: 1579],
        owner_player_id: owner.character_id,
        summon_kind: :flora
      )

    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)

    assert :ok = Combat.execute_mob_attack(flora, {:skill_unit, cell.cell_id})
    assert_received {:packet, %{damage: damage}}
    assert damage == pinned_damage()
    assert %{hp: 400} = Storage.get_cell(cell.cell_id)
  end

  test "a monster swing on a trap after a skill that may not hit traps is refused" do
    mob = monster({150, 150}, 5)

    cell =
      place(116, :ht_landmine, {151, 150}, %{
        hp: 3_500,
        max_hp: 3_500,
        flags: [:targetable],
        state: %{trap_target: true}
      })

    assert {:error, :invalid_target} = Combat.execute_mob_attack(mob, {:skill_unit, cell.cell_id})
    refute_received {:packet, _}
  end

  test "a swing at a cell removed before the swing returns an error" do
    mob = monster({150, 150}, nil)
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)
    :ok = Storage.delete_cell(cell.cell_id)

    assert {:error, _gone} = Combat.execute_mob_attack(mob, {:skill_unit, cell.cell_id})
    refute_received {:packet, _}
  end

  test "a delayed swing whose cell is removed before it lands delivers nothing" do
    stub(Config, :delay_battle_damage?, fn -> true end)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    mob = monster({150, 150}, nil, attack_motion: 100)
    cell = place(87, :wz_icewall, {151, 150}, @ice_wall_attrs)

    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, cell.cell_id})
    assert_received {:packet, %{damage: _shown}}
    assert_receive {:combat, {:land_hits, at}}, 1_000

    :ok = Storage.delete_cell(cell.cell_id)
    reject(&Manager.damage_targetable_cell/4)

    assert {:noreply, %MobState{}} = CombatHandler.handle_land_hits(at, mob)
  end

  test "a monster's hit against a cell uses the cell's DEF and FLEE" do
    stub(:rand, :uniform, fn
      100 -> 50
      sides -> Mimic.call_original(:rand, :uniform, [sides])
    end)

    mob = monster({150, 150}, nil)
    hit = MobState.to_combatant(mob).combat_stats.hit
    base = if GameMode.mode() == :renewal, do: 0, else: 80
    evasive = place(87, :wz_icewall, {151, 150}, cell_combat(flee: base + hit - 40, def: 50))
    armored = place(87, :wz_icewall, {151, 151}, cell_combat(flee: base + hit - 60, def: 50))

    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, evasive.cell_id})
    assert_received {:packet, %{damage: 0}}

    assert :ok = Combat.execute_mob_attack(mob, {:skill_unit, armored.cell_id})
    assert_received {:packet, %{damage: damage}}
    assert damage == if(GameMode.mode() == :renewal, do: 45, else: 40)
  end

  test "a ranged monster hits an Ice Wall cell across open ground" do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    hydra = monster({150, 150}, nil, id: 1579, attack_range: 7)
    cell = place(87, :wz_icewall, {155, 150}, @ice_wall_attrs)
    refute MapCell.traversable?(@map_name, 155, 150)

    assert :ok = Combat.execute_mob_attack(hydra, {:skill_unit, cell.cell_id})
    assert_received {:packet, %{damage: damage}}
    assert damage == pinned_damage()
  end

  # Renewal: status ATK (STR 20 + level 30) and no weapon ATK. Pre-renewal:
  # no status ATK and a fixed 80 weapon ATK. No DEF on the default cell.
  defp pinned_damage, do: if(GameMode.mode() == :renewal, do: 50, else: 80)

  defp cell_combat(combat), do: Map.put(@ice_wall_attrs, :state, %{combat: Map.new(combat)})

  defp monster({x, y}, last_skill_id, definition \\ [], attrs \\ []) do
    atk = if GameMode.mode() == :renewal, do: 0, else: 80

    mob =
      build(
        :mob_state,
        [
          instance_id: System.unique_integer([:positive]),
          mob_data:
            TestMob.definition(
              [atk: atk, atk2: atk, level: 30, stats: @attacker_stats] ++ definition
            ),
          map_name: @map_name,
          x: x,
          y: y,
          last_skill_id: last_skill_id
        ] ++ attrs
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, x, y, @map_name)
    mob
  end

  defp place(skill_id, skill_name, position, cell_attrs) do
    placer = build(:player_state, map_name: @map_name)
    :ok = UnitRegistry.register_player(placer, self())

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _unit_type, _unit_id, _map_name -> true end},
        id: make_ref()
      )

    group_id = System.unique_integer([:positive])
    trap_state = if skill_name == :ht_landmine, do: %{trap: %TrapState{phase: :armed}}, else: %{}

    :ok =
      Manager.register(manager, %Group{
        group_id: group_id,
        skill_id: skill_id,
        skill_name: skill_name,
        level: 1,
        caster_id: placer.character_id,
        caster_type: :player,
        map_name: @map_name,
        center: position,
        cells: [position],
        next_tick_at: 0,
        expires_at: 1_000_000,
        interval: 1_000,
        visibility: :public,
        state: Map.put(trap_state, :cell_attrs, %{position => cell_attrs})
      })

    [cell] = Storage.get_cells_by_group(group_id)
    cell
  end
end
