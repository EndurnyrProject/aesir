defmodule Aesir.ZoneServer.Mmo.Skill.TrapTargetTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.ItemCast
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @bash 5
  @cold_bolt 14
  @fire_ball 17
  @investigate 266
  @trap_cell {51, 50}
  @ice_wall_cell {50, 51}
  @pillar_cell {49, 50}

  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> 0 end,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _type, _id, _map -> true end},
        id: make_ref()
      )

    owner = build(:mob_state, instance_id: 300, x: 60, y: 60)
    :ok = UnitRegistry.register_unit(:mob, owner.instance_id, MobState, owner, self())
    :ok = SpatialIndex.add_unit(:mob, owner.instance_id, 60, 60, owner.map_name)

    caster =
      build(:player_state,
        character_id: 1,
        x: 50,
        y: 50,
        stats: %{
          combat_stats: %CombatStats{},
          progression: %{
            job_id: 0,
            base_level: 50,
            job_level: 50,
            learned_skills: %{@bash => 1, @cold_bolt => 1, @fire_ball => 1}
          }
        }
      )

    :ok = UnitRegistry.register_player(caster, self())
    :ok = SpatialIndex.add_player(caster.character_id, 50, 50, caster.map_name)

    %{
      manager: manager,
      owner: owner,
      caster: caster,
      trap: place(manager, trap_group(owner)),
      ice_wall: place(manager, ice_wall_group(owner))
    }
  end

  describe "trap targets" do
    test "Bash at an armed trap fails at cast end with trap durability unchanged", %{
      caster: caster,
      trap: trap
    } do
      assert {:error, :invalid_target} = Interpreter.cast(caster, @bash, 1, {:unit, trap.cell_id})
      assert %{hp: 3_500} = Storage.get_cell(trap.cell_id)
    end

    test "Investigate may complete on the same trap", %{caster: caster, trap: trap} do
      assert :ok =
               CastConditions.check_castend_target(
                 caster,
                 {:unit, trap.cell_id},
                 definition(@investigate)
               )
    end

    test "Bash may complete on an Ice Wall cell", %{caster: caster, ice_wall: ice_wall} do
      assert :ok =
               CastConditions.check_castend_target(
                 caster,
                 {:unit, ice_wall.cell_id},
                 definition(@bash)
               )
    end

    test "Cold Bolt at a trap starts casting and fails only at cast end", %{
      caster: caster,
      trap: trap
    } do
      target = {:unit, trap.cell_id}

      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @cold_bolt, 1, target)
      assert {:error, :invalid_target} = Interpreter.complete_cast(casting, @cold_bolt, 1, target)
    end

    test "Cold Bolt fails generically when its trap goes off mid-cast", %{
      caster: caster,
      trap: trap
    } do
      target = {:unit, trap.cell_id}

      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @cold_bolt, 1, target)
      use_trap(trap)
      assert {:error, :invalid_target} = Interpreter.complete_cast(casting, @cold_bolt, 1, target)
    end

    test "a stunned caster's Cold Bolt at a trap still fails generically", %{
      caster: caster,
      trap: trap
    } do
      target = {:unit, trap.cell_id}

      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @cold_bolt, 1, target)
      :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_stun)

      assert {:error, :invalid_target} = Interpreter.complete_cast(casting, @cold_bolt, 1, target)

      assert {:error, :invalid_target} =
               ItemCast.complete_item_cast(caster, @cold_bolt, 1, target)
    end
  end

  describe "trap as primary target" do
    test "Napalm Beat, Fire Ball, Blitz Beat, Grimtooth and Raging Thrust refuse it silently", %{
      caster: caster,
      trap: trap
    } do
      for skill_id <- [11, 17, 129, 137, 273] do
        definition = definition(skill_id)
        assert definition.target_trap

        assert {:error, :target_restricted} =
                 CastConditions.check_castend_target(caster, {:unit, trap.cell_id}, definition),
               "skill #{skill_id}"
      end
    end

    test "Fire Ball at a used trap still casts, then is refused silently", %{
      caster: caster,
      trap: trap
    } do
      target = {:unit, trap.cell_id}
      use_trap(trap)

      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @fire_ball, 1, target)

      assert {:error, :target_restricted} =
               Interpreter.complete_cast(casting, @fire_ball, 1, target)
    end
  end

  describe "classic Fire Pillar" do
    @describetag game_mode: :pre_renewal

    test "the fired pillar is a new trap target, and a used trap after its burst", %{
      manager: manager,
      owner: owner,
      caster: caster
    } do
      waiting = place(manager, pillar_group(owner))
      waiting_target = {:unit, waiting.cell_id}

      assert :ok = CastConditions.check_castend_presence(caster, waiting_target)

      assert :ok =
               CastConditions.check_castend_target(
                 caster,
                 waiting_target,
                 definition(@investigate)
               )

      assert {:error, :invalid_target} =
               CastConditions.check_castend_target(caster, waiting_target, definition(@bash))

      fired = fire(manager, waiting)
      target = {:unit, fired.cell_id}

      assert {:error, :target_not_found} =
               CastConditions.check_castend_presence(caster, waiting_target)

      assert :ok = CastConditions.check_castend_target(caster, target, definition(@investigate))
      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @cold_bolt, 1, target)
      assert {:error, :invalid_target} = Interpreter.complete_cast(casting, @cold_bolt, 1, target)

      group = Storage.get(fired.group_id)
      :ok = Storage.update(%{group | state: %{group.state | phase: :used}})

      assert :ok = CastConditions.check_castend_presence(caster, target)

      assert {:error, :invalid_target} =
               CastConditions.check_castend_target(caster, target, definition(@investigate))
    end
  end

  describe "renewal Fire Pillar" do
    @describetag game_mode: :renewal

    test "a cast at a waiting pillar that fires mid-cast loses its target", %{
      manager: manager,
      owner: owner,
      caster: caster
    } do
      waiting = place(manager, pillar_group(owner))
      target = {:unit, waiting.cell_id}

      assert {:casting, casting, _info} = Interpreter.begin_cast(caster, @cold_bolt, 1, target)
      fire(manager, waiting)

      assert {:error, :target_not_found} =
               Interpreter.complete_cast(casting, @cold_bolt, 1, target)
    end
  end

  defp fire(manager, waiting) do
    :ok = Manager.tick(manager, 1_000)
    assert %Group{state: %{phase: :active}} = Storage.get(waiting.group_id)
    assert [fired] = Storage.get_cells_by_group(waiting.group_id)
    assert fired.cell_id != waiting.cell_id
    fired
  end

  defp definition(skill_id) do
    {:ok, definition} = Catalog.by_id(skill_id)
    definition
  end

  defp place(manager, group) do
    :ok = Manager.register(manager, group)
    [cell] = Storage.get_cells_by_group(group.group_id)
    cell
  end

  defp use_trap(cell) do
    group = Storage.get(cell.group_id)
    :ok = Storage.update(put_in(group.state.trap.phase, :used))
  end

  defp trap_group(owner) do
    group(owner,
      group_id: 1,
      skill_id: 116,
      skill_name: :ht_landmine,
      center: @trap_cell,
      state: %{trap: %TrapState{reclaim_item_id: 1065}}
    )
  end

  defp ice_wall_group(owner) do
    group(owner,
      group_id: 2,
      skill_id: 87,
      skill_name: :wz_icewall,
      center: @ice_wall_cell,
      state: %{cell_attrs: %{@ice_wall_cell => %{hp: 200, max_hp: 200, flags: [:targetable]}}}
    )
  end

  defp pillar_group(owner) do
    group(owner,
      group_id: 3,
      skill_id: 80,
      skill_name: :wz_firepillar,
      center: @pillar_cell,
      unit_range: 1,
      state: %{phase: :waiting, hit_budget: 3}
    )
  end

  defp group(owner, attrs) do
    struct!(
      Group,
      %{
        level: 1,
        caster_id: owner.instance_id,
        caster_type: :mob,
        map_name: "prontera",
        cells: [attrs[:center]],
        next_tick_at: 1_000,
        expires_at: 10_000,
        interval: 1_000,
        visibility: :public
      }
      |> Map.merge(Map.new(attrs))
    )
  end
end
