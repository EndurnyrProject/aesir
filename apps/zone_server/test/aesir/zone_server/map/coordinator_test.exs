defmodule Aesir.ZoneServer.Map.CoordinatorTest.ArrivalSpy do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_touch(%Group{state: %{test_pid: test_pid}} = group, mover) do
    send(test_pid, {:touched, mover})
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Map.CoordinatorTest do
  use ExUnit.Case, async: true
  use Mimic

  @moduletag :capture_log

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.WorldId

  @poring_id 1002

  setup :set_mimic_from_context

  describe "mob_died/2 routing" do
    test "routes a .gat-suffixed map name to the clean-named coordinator" do
      # Coordinators register under the clean map name (no .gat). mob_died still
      # tolerates a .gat-suffixed name from any caller, stripping it so the cast
      # is not routed to an unregistered .gat name.
      {:ok, _} = Registry.register(Aesir.ZoneServer.MapRegistry, "coordinator_test_map", nil)

      Coordinator.mob_died("coordinator_test_map.gat", 4242)

      assert_receive {:"$gen_cast", {:mob_died, 4242, nil}}
    end
  end

  describe "summon_mob handling" do
    setup :setup_ets_tables

    test "registers the summoned mob in UnitRegistry so it is attackable" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)

      assert {:ok, {MobState, %MobState{} = mob, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)

      assert mob.mob_id == @poring_id
      assert {mob.x, mob.y} == {150, 100}
      assert mob.map_name == "prontera"
    end

    test "a slave holds the slave mode selection and copies its master's base speed" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      master =
        MobState.new(
          42,
          Aesir.TestMob.definition(walk_speed: 95),
          build(:mob_spawn),
          "prontera",
          150,
          100
        )

      master = %{master | calculated: %{master.calculated | speed: 700}}
      UnitRegistry.register_unit(:mob, 42, MobState, master, self())
      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, id}, _state} =
        Coordinator.handle_call(
          {:summon_mob, @poring_id, 150, 100, [master_id: 42]},
          {self(), nil},
          state
        )

      assert {:ok, {MobState, slave, _}} = UnitRegistry.get_unit(:mob, id)

      slave_mask = MobMode.mask([:can_move, :can_attack, :no_random_walk])

      assert %StatusEntry{val2: ^slave_mask} =
               StatusStorage.get_status(:mob, id, :sc_modechange)

      assert slave.calculated.speed == 95
      assert slave.base.speed == 95
    end

    test "an aggressive summon holds the Dead Branch mode change; a plain summon none" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)
      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, id}, _state} =
        Coordinator.handle_call(
          {:summon_mob, @poring_id, 150, 100, [aggressive: true]},
          {self(), nil},
          state
        )

      mask = MobMode.mask([:aggressive, :can_attack, :can_move, :angry])

      assert %StatusEntry{val1: 1, val2: 0, val3: ^mask, val4: 0} =
               StatusStorage.get_status(:mob, id, :sc_modechange)

      {:reply, {:ok, plain}, _state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)

      assert StatusStorage.get_status(:mob, plain, :sc_modechange) == nil
    end

    test "a mob spawning on a ground unit's cell is placed by it" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)
      stub(Catalog, :ground_module_for, fn :test_field -> {:ok, __MODULE__.ArrivalSpy} end)

      manager =
        start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

      Process.put({Manager, :server}, manager)
      allow(Catalog, self(), manager)

      :ok =
        Storage.insert(%Group{
          group_id: 1,
          skill_id: 999,
          skill_name: :test_field,
          map_name: "prontera",
          center: {150, 100},
          cells: [{150, 100}],
          next_tick_at: 0,
          expires_at: 0,
          interval: 1_000,
          state: %{test_pid: self()}
        })

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)

      assert_received {:touched, {:mob, ^instance_id}}
    end

    test "non-positive coordinates pick a random walkable cell (rAthena 0,0 semantics)" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      map_data = MapData.new("prontera", 40, 40)
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map_data})

      state = build(:coordinator_state, map_data: map_data)

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 0, 0, []}, {self(), nil}, state)

      assert {:ok, {MobState, %MobState{} = mob, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)

      assert mob.x in 0..39
      assert mob.y in 0..39
    end

    test "threads summon ownership, reward, HP, and lifetime options" do
      test_pid = self()

      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{} = mob, opts ->
        send(test_pid, {:spawned, mob, opts})
        {:ok, self()}
      end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      opts = [
        owner_player_id: 42,
        hp_override: 2_345,
        lifetime_ms: 50,
        no_exp: true,
        no_drops: true
      ]

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, opts}, {self(), nil}, state)

      assert_received {:spawned,
                       %MobState{
                         owner_player_id: 42,
                         hp: 2_345,
                         no_exp: true,
                         no_drops: true
                       }, session_opts}

      assert session_opts[:lifetime_ms] == 50

      assert {:ok, {MobState, %MobState{owner_player_id: 42, no_exp: true, no_drops: true}, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)
    end

    test "threads a :master_id opt onto the spawned mob (slave link)" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call(
          {:summon_mob, @poring_id, 150, 100, [master_id: 777]},
          {self(), nil},
          state
        )

      assert {:ok, {MobState, %MobState{master_id: 777}, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)
    end

    test "a summon without :master_id spawns masterless" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)

      assert {:ok,
              {MobState,
               %MobState{
                 master_id: nil,
                 owner_player_id: nil,
                 no_exp: false,
                 no_drops: false
               }, _pid}} = UnitRegistry.get_unit(:mob, instance_id)
    end

    test "a killed summon is not scheduled for respawn" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      {:reply, {:ok, instance_id}, new_state} =
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)

      assert {:noreply, after_death} =
               Coordinator.handle_cast({:mob_died, instance_id, nil}, new_state)

      assert after_death.respawn_timers == new_state.respawn_timers
      refute_receive {:respawn_mob, _}, 50
    end

    test "keeps a fixed summon cell occupied by an active movement blocker" do
      map_data = MapData.new("prontera", 300, 300)
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map_data})
      :ok = Cell.put("prontera", 150, 100, :test_blocker, 1, blocks_movement: true)
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      state = build(:coordinator_state, map_data: map_data)

      assert {:reply, {:ok, instance_id}, _state} =
               Coordinator.handle_call(
                 {:summon_mob, @poring_id, 150, 100, []},
                 {self(), nil},
                 state
               )

      assert {:ok, {MobState, %MobState{x: 150, y: 100}, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)
    end

    test "releases the claimed world ID when the mob session fails to start" do
      test_pid = self()

      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{instance_id: instance_id}, _opts ->
        send(test_pid, {:claimed_instance_id, instance_id})
        {:error, :start_failed}
      end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      assert {:reply, {:error, :start_failed}, ^state} =
               Coordinator.handle_call(
                 {:summon_mob, @poring_id, 150, 100, []},
                 {self(), nil},
                 state
               )

      assert_received {:claimed_instance_id, instance_id}
      refute UnitRegistry.unit_id_exists?(instance_id)
    end

    test "replies with the error when the mob id is unknown" do
      state = build(:coordinator_state)

      assert {:reply, {:error, :mob_not_found}, ^state} =
               Coordinator.handle_call({:summon_mob, 9_999_999, 10, 10, []}, {self(), nil}, state)
    end

    test "summon_mob/5 returns :map_not_found when no coordinator runs for the map" do
      assert {:error, :map_not_found} =
               Coordinator.summon_mob("no_such_map_registered", @poring_id, 10, 10)
    end

    test "handle_call({:summon_mob_area, ...}) spawns at a random walkable cell inside the rectangle" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)

      map_data = MapData.new("prontera", 40, 40)
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", map_data})

      state = build(:coordinator_state, map_data: map_data)

      {:reply, {:ok, instance_id}, _new_state} =
        Coordinator.handle_call(
          {:summon_mob_area, @poring_id, {10, 10, 15, 20}, []},
          {self(), nil},
          state
        )

      assert {:ok, {MobState, %MobState{} = mob, _pid}} =
               UnitRegistry.get_unit(:mob, instance_id)

      assert mob.x in 10..15
      assert mob.y in 10..20
    end

    test "summon_mob_area/4 returns :map_not_found when no coordinator runs for the map" do
      assert {:error, :map_not_found} =
               Coordinator.summon_mob_area("no_such_map_registered", @poring_id, {10, 10, 20, 20})
    end
  end

  describe "mob instance id allocation" do
    setup :setup_ets_tables

    test "delegates allocation with the existing mob ID range" do
      stub(MobSupervisor, :spawn_mob, fn _map, %MobState{}, _opts -> {:ok, self()} end)
      test_pid = self()

      stub(WorldId, :allocate, fn range, unit_type ->
        send(test_pid, {:allocated, range, unit_type})
        {:ok, 123_456}
      end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      assert {:reply, {:ok, 123_456}, _new_state} =
               Coordinator.handle_call(
                 {:summon_mob, @poring_id, 150, 100, []},
                 {self(), nil},
                 state
               )

      assert_received {:allocated, 2..1_999_999, :mob}
    end

    test "fails fast when the world ID range is exhausted" do
      stub(WorldId, :allocate, fn 2..1_999_999, :mob -> {:error, :exhausted} end)

      state = build(:coordinator_state, map_data: MapData.new("prontera", 300, 300))

      assert_raise RuntimeError, "world ID range exhausted", fn ->
        Coordinator.handle_call({:summon_mob, @poring_id, 150, 100, []}, {self(), nil}, state)
      end
    end
  end
end
