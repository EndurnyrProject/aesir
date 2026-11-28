defmodule Aesir.ZoneServer.Unit.MovementTest.TouchSpy do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_touch(%Group{group_id: gid, state: %{test_pid: test_pid}}, mover) do
    send(test_pid, {:touched, gid, mover})
    :expire
  end

  def on_expire(%Group{group_id: gid, state: %{test_pid: test_pid}}) do
    send(test_pid, {:expired, gid})
    :ok
  end
end

defmodule Aesir.ZoneServer.Unit.MovementTest.FieldSpy do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_touch(%Group{group_id: gid, state: %{test_pid: test_pid}} = group, mover) do
    send(test_pid, {:touched, gid, mover})
    {:ok, group}
  end

  def on_out(%Group{group_id: gid, state: %{test_pid: test_pid}} = group, mover) do
    send(test_pid, {:left, gid, mover})
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Unit.MovementTest.StatusProbe do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.StatusStorage

  def on_touch(%Group{state: %{test_pid: test_pid}} = group, {type, id} = mover) do
    send(test_pid, {:touched_holding, mover, StatusStorage.has_status?(type, id, :sc_magicrod)})
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Unit.MovementTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler, as: MobMovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  alias __MODULE__.FieldSpy
  alias __MODULE__.StatusProbe
  alias __MODULE__.TouchSpy

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    manager =
      start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

    Process.put({Manager, :server}, manager)
    allow(Catalog, self(), manager)
    :ok
  end

  defp touch_group(group_id, map_name) do
    %Group{
      group_id: group_id,
      skill_id: 999,
      skill_name: :test_trap,
      level: 1,
      caster_id: 2000,
      caster_type: :player,
      map_name: map_name,
      center: {55, 60},
      cells: [{55, 60}],
      next_tick_at: 0,
      expires_at: 0,
      interval: 1_000,
      state: %{test_pid: self()}
    }
  end

  describe "set_position/4" do
    test "commits a prevalidated forced-movement destination through the choke point" do
      char_id = 1003
      map_name = "prontera"
      directive = %ForcedMovement{map_name: map_name, x: 55, y: 60}

      UnitRegistry.register_unit(
        :player,
        char_id,
        __MODULE__,
        struct(PlayerState, %{movement_state: :standing}),
        nil
      )

      SpatialIndex.add_unit(:player, char_id, 50, 50, map_name)

      updated_state =
        struct(PlayerState, Map.merge(%{movement_state: :standing}, Map.from_struct(directive)))

      assert :ok = Movement.set_position(:player, char_id, updated_state, directive.map_name)

      assert {:ok, {55, 60, ^map_name}} = SpatialIndex.get_unit_position(:player, char_id)
      assert [{:player, ^char_id, 0}] = Movement.drain_dirty(map_name)
    end

    test "updates the spatial index and registry and marks the unit dirty" do
      char_id = 1001
      map_name = "prontera"

      UnitRegistry.register_unit(
        :player,
        char_id,
        __MODULE__,
        struct(PlayerState, %{movement_state: :standing}),
        nil
      )

      SpatialIndex.add_unit(:player, char_id, 50, 50, map_name)

      updated_state = struct(PlayerState, %{movement_state: :moving, x: 55, y: 60})
      assert :ok = Movement.set_position(:player, char_id, updated_state, map_name)

      assert {:ok, {55, 60, ^map_name}} = SpatialIndex.get_unit_position(:player, char_id)
      assert {:ok, {__MODULE__, ^updated_state, nil}} = UnitRegistry.get_unit(:player, char_id)
      assert [{:player, ^char_id, 1}] = Movement.drain_dirty(map_name)
    end

    test "fires ground-unit on_touch for a player mover via the single chokepoint" do
      map_name = "prontera"
      stub(Catalog, :ground_module_for, fn :test_trap -> {:ok, TouchSpy} end)

      UnitRegistry.register_unit(
        :player,
        1001,
        __MODULE__,
        struct(PlayerState, %{movement_state: :standing}),
        nil
      )

      SpatialIndex.add_unit(:player, 1001, 50, 50, map_name)
      :ok = Storage.insert(touch_group(1, map_name))

      assert :ok =
               Movement.set_position(
                 :player,
                 1001,
                 struct(PlayerState, %{movement_state: :moving, x: 55, y: 60}),
                 map_name
               )

      assert_received {:touched, 1, {:player, 1001}}
      assert nil == Storage.get(1)
    end

    test "fires ground-unit on_touch for a mob mover via the single chokepoint" do
      map_name = "prontera"
      stub(Catalog, :ground_module_for, fn :test_trap -> {:ok, TouchSpy} end)
      UnitRegistry.register_unit(:mob, 2001, __MODULE__, %{movement_state: :standing}, nil)
      SpatialIndex.add_unit(:mob, 2001, 50, 50, map_name)
      :ok = Storage.insert(touch_group(1, map_name))

      assert :ok =
               Movement.set_position(
                 :mob,
                 2001,
                 %{movement_state: :moving, x: 55, y: 60},
                 map_name
               )

      assert_received {:touched, 1, {:mob, 2001}}
      assert nil == Storage.get(1)
    end

    test "does not fire on_touch when the unit stays on its cell" do
      map_name = "prontera"
      stub(Catalog, :ground_module_for, fn :test_trap -> {:ok, TouchSpy} end)
      UnitRegistry.register_unit(:mob, 2002, __MODULE__, %{movement_state: :moving}, nil)
      SpatialIndex.add_unit(:mob, 2002, 55, 60, map_name)
      :ok = Storage.insert(touch_group(1, map_name))

      assert :ok =
               Movement.set_position(
                 :mob,
                 2002,
                 %{movement_state: :standing, x: 55, y: 60},
                 map_name
               )

      refute_received {:touched, _, _}
    end

    test "places a unit with no previous position by the arrival rule" do
      map_name = "prontera"
      stub(Catalog, :ground_module_for, fn _ -> {:ok, TouchSpy} end)
      UnitRegistry.register_unit(:homunculus, 3001, __MODULE__, %{movement_state: :standing}, nil)
      trap = %{touch_group(1, map_name) | state: %{test_pid: self(), trap: %TrapState{}}}
      :ok = Storage.insert(trap)
      :ok = Storage.insert(%{touch_group(2, map_name) | skill_name: :test_field})

      assert :ok =
               Movement.set_position(
                 :homunculus,
                 3001,
                 %{movement_state: :standing, x: 55, y: 60},
                 map_name
               )

      assert_received {:touched, 2, {:homunculus, 3001}}
      refute_received {:touched, 1, _}
    end

    test "does not fire on_touch when the destination cell has no ground unit" do
      map_name = "prontera"

      UnitRegistry.register_unit(
        :player,
        1002,
        __MODULE__,
        struct(PlayerState, %{movement_state: :standing}),
        nil
      )

      SpatialIndex.add_unit(:player, 1002, 50, 50, map_name)
      :ok = Storage.insert(touch_group(1, map_name))

      assert :ok =
               Movement.set_position(
                 :player,
                 1002,
                 struct(PlayerState, %{movement_state: :moving, x: 10, y: 10}),
                 map_name
               )

      refute_received {:touched, _, _}
      assert %Group{group_id: 1} = Storage.get(1)
    end

    test "does not notify a corpse when a living mover enters contact range" do
      map_name = "prontera"
      corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

      UnitRegistry.register_unit(:player, 1001, __MODULE__, corpse, nil)
      SpatialIndex.add_unit(:player, 1001, 51, 50, map_name)
      UnitRegistry.register_unit(:mob, 2001, __MODULE__, %{movement_state: :standing}, nil)
      SpatialIndex.add_unit(:mob, 2001, 55, 50, map_name)

      reject(&StatusInterpreter.on_movement_contact/3)

      assert :ok =
               Movement.set_position(
                 :mob,
                 2001,
                 %{movement_state: :moving, x: 50, y: 50},
                 map_name
               )
    end

    test "does not notify an unresolved player contact" do
      map_name = "prontera"

      SpatialIndex.add_unit(:player, 1001, 51, 50, map_name)
      UnitRegistry.register_unit(:mob, 2001, __MODULE__, %{movement_state: :standing}, nil)
      SpatialIndex.add_unit(:mob, 2001, 55, 50, map_name)

      reject(&StatusInterpreter.on_movement_contact/3)

      assert :ok =
               Movement.set_position(
                 :mob,
                 2001,
                 %{movement_state: :moving, x: 50, y: 50},
                 map_name
               )
    end

    test "does not notify contacts when a corpse moves" do
      map_name = "prontera"
      corpse = %PlayerState{action_state: :dead, stats: %{current_state: %{hp: 0}}}

      UnitRegistry.register_unit(:player, 1001, __MODULE__, corpse, nil)
      SpatialIndex.add_unit(:player, 1001, 55, 50, map_name)
      UnitRegistry.register_unit(:mob, 2001, __MODULE__, %{movement_state: :standing}, nil)
      SpatialIndex.add_unit(:mob, 2001, 51, 50, map_name)

      reject(&StatusInterpreter.on_movement_contact/3)

      assert :ok =
               Movement.set_position(
                 :player,
                 1001,
                 %{corpse | x: 50, y: 50, movement_state: :moving},
                 map_name
               )
    end
  end

  describe "warp_position/4" do
    setup do
      stub(Catalog, :ground_module_for, fn _skill_name -> {:ok, FieldSpy} end)
      UnitRegistry.register_unit(:mob, 2001, __MODULE__, %{movement_state: :standing}, nil)
      SpatialIndex.add_unit(:mob, 2001, 50, 50, "prontera")
      :ok
    end

    defp field(group_id, cells, overrides \\ []) do
      struct(
        %{
          touch_group(group_id, "prontera")
          | skill_name: :test_field,
            cells: cells,
            center: hd(cells)
        },
        overrides
      )
    end

    test "leaves every unit on the old cell, then appears on the new one" do
      :ok = Storage.insert(field(1, [{50, 50}]))
      :ok = Storage.insert(field(2, [{55, 60}]))

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2001,
                 %{movement_state: :standing, x: 55, y: 60},
                 "prontera"
               )

      assert_received {:left, 1, {:mob, 2001}}
      assert_received {:touched, 2, {:mob, 2001}}
      refute_received {:touched, 1, _}
      refute_received {:left, 2, _}
      assert {:ok, {55, 60, "prontera"}} = SpatialIndex.get_unit_position(:mob, 2001)
      assert [{:mob, 2001, 0}] = Movement.drain_dirty("prontera")
    end

    test "a warp inside one footprint leaves it and is placed again, where a step does neither" do
      :ok = Storage.insert(field(1, [{50, 50}, {51, 50}, {52, 50}]))

      assert :ok =
               Movement.set_position(
                 :mob,
                 2001,
                 %{movement_state: :moving, x: 51, y: 50},
                 "prontera"
               )

      refute_received {:left, 1, _}

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2001,
                 %{movement_state: :standing, x: 52, y: 50},
                 "prontera"
               )

      assert_received {:left, 1, {:mob, 2001}}
      assert_received {:touched, 1, {:mob, 2001}}
    end

    test "a warp onto its own cell still leaves and appears" do
      :ok = Storage.insert(field(1, [{50, 50}]))

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2001,
                 %{movement_state: :standing, x: 50, y: 50},
                 "prontera"
               )

      assert_received {:left, 1, {:mob, 2001}}
      assert_received {:touched, 1, {:mob, 2001}}
    end

    test "Spider Web sees the departure but never catches the arrival; traps and timer units see neither" do
      :ok = Storage.insert(field(1, [{50, 50}], skill_name: :pf_spiderweb))
      :ok = Storage.insert(field(5, [{50, 50}], skill_name: :wz_firepillar))
      :ok = Storage.insert(field(2, [{55, 60}], skill_name: :pf_spiderweb))
      :ok = Storage.insert(field(3, [{55, 60}], state: %{test_pid: self(), trap: %TrapState{}}))
      :ok = Storage.insert(field(4, [{55, 60}], skill_name: :wz_firepillar))

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2001,
                 %{movement_state: :standing, x: 55, y: 60},
                 "prontera"
               )

      assert_received {:left, 1, {:mob, 2001}}
      refute_received {:left, _, _}
      refute_received {:touched, _, _}
    end

    test "a mob leaves the ground units on its old cell before it vanishes there" do
      :ok = Storage.insert(field(1, [{50, 50}]))
      test_pid = self()

      stub(Broadcast, :to_in_range, fn map, x, y, _range, packet ->
        send(test_pid, {:broadcast, map, x, y, packet})
        :ok
      end)

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2001,
                 %{movement_state: :standing, x: 55, y: 60},
                 "prontera"
               )

      despawn = %UnitDespawn{gid: 2001, reason: DespawnReason.teleport()}
      {:messages, messages} = Process.info(self(), :messages)

      removal =
        Enum.filter(messages, fn
          {:left, _group, _mover} -> true
          {:broadcast, _map, _x, _y, %UnitDespawn{}} -> true
          _other -> false
        end)

      assert removal == [{:left, 1, {:mob, 2001}}, {:broadcast, "prontera", 50, 50, despawn}]
    end

    test "a unit without a previous position only appears" do
      :ok = Storage.insert(field(1, [{55, 60}]))
      UnitRegistry.register_unit(:mob, 2002, __MODULE__, %{movement_state: :standing}, nil)

      assert :ok =
               Movement.warp_position(
                 :mob,
                 2002,
                 %{movement_state: :standing, x: 55, y: 60},
                 "prontera"
               )

      assert_received {:touched, 1, {:mob, 2002}}
      refute_received {:left, _, _}
    end
  end

  describe "remove_on_move" do
    @moved_statuses [:sc_magicrod, :sc_closeconfine]

    setup do
      player = place_player(4001, %{})
      for status <- @moved_statuses, do: hold(:player, 4001, status)
      %{player: player}
    end

    defp place_player(id, stats) do
      stats = Map.put(stats, :combat_stats, %CombatStats{})
      player = build(:player_state, character_id: id, x: 50, y: 50, stats: stats)
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
      :ok = SpatialIndex.add_unit(:player, id, 50, 50, "prontera")
      player
    end

    defp place_mob(id, x) do
      mob = build(:mob_state, instance_id: id, x: x, y: 50)
      :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, id, x, 50, "prontera")
      mob
    end

    defp confine(caster, target) do
      :ok = StatusStorage.apply_status(:mob, caster, :sc_closeconfine, val1: 1, val2: 1)

      :ok =
        StatusStorage.apply_status(:mob, target, :sc_closeconfine2,
          val1: 1,
          val2: caster,
          caster_id: caster,
          source_type: :mob
        )
    end

    defp hold(type, id, status),
      do: :ok = StatusStorage.apply_status(type, id, status, val1: 1, duration: 10_000)

    defp holding(type, id, statuses),
      do: Enum.filter(statuses, &StatusStorage.has_status?(type, id, &1))

    test "a one-cell step ends Magic Rod and Close Confine", %{player: player} do
      moved = %{player | x: 51, movement_state: :moving}

      assert :ok = Movement.set_position(:player, 4001, moved, "prontera")

      assert holding(:player, 4001, @moved_statuses) == []
    end

    test "stopping on the same cell keeps them", %{player: player} do
      assert :ok = Movement.set_position(:player, 4001, player, "prontera")

      assert holding(:player, 4001, @moved_statuses) == @moved_statuses
    end

    test "a warp on the same map keeps them", %{player: player} do
      warped = %{player | x: 60, y: 60}

      assert :ok = Movement.warp_position(:player, 4001, warped, "prontera")

      assert holding(:player, 4001, @moved_statuses) == @moved_statuses
    end

    test "knocking the caster away releases the target it held" do
      caster = place_mob(5001, 50)
      place_mob(5002, 51)
      confine(5001, 5002)

      assert {:noreply, %{x: 37}} =
               MobMovementHandler.handle_knockback(50, 50, "prontera", 37, 50, caster)

      refute StatusStorage.has_status?(:mob, 5001, :sc_closeconfine)
      refute StatusStorage.has_status?(:mob, 5002, :sc_closeconfine2)
    end

    test "knocking the held target away ends the caster's hold" do
      place_mob(5001, 50)
      target = place_mob(5002, 51)
      confine(5001, 5002)

      MobMovementHandler.handle_knockback(51, 50, "prontera", 55, 50, target)

      refute StatusStorage.has_status?(:mob, 5002, :sc_closeconfine2)
      refute StatusStorage.has_status?(:mob, 5001, :sc_closeconfine)
    end

    test "a mob relocating onto its own cell ends them" do
      mob = place_mob(5001, 50)
      hold(:mob, 5001, :sc_closeconfine)

      MobMovementHandler.handle_relocation(mob, 50, 50, "prontera", 50, 50)

      refute StatusStorage.has_status?(:mob, 5001, :sc_closeconfine)
    end

    test "a hold the expiry ends while the move reads it decrements its caster once" do
      place_mob(5001, 50)
      place_mob(5002, 51)
      :ok = StatusStorage.apply_status(:mob, 5001, :sc_closeconfine, val1: 2, val2: 2)

      :ok =
        StatusStorage.apply_status(:mob, 5002, :sc_closeconfine2,
          val1: 1,
          val2: 5001,
          caster_id: 5001,
          source_type: :mob
        )

      stub(StatusStorage, :get_status, fn type, id, status ->
        entry = call_original(StatusStorage, :get_status, [type, id, status])

        if {type, id, status} == {:mob, 5002, :sc_closeconfine2} and
             Process.put(:expired, true) == nil,
           do: StatusInterpreter.expire_status_if_current(type, id, status, entry)

        entry
      end)

      assert :ok = StatusInterpreter.remove_on_move(:mob, 5002)

      assert %{val1: 1} =
               call_original(StatusStorage, :get_status, [:mob, 5001, :sc_closeconfine])
    end

    test "a hold reapplied by another caster after the expiry the move lost to survives the move" do
      place_mob(5001, 50)
      place_mob(5002, 51)
      place_mob(5003, 52)
      confine(5001, 5002)

      stub(StatusStorage, :get_status, fn type, id, status ->
        entry = call_original(StatusStorage, :get_status, [type, id, status])

        if {type, id, status} == {:mob, 5002, :sc_closeconfine2} and
             Process.put(:reapplied, true) == nil do
          StatusInterpreter.expire_status_if_current(type, id, status, entry)
          confine(5003, 5002)
        end

        entry
      end)

      assert :ok = StatusInterpreter.remove_on_move(:mob, 5002)

      assert %{val2: 5003} =
               call_original(StatusStorage, :get_status, [:mob, 5002, :sc_closeconfine2])

      assert call_original(StatusStorage, :get_status, [:mob, 5003, :sc_closeconfine])
    end

    test "a hold applied while the move ends the old one keeps its icon" do
      place_mob(5001, 50)
      place_mob(5002, 51)
      place_mob(5003, 52)
      confine(5001, 5002)
      test_pid = self()

      stub(StatusStorage, :get_status, fn type, id, status ->
        if {type, id, status} == {:mob, 5001, :sc_closeconfine} and
             Process.put(:reapplied, true) == nil,
           do: confine(5003, 5002)

        call_original(StatusStorage, :get_status, [type, id, status])
      end)

      stub(StatusDisplay, :on_removed, fn type, id, status, _instance ->
        send(test_pid, {:icon_off, type, id, status})
        :ok
      end)

      assert :ok = StatusInterpreter.remove_on_move(:mob, 5002)

      assert %{val2: 5003} =
               call_original(StatusStorage, :get_status, [:mob, 5002, :sc_closeconfine2])

      refute_received {:icon_off, :mob, 5002, :sc_closeconfine2}
    end

    test "a same-cell pull ends them unless the puller respects an immunity the unit has" do
      place_player(4002, %{modifiers: %{equipment: %{no_knockback: 1}}})
      for status <- @moved_statuses, do: hold(:player, 4002, status)

      assert {:ok, {50, 50}} = Knockback.pull_to(:player, 4002, 50, 50, blown_immunity: true)
      assert holding(:player, 4002, @moved_statuses) == @moved_statuses

      assert {:ok, {50, 50}} = Knockback.pull_to(:player, 4002, 50, 50)
      assert holding(:player, 4002, @moved_statuses) == []
    end

    test "a castling swap ends them even when owner and homunculus share a cell", %{
      player: player
    } do
      homunculus = %{x: 50, y: 50, map_name: "prontera", movement_state: :standing}
      :ok = UnitRegistry.register_unit(:homunculus, 6001, __MODULE__, homunculus, self())
      :ok = SpatialIndex.add_unit(:homunculus, 6001, 50, 50, "prontera")

      assert :ok =
               Movement.swap_positions(
                 {:player, 4001, player},
                 {:homunculus, 6001, homunculus},
                 "prontera"
               )

      assert holding(:player, 4001, @moved_statuses) == []
    end

    test "the status is gone before the landing cell's ground units act", %{player: player} do
      stub(Catalog, :ground_module_for, fn :test_trap -> {:ok, StatusProbe} end)
      :ok = Storage.insert(%{touch_group(1, "prontera") | center: {51, 50}, cells: [{51, 50}]})

      assert :ok =
               Movement.set_position(:player, 4001, %{player | x: 51}, "prontera")

      assert_received {:touched_holding, {:player, 4001}, false}
    end
  end

  describe "swap_positions/3" do
    test "atomically swaps both snapshots and marks both standing" do
      map_name = "amistr_swap_test"

      owner =
        struct(PlayerState, %{x: 10, y: 20, map_name: map_name, movement_state: :moving})

      homunculus = %{x: 30, y: 40, map_name: map_name, movement_state: :moving}
      swapped_owner = %{owner | x: 30, y: 40, movement_state: :standing}
      swapped_homunculus = %{homunculus | x: 10, y: 20, movement_state: :standing}

      UnitRegistry.register_unit(:player, 1001, __MODULE__, owner, self())
      UnitRegistry.register_unit(:homunculus, 2001, __MODULE__, homunculus, self())
      SpatialIndex.add_unit(:player, 1001, 10, 20, map_name)
      SpatialIndex.add_unit(:homunculus, 2001, 30, 40, map_name)

      assert :ok =
               Movement.swap_positions(
                 {:player, 1001, swapped_owner},
                 {:homunculus, 2001, swapped_homunculus},
                 map_name
               )

      assert {:ok, {30, 40, ^map_name}} = SpatialIndex.get_unit_position(:player, 1001)
      assert {:ok, {10, 20, ^map_name}} = SpatialIndex.get_unit_position(:homunculus, 2001)
      assert {:ok, {__MODULE__, ^swapped_owner, _pid}} = UnitRegistry.get_unit(:player, 1001)

      assert {:ok, {__MODULE__, ^swapped_homunculus, _pid}} =
               UnitRegistry.get_unit(:homunculus, 2001)

      assert Enum.sort(Movement.drain_dirty(map_name)) == [
               {:homunculus, 2001, 0},
               {:player, 1001, 0}
             ]
    end

    test "rejects a stale endpoint without mutating either unit" do
      map_name = "amistr_swap_stale_test"

      owner =
        struct(PlayerState, %{x: 10, y: 20, map_name: map_name, movement_state: :standing})

      homunculus = %{x: 30, y: 40, map_name: map_name, movement_state: :standing}

      UnitRegistry.register_unit(:player, 1001, __MODULE__, owner, self())
      UnitRegistry.register_unit(:homunculus, 2001, __MODULE__, homunculus, self())
      SpatialIndex.add_unit(:player, 1001, 11, 20, map_name)
      SpatialIndex.add_unit(:homunculus, 2001, 30, 40, map_name)

      assert {:error, :stale_endpoint} =
               Movement.swap_positions(
                 {:player, 1001, %{owner | x: 30, y: 40}},
                 {:homunculus, 2001, %{homunculus | x: 10, y: 20}},
                 map_name
               )

      assert {:ok, {11, 20, ^map_name}} = SpatialIndex.get_unit_position(:player, 1001)
      assert {:ok, {30, 40, ^map_name}} = SpatialIndex.get_unit_position(:homunculus, 2001)
      assert Movement.drain_dirty(map_name) == []
    end
  end

  describe "mark_dirty/4 and drain_dirty/1" do
    test "drain returns each dirty unit once and then clears them" do
      map_name = "prontera"
      Movement.mark_dirty(map_name, :player, 1, 1)
      Movement.mark_dirty(map_name, :mob, 2, 0)

      drained = Movement.drain_dirty(map_name)
      assert Enum.sort(drained) == [{:mob, 2, 0}, {:player, 1, 1}]

      assert Movement.drain_dirty(map_name) == []
    end

    test "the latest mark_dirty for a unit wins" do
      map_name = "prontera"
      Movement.mark_dirty(map_name, :player, 1, 1)
      Movement.mark_dirty(map_name, :player, 1, 0)

      assert Movement.drain_dirty(map_name) == [{:player, 1, 0}]
    end

    test "drain for one map does not return units marked on another map" do
      Movement.mark_dirty("prontera", :player, 1, 1)
      Movement.mark_dirty("geffen", :player, 2, 1)

      assert Movement.drain_dirty("prontera") == [{:player, 1, 1}]
      assert Movement.drain_dirty("geffen") == [{:player, 2, 1}]
    end
  end
end
