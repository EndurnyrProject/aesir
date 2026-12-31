defmodule Aesir.ZoneServer.Mmo.Skills.Mage.MgSafetywallTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.PlacementCheck
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgSafetywall
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  @caster_id 1000
  @map_name "prontera"
  @center {150, 150}

  defp group(level, group_id \\ 7) do
    %Group{
      group_id: group_id,
      skill_id: 12,
      skill_name: :mg_safetywall,
      level: level,
      caster_id: @caster_id,
      caster_type: :player,
      map_name: @map_name,
      center: @center,
      cells: [@center],
      interval: 1_000,
      state: %{}
    }
  end

  defp wall_caster do
    Aesir.ZoneServer.PlayerStateFixture.build(%{
      character_id: @caster_id,
      map_name: @map_name,
      x: 150,
      y: 150,
      inventory: %{0 => %InventoryItem{nameid: 717, amount: 1, equip: 0}},
      pending_inventory_persist: [],
      stats: %{current_state: %{sp: 100}}
    })
  end

  defp stub_living_units do
    stub(UnitRegistry, :get_unit, fn :player, player_id ->
      state = %PlayerState{
        character_id: player_id,
        action_state: :idle,
        stats: %{current_state: %{hp: 1}}
      }

      {:ok, {PlayerState, state, self()}}
    end)
  end

  describe "skill data" do
    test "classic casts start slower and flatten out at the high levels" do
      assert MgSafetywall.definition(:renewal).cast_time ==
               [3200, 2880, 2560, 2240, 1920, 1600, 1280, 960, 640, 320]

      assert MgSafetywall.definition(:pre_renewal).cast_time ==
               [4000, 3500, 3500, 2500, 2000, 1500, 1000, 1000, 1000, 1000]
    end
  end

  describe "on_place/1" do
    @tag game_mode: :renewal
    test "places the single target cell with the level's duration and shared budget" do
      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      assert {:ok, placement} = MgSafetywall.on_place(group(3))
      assert placement.cells == [@center]
      assert placement.duration == 15_000

      # hits_remaining = level + 1
      assert placement.state.hits_remaining == 4
      # shield_hp = 300*3 + 65*(50 + 70) + 200 = 900 + 7800 + 200 = 8900
      assert placement.state.shield_hp == 8_900
    end

    test "classic places the same wall with no damage pool at all" do
      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      assert MgSafetywall.shield_hp(:pre_renewal, 3, %{int: 50, base_level: 70, max_sp: 200}) ==
               nil

      assert MgSafetywall.shield_hp(:renewal, 3, %{int: 50, base_level: 70, max_sp: 200}) ==
               8_900
    end

    @tag game_mode: :pre_renewal
    test "classic places the same cell and duration with a hit quota but no pool" do
      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      assert {:ok, placement} = MgSafetywall.on_place(group(3))
      assert placement.cells == [@center]
      assert placement.duration == 15_000
      assert placement.state == %{hits_remaining: 4, shield_hp: nil}
    end

    @tag game_mode: :renewal
    test "uses the Renewal hit quota and HP pool at both level bounds" do
      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      assert {:ok, %{state: %{hits_remaining: 2, shield_hp: 8_300}}} =
               MgSafetywall.on_place(group(1))

      assert {:ok, %{state: %{hits_remaining: 11, shield_hp: 11_000}}} =
               MgSafetywall.on_place(group(10))
    end
  end

  describe "placement overlap" do
    test "a Safety Wall or Pneuma on the target cell refuses the wall" do
      for skill_name <- [:mg_safetywall, :al_pneuma] do
        stub(Storage, :get_visible_groups_in_range, fn @map_name, 150, 150, 0 ->
          [%{group(5) | skill_name: skill_name}]
        end)

        assert {:error, :unit_placement_refused} =
                 PlacementCheck.check(
                   MgSafetywall.definition(),
                   {:player, @caster_id},
                   @map_name,
                   @center,
                   :player
                 )
      end
    end

    test "refuses an overlap at cast completion before attempting placement" do
      :ets.insert(EtsTable.table_for(:map_cache), {@map_name, MapData.new(@map_name, 200, 200)})
      stub(Storage, :get_visible_groups_in_range, fn @map_name, 150, 150, 0 -> [group(5)] end)
      reject(&Unit.place/4)

      assert {:error, :unit_placement_refused} =
               Interpreter.complete_cast(wall_caster(), 12, 5, {:ground, 150, 150})
    end

    test "leaves the Blue Gemstone untouched when cast completion finds an overlap" do
      :ets.insert(EtsTable.table_for(:map_cache), {@map_name, MapData.new(@map_name, 200, 200)})
      stub(Storage, :get_visible_groups_in_range, fn @map_name, 150, 150, 0 -> [group(5)] end)
      caster = wall_caster()

      assert {:error, :unit_placement_refused} =
               Interpreter.complete_cast(caster, 12, 5, {:ground, 150, 150})

      assert caster.inventory == %{0 => %InventoryItem{nameid: 717, amount: 1, equip: 0}}
    end

    test "does not refuse the wall over another ground skill on the target cell" do
      stub(Storage, :get_visible_groups_in_range, fn @map_name, 150, 150, 0 ->
        [%{group(5) | skill_id: 18, skill_name: :mg_firewall}]
      end)

      assert :ok =
               PlacementCheck.check(
                 MgSafetywall.definition(),
                 {:player, @caster_id},
                 @map_name,
                 @center,
                 :player
               )
    end

    test "two simultaneous casters cannot stack walls or consume both gemstones" do
      test_pid = self()

      manager =
        start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

      :ets.insert(EtsTable.table_for(:map_cache), {@map_name, MapData.new(@map_name, 200, 200)})

      stub(UnitRegistry, :get_unit_info, fn :player, _caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      stub(Unit, :place, fn caster, skill_name, level, target ->
        send(test_pid, {:ready_to_place, self()})

        receive do
          :place -> call_original(Unit, :place, [caster, skill_name, level, target])
        end
      end)

      casters =
        for caster_id <- [@caster_id, @caster_id + 1] do
          Aesir.ZoneServer.PlayerStateFixture.build(%PlayerState{
            character_id: caster_id,
            map_name: @map_name,
            x: 150,
            y: 150,
            inventory: %{0 => %InventoryItem{nameid: 717, amount: 1, equip: 0}},
            stats: %{current_state: %{sp: 100}}
          })
        end

      tasks =
        Enum.map(casters, fn caster ->
          Task.async(fn ->
            receive do
              :cast ->
                Process.put({Manager, :server}, manager)
                Interpreter.complete_cast(caster, 12, 5, {:ground, 150, 150})
            end
          end)
        end)

      Enum.each(tasks, fn task ->
        send(task.pid, :cast)
      end)

      placing = for _ <- tasks, do: receive(do: ({:ready_to_place, pid} -> pid))
      Enum.each(placing, &send(&1, :place))
      results = Task.await_many(tasks)

      assert Enum.count(results, &match?({:ok, %PlayerState{}}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :unit_placement_refused})) == 1

      assert {:ok, %PlayerState{inventory: inventory, pending_inventory_persist: pending}} =
               Enum.find(results, &match?({:ok, %PlayerState{}}, &1))

      assert inventory == %{}
      assert length(pending) == 1
      assert [%Group{skill_id: 12}] = Storage.all()
    end
  end

  describe "an equipment autocast" do
    test "aimed at its wearer lays the wall on the wearer's own cell" do
      manager =
        start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

      Process.put({Manager, :server}, manager)
      :ets.insert(EtsTable.table_for(:map_cache), {@map_name, MapData.new(@map_name, 200, 200)})

      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{int: 50, base_level: 70, max_sp: 200}}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

      assert {:ok, %PlayerState{}} = Interpreter.proc_cast(wall_caster(), 12, 10, :self)
      assert [%Group{skill_id: 12, level: 10, cells: [@center]}] = Storage.all()
    end
  end

  describe "on_touch/2" do
    test "grants sc_safetywall for the wall's lifetime to a unit stepping on without it" do
      test_pid = self()
      stub_living_units()
      stub(StatusStorage, :has_status?, fn _unit_type, _unit_id, :sc_safetywall -> false end)

      stub(StatusInterpreter, :apply_status, fn unit_type, target_id, :sc_safetywall, params ->
        send(test_pid, {:granted, unit_type, target_id, params})
        :ok
      end)

      assert {:ok, %Group{}} = MgSafetywall.on_touch(group(5, 7), {:player, 2001})

      assert_received {:granted, :player, 2001, params}
      assert params[:val1] == 5
      assert params[:val2] == 7
      assert params[:duration] == 25_000
      assert params[:caster_id] == @caster_id
    end

    test "ignores a targetable skill-unit cell" do
      stub_living_units()
      stub(StatusStorage, :has_status?, fn _unit_type, _unit_id, :sc_safetywall -> false end)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, %Group{}} = MgSafetywall.on_touch(group(5, 7), {:skill_unit, 777})
    end

    test "does not re-grant to a unit that already carries the buff" do
      stub_living_units()
      stub(StatusStorage, :has_status?, fn :player, @caster_id, :sc_safetywall -> true end)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, %Group{}} = MgSafetywall.on_touch(group(5, 7), {:player, @caster_id})
    end

    test "does not grant the wall status to a corpse" do
      corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

      stub(UnitRegistry, :get_unit, fn :player, 2001 ->
        {:ok, {PlayerState, corpse, self()}}
      end)

      reject(&StatusStorage.has_status?/3)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, %Group{}} = MgSafetywall.on_touch(group(5, 7), {:player, 2001})
    end
  end

  describe "occupants that did not step on" do
    test "the wall's interval grants nothing, so a unit that unhides on it stays unprotected" do
      reject(&SpatialIndex.get_all_units_in_range/4)
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, %Group{}} = MgSafetywall.on_interval(group(5, 7), 0)
      assert {:ok, %Group{next_tick_at: nil}} = MgSafetywall.schedule(group(5, 7), & &1)
    end

    test "stepping off removes the marker" do
      expect(StatusInterpreter, :remove_status, fn :player, 2001, :sc_safetywall -> :ok end)
      assert {:ok, %Group{}} = MgSafetywall.on_out(group(5, 7), {:player, 2001})
    end
  end
end
