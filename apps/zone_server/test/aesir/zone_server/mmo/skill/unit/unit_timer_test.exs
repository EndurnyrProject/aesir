defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Strike do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_interval(%Group{} = group, _now), do: {:ok, group}

  def unit_targets(%Group{state: %{refuse: refused}}, _cell, refs), do: refs -- refused
  def unit_targets(%Group{}, _cell, refs), do: refs

  def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, cell, ref, now) do
    send(test_pid, {:struck, group.group_id, cell, ref, now})
    strike_result(group)
  end

  defp strike_result(%Group{state: %{commands: commands}} = group),
    do: {:ok, group, commands}

  defp strike_result(%Group{state: %{replace_unit: true} = state} = group) do
    generation = Map.get(state, :unit_generation, 0)

    {:ok,
     %{group | state: %{state | replace_unit: false} |> Map.put(:unit_generation, generation + 1)}}
  end

  defp strike_result(%Group{} = group), do: {:ok, group}
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Phase do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_interval(%Group{} = group, _now), do: {:ok, group}
  def unit_targets(%Group{}, _cell, refs), do: refs

  def on_unit_hit(%Group{state: %{test_pid: test_pid, trap: trap}} = group, _cell, ref, _now) do
    send(test_pid, {:struck_in_phase, group.group_id, ref, trap.phase})
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Tally do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_interval(%Group{} = group, _now), do: {:ok, group}
  def unit_targets(%Group{}, _cell, refs), do: refs

  def on_unit_hit(%Group{state: state} = group, _cell, _ref, _now),
    do: {:ok, %{group | state: Map.update!(state, :strikes, &(&1 + 1))}}
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Burnout do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_interval(%Group{} = group, _now), do: {:ok, group}
  def unit_targets(%Group{}, _cell, refs), do: refs

  def on_unit_hit(%Group{state: %{test_pid: test_pid} = state} = group, cell, ref, _now) do
    send(test_pid, {:burned, cell, ref})
    group = %{group | state: Map.update!(state, :strikes, &(&1 + 1))}

    removal = {:remove_cells, group.group_id, Map.get(state, :remove, [cell])}
    removal = if Map.get(state, :after_cell, false), do: {:after_cell, removal}, else: removal
    {Map.get(state, :tag, :ok), group, [removal]}
  end

  def on_expire(%Group{state: %{test_pid: test_pid}} = group) do
    send(test_pid, {:ended, group.group_id})
    :ok
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Knock do
  @moduledoc false
  @behaviour Aesir.ZoneServer.Mmo.Skill.Ground

  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @impl Ground
  def on_place(%Group{cells: cells}),
    do: {:ok, %{cells: cells, state: %{}, interval: 450, duration: 5_000}}

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{}, _cell, refs), do: refs

  @impl Ground
  def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, cell, {type, id} = ref, _now) do
    send(test_pid, {:knocked, cell, ref})
    [{x, y}] = group.cells -- [cell]
    SpatialIndex.update_unit_position(type, id, x, y, group.map_name)
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Touch do
  @moduledoc false
  @behaviour Aesir.ZoneServer.Mmo.Skill.Ground

  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  @impl Ground
  def on_place(%Group{cells: cells}),
    do: {:ok, %{cells: cells, state: %{}, interval: 450, duration: 5_000}}

  @impl Ground
  def on_interval(%Group{} = group, _now), do: {:ok, group}

  @impl Ground
  def unit_targets(%Group{}, _cell, refs), do: refs

  @impl Ground
  def on_unit_hit(%Group{} = group, _cell, _ref, _now), do: {:ok, group}

  @impl Ground
  def on_touch(%Group{state: %{test_pid: test_pid}} = group, mover) do
    send(test_pid, {:touched, group.group_id, mover})
    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest.Profiled do
  @moduledoc false
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

  def on_interval(%Group{} = group, _now), do: {:ok, group}

  def cell_profile(%Group{state: %{profile: profile}}, _cell), do: profile

  def unit_targets(%Group{}, _cell, refs), do: refs

  def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, _cell, ref, now) do
    send(
      test_pid,
      {:struck_as, group.group_id, ref, now, Map.take(group, [:skill_id, :interval, :no_overlap])}
    )

    {:ok, group}
  end
end

defmodule Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimerTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skill.Unit.UnitTimer
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  alias __MODULE__.Burnout
  alias __MODULE__.Knock
  alias __MODULE__.Phase
  alias __MODULE__.Profiled
  alias __MODULE__.Strike
  alias __MODULE__.Tally
  alias __MODULE__.Touch

  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

    Process.put({Manager, :server}, manager)
    %{manager: manager}
  end

  @map "prontera"

  defp field(group_id, cells, attrs \\ []) do
    struct(
      %Group{
        group_id: group_id,
        skill_id: 89,
        skill_name: :test_field,
        level: 1,
        caster_id: 1,
        caster_type: :player,
        map_name: @map,
        center: hd(cells),
        cells: cells,
        created_at: 0,
        next_tick_at: nil,
        expires_at: 10_000,
        interval: 450,
        unit_range: 1,
        handler: Strike,
        state: %{test_pid: self()}
      },
      attrs
    )
  end

  defp mob_at(id, x, y), do: SpatialIndex.add_unit(:mob, id, x, y, @map)

  defp register_player(id, invincible_timer) do
    state = %PlayerState{character_id: id, map_name: @map, invincible_timer: invincible_timer}
    UnitRegistry.register_unit(:player, id, PlayerState, state, self())
  end

  test "a field reaches its cells dilated by the unit range", %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{50, 50}]))
    mob_at(1, 51, 51)
    mob_at(2, 52, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}
    refute_received {:struck, _, _, {:mob, 2}, _}
  end

  test "a cell strikes its reach in block order: non-monsters first, blocks by row, newest first",
       %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{48, 48}]))
    mob_at(1, 48, 48)
    mob_at(3, 49, 48)
    register_player(9, nil)
    SpatialIndex.add_player(9, 49, 49, @map)
    mob_at(2, 47, 47)

    :ok = Manager.tick(manager, 1_000)

    struck =
      for _ <- 1..4 do
        assert_received {:struck, 1, {48, 48}, ref, 1_000}
        ref
      end

    assert struck == [{:player, 9}, {:mob, 2}, {:mob, 3}, {:mob, 1}]
  end

  test "each target is struck once per interval, a newcomer on the next tick", %{
    manager: manager
  } do
    :ok = Manager.register(manager, field(1, [{50, 50}, {51, 50}]))
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)
    assert_received {:struck, 1, _cell, {:mob, 1}, 1_000}
    refute_received {:struck, _, _, {:mob, 1}, _}

    mob_at(2, 51, 50)
    :ok = Manager.tick(manager, 1_100)
    assert_received {:struck, 1, _cell, {:mob, 2}, 1_100}

    :ok = Manager.tick(manager, 1_400)
    refute_received {:struck, _, _, _, _}

    :ok = Manager.tick(manager, 1_500)
    assert_received {:struck, 1, _cell, {:mob, 1}, 1_500}
    refute_received {:struck, _, _, {:mob, 2}, _}
  end

  test "overlapping NoOverlap groups of one skill strike a target once between them", %{
    manager: manager
  } do
    :ok = Manager.register(manager, field(1, [{50, 50}], no_overlap: true))
    :ok = Manager.register(manager, field(2, [{50, 50}], no_overlap: true))
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, _group, _cell, {:mob, 1}, 1_000}
    refute_received {:struck, _, _, {:mob, 1}, _}
  end

  test "a refused target does not spend the shared NoOverlap interval", %{manager: manager} do
    refusing =
      field(1, [{50, 50}], no_overlap: true, state: %{test_pid: self(), refuse: [{:mob, 1}]})

    :ok = Manager.register(manager, refusing)
    :ok = Manager.register(manager, field(2, [{50, 50}], no_overlap: true))
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 2, _cell, {:mob, 1}, 1_000}
  end

  test "an invincible player is not offered and keeps its interval", %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{50, 50}]))
    SpatialIndex.add_player(8_652, 50, 50, @map)
    register_player(8_652, make_ref())

    :ok = Manager.tick(manager, 1_000)
    refute_received {:struck, _, _, {:player, 8_652}, _}

    register_player(8_652, nil)
    :ok = Manager.tick(manager, 1_100)
    assert_received {:struck, 1, _cell, {:player, 8_652}, 1_100}
  end

  test "groups without NoOverlap each strike the target", %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{50, 50}]))
    :ok = Manager.register(manager, field(2, [{50, 50}]))
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 1, _cell, {:mob, 1}, 1_000}
    assert_received {:struck, 2, _cell, {:mob, 1}, 1_000}
  end

  test "a cell under Land Protector strikes nothing", %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{50, 50}, {53, 50}]))

    :ok =
      Storage.insert(%Group{
        group_id: 9,
        skill_name: :sa_landprotector,
        map_name: @map,
        center: {50, 50},
        cells: [{50, 50}],
        state: %{land_protector: true}
      })

    mob_at(1, 50, 50)
    mob_at(2, 53, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 1, {53, 50}, {:mob, 2}, 1_000}
    refute_received {:struck, _, _, {:mob, 1}, _}
  end

  describe "single_pass" do
    test "each cell acts on its first pass only, struck or empty, and the group stays until expiry",
         %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}, {53, 50}], single_pass: true))
      mob_at(1, 50, 50)

      :ok = Manager.tick(manager, 1_000)
      assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}

      mob_at(2, 53, 50)
      :ok = Manager.tick(manager, 1_100)
      :ok = Manager.tick(manager, 3_100)
      refute_received {:struck, _, _, _, _}

      assert length(Storage.get_cells_by_group(1)) == 2
      :ok = Manager.tick(manager, 9_999)
      assert %Group{} = Storage.get(1)
      :ok = Manager.tick(manager, 10_000)
      assert Storage.get(1) == nil
    end

    test "a cell under Land Protector on its first pass stays inert after the protector goes",
         %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}], single_pass: true))

      :ok =
        Storage.insert(%Group{
          group_id: 9,
          skill_name: :sa_landprotector,
          map_name: @map,
          center: {50, 50},
          cells: [{50, 50}],
          state: %{land_protector: true}
        })

      mob_at(1, 50, 50)

      :ok = Manager.tick(manager, 1_000)
      Storage.delete(9)
      :ok = Manager.tick(manager, 1_100)

      refute_received {:struck, _, _, _, _}
    end

    test "a unit knocked onto a later cell in the same pass is struck once", %{manager: manager} do
      :ok =
        Manager.register(
          manager,
          field(1, [{50, 50}, {53, 50}], single_pass: true, handler: Knock)
        )

      [first, _second] = UnitTimer.order(Storage.get_cells_by_group(1))
      mob_at(1, first.x, first.y)

      :ok = Manager.tick(manager, 1_000)

      assert_received {:knocked, _cell, {:mob, 1}}
      refute_received {:knocked, _, _}
    end

    test "a passed cell acts on nobody stepping onto, appearing on or touching it",
         %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}], single_pass: true, handler: Touch))
      :ok = Manager.tick(manager, 1_000)

      mob_at(2, 50, 50)
      :ok = Manager.step(manager, {:mob, 2}, {@map, 49, 49}, {@map, 50, 50})
      :ok = Manager.appear(manager, {:mob, 2}, {@map, 50, 50})
      :ok = Manager.trigger(manager, 1, {:mob, 2}, :on_touch)

      refute_received {:touched, _, _}
    end

    test "another group's command removing one cell keeps the cells already passed",
         %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}, {60, 50}], single_pass: true))

      remover =
        field(2, [{70, 50}],
          state: %{test_pid: self(), commands: [{:remove_cells, 1, [{60, 50}]}]}
        )

      :ok = Manager.register(manager, remover)
      mob_at(1, 70, 50)

      assert [%Cell{group_id: 1, x: 50}, %Cell{group_id: 1}, %Cell{group_id: 2}] =
               UnitTimer.order(Storage.get_cells_by_group(1) ++ Storage.get_cells_by_group(2))

      :ok = Manager.tick(manager, 1_000)
      assert_received {:struck, 2, {70, 50}, {:mob, 1}, 1_000}
      assert %Group{cells: [{50, 50}]} = Storage.get(1)

      mob_at(2, 50, 50)
      :ok = Manager.tick(manager, 1_100)

      refute_received {:struck, 1, _, _, _}
    end
  end

  test "an expired field strikes nothing", %{manager: manager} do
    :ok = Manager.register(manager, field(1, [{50, 50}], expires_at: 1_000))
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    refute_received {:struck, _, _, _, _}
  end

  test "a strike-on-expiry field strikes only on the pass that finds it expired, then ends", %{
    manager: manager
  } do
    on_expiry = field(1, [{50, 50}], expires_at: 1_000)

    :ok =
      Manager.register(manager, %{
        on_expiry
        | state: Map.put(on_expiry.state, :strike_on_expiry, true)
      })

    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 900)
    refute_received {:struck, _, _, _, _}
    assert %Group{} = Storage.get(1)

    :ok = Manager.tick(manager, 1_000)
    assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}
    assert Storage.get(1) == nil
  end

  test "a strike's command runs at once and the group it changes acts changed for the rest of the pass",
       %{manager: manager} do
    spender =
      field(1, [{50, 50}],
        state: %{test_pid: self(), commands: [{:spend_traps, @map, {50, 50}, 2}]}
      )

    {:ok, armed} = TrapState.new(%{claymore_spendable?: true})
    trap = field(2, [{51, 50}], handler: Phase, state: %{test_pid: self(), trap: armed})

    :ok = Manager.register(manager, spender)
    :ok = Manager.register(manager, trap)
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}
    assert_received {:struck_in_phase, 2, {:mob, 1}, :used}
    assert %Group{state: %{trap: %TrapState{phase: :used}}} = Storage.get(2)
  end

  test "a command spending a trap builds on what the trap did earlier in the pass",
       %{manager: manager} do
    {:ok, armed} = TrapState.new(%{claymore_spendable?: true})
    trap = field(1, [{49, 50}], handler: Tally, state: %{trap: armed, strikes: 0})

    spender =
      field(2, [{50, 50}],
        state: %{test_pid: self(), commands: [{:spend_traps, @map, {50, 50}, 2}]}
      )

    :ok = Manager.register(manager, trap)
    :ok = Manager.register(manager, spender)
    mob_at(1, 50, 50)

    assert [%Cell{group_id: 1}, %Cell{group_id: 2}] =
             UnitTimer.order(Storage.get_cells_by_group(1) ++ Storage.get_cells_by_group(2))

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 2, {50, 50}, {:mob, 1}, 1_000}
    assert %Group{state: %{trap: %TrapState{phase: :used}, strikes: 1}} = Storage.get(1)
  end

  test "a command removing another group's cell keeps that group's strikes earlier in the pass",
       %{manager: manager} do
    :ok =
      Manager.register(
        manager,
        field(1, [{50, 50}, {60, 50}], handler: Tally, state: %{strikes: 0})
      )

    remover =
      field(2, [{70, 50}], state: %{test_pid: self(), commands: [{:remove_cells, 1, [{60, 50}]}]})

    :ok = Manager.register(manager, remover)
    mob_at(1, 50, 50)
    mob_at(2, 70, 50)

    assert [%Cell{group_id: 1, x: 50}, %Cell{group_id: 1}, %Cell{group_id: 2}] =
             UnitTimer.order(Storage.get_cells_by_group(1) ++ Storage.get_cells_by_group(2))

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 2, {70, 50}, {:mob, 2}, 1_000}
    assert %Group{cells: [{50, 50}], state: %{strikes: 1}} = Storage.get(1)
  end

  test "a unit_generation bump stops the cell's remaining strikes and the new unit starts fresh",
       %{manager: manager} do
    :ok =
      Manager.register(
        manager,
        field(1, [{50, 50}], state: %{test_pid: self(), replace_unit: true})
      )

    mob_at(1, 50, 50)
    mob_at(2, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:struck, 1, {50, 50}, _first, 1_000}
    refute_received {:struck, _, _, _, _}
    assert %Group{state: %{unit_generation: 1}} = Storage.get(1)

    :ok = Manager.tick(manager, 1_100)

    assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_100}
    assert_received {:struck, 1, {50, 50}, {:mob, 2}, 1_100}
  end

  test "a strike removing its own cell ends that cell at once and the group keeps its pass state",
       %{manager: manager} do
    burnout = field(1, [{50, 50}, {53, 50}], unit_range: 0, handler: Burnout)
    :ok = Manager.register(manager, %{burnout | state: %{test_pid: self(), strikes: 0}})
    mob_at(1, 50, 50)
    mob_at(2, 50, 50)
    mob_at(3, 53, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:burned, {50, 50}, _first}
    refute_received {:burned, {50, 50}, _second}
    assert_received {:burned, {53, 50}, {:mob, 3}}
    assert Storage.get_cells_by_group(1) == []
    assert Storage.get(1) == nil
  end

  test "a group losing some cells keeps the rest with its pass state", %{manager: manager} do
    burnout = field(1, [{50, 50}, {53, 50}], unit_range: 0, handler: Burnout)
    :ok = Manager.register(manager, %{burnout | state: %{test_pid: self(), strikes: 0}})
    mob_at(1, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:burned, {50, 50}, {:mob, 1}}
    assert %Group{cells: [{53, 50}], state: %{strikes: 1}} = Storage.get(1)
    assert [%Cell{x: 53, y: 50}] = Storage.get_cells_by_group(1)
  end

  test "an expiring strike removing the last cell strikes nobody else and ends the group once",
       %{manager: manager} do
    burnout = field(1, [{50, 50}], unit_range: 0, handler: Burnout)

    :ok =
      Manager.register(manager, %{burnout | state: %{test_pid: self(), strikes: 0, tag: :expire}})

    mob_at(1, 50, 50)
    mob_at(2, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:burned, {50, 50}, _first}
    refute_received {:burned, {50, 50}, _second}
    assert_received {:ended, 1}
    refute_received {:ended, 1}
    assert Storage.get(1) == nil
  end

  test "a removal deferred to the end of the cell strikes every unit on it first",
       %{manager: manager} do
    burnout = field(1, [{50, 50}, {53, 50}], unit_range: 0, handler: Burnout)

    :ok =
      Manager.register(manager, %{
        burnout
        | state: %{test_pid: self(), strikes: 0, after_cell: true}
      })

    mob_at(1, 50, 50)
    mob_at(2, 50, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:burned, {50, 50}, {:mob, 1}}
    assert_received {:burned, {50, 50}, {:mob, 2}}
    assert %Group{cells: [{53, 50}], state: %{strikes: 2}} = Storage.get(1)
  end

  test "a cell removed earlier in the pass strikes nothing", %{manager: manager} do
    burnout = field(1, [{50, 50}, {53, 50}, {56, 50}], unit_range: 0, handler: Burnout)

    :ok =
      Manager.register(manager, %{
        burnout
        | state: %{test_pid: self(), strikes: 0, remove: [{53, 50}]}
      })

    mob_at(1, 50, 50)
    mob_at(2, 53, 50)

    :ok = Manager.tick(manager, 1_000)

    assert_received {:burned, {50, 50}, {:mob, 1}}
    refute_received {:burned, {53, 50}, _}
    assert %Group{cells: [{50, 50}, {56, 50}]} = Storage.get(1)
  end

  describe "cell_profile/2" do
    @dissonance %{skill_id: 317, interval: 3_000, no_overlap: true}

    test "a NoOverlap profile key is shared across groups: one strike per profile interval", %{
      manager: manager
    } do
      profiled = [handler: Profiled, state: %{test_pid: self(), profile: @dissonance}]
      :ok = Manager.register(manager, field(1, [{50, 50}], profiled))
      :ok = Manager.register(manager, field(2, [{50, 50}], [skill_id: 90] ++ profiled))
      mob_at(1, 50, 50)

      :ok = Manager.tick(manager, 1_000)
      assert_received {:struck_as, _group, {:mob, 1}, 1_000, @dissonance}
      refute_received {:struck_as, _, _, _, _}

      :ok = Manager.tick(manager, 2_000)
      :ok = Manager.tick(manager, 3_999)
      refute_received {:struck_as, _, _, _, _}

      :ok = Manager.tick(manager, 4_000)
      assert_received {:struck_as, _group, {:mob, 1}, 4_000, @dissonance}
      refute_received {:struck_as, _, _, _, _}
    end

    test "a :none cell strikes nothing", %{manager: manager} do
      :ok =
        Manager.register(
          manager,
          field(1, [{50, 50}], handler: Profiled, state: %{test_pid: self(), profile: :none})
        )

      mob_at(1, 50, 50)

      :ok = Manager.tick(manager, 1_000)

      refute_received {:struck_as, _, _, _, _}
    end

    test "the stored group keeps its own skill, interval and NoOverlap after the pass", %{
      manager: manager
    } do
      :ok =
        Manager.register(
          manager,
          field(1, [{50, 50}],
            handler: Profiled,
            state: %{test_pid: self(), profile: @dissonance}
          )
        )

      mob_at(1, 50, 50)

      :ok = Manager.tick(manager, 1_000)

      assert_received {:struck_as, 1, {:mob, 1}, 1_000, @dissonance}
      assert %Group{skill_id: 89, interval: 450, no_overlap: false} = Storage.get(1)
    end
  end

  test "cells run in skill-unit table order: id remainder by 283, then id" do
    wrap = 283 * 5_216_944 + 282

    cells =
      for {id, x} <- [{wrap, 1}, {wrap + 1, 2}, {wrap + 284, 3}] do
        %Cell{cell_id: id, group_id: 1, map_name: @map, x: x, y: 0}
      end

    assert [2, 3, 1] = cells |> UnitTimer.order() |> Enum.map(& &1.x)
  end

  describe "the ground-unit skill-used tail" do
    test "a struck monster is told the field's skill was used on it", %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}]))
      mob_at(1, 50, 50)
      UnitRegistry.register_unit(:mob, 1, MobState, mob_state(1), self())

      :ok = Manager.tick(manager, 1_000)

      assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}

      assert_received {:"$gen_cast", {:ai, {:skill_event, {:player, 1}, {:skillused, 89}, 1_000}}}
    end

    test "a monster the field does not strike is told nothing", %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}]))
      mob_at(1, 60, 60)
      UnitRegistry.register_unit(:mob, 1, MobState, mob_state(1), self())

      :ok = Manager.tick(manager, 1_000)

      refute_received {:"$gen_cast", {:ai, {:skill_event, _source, _event, _tick}}}
    end

    test "a field's own monster caster is not told", %{manager: manager} do
      :ok = Manager.register(manager, field(1, [{50, 50}], caster_type: :mob))
      mob_at(1, 50, 50)
      UnitRegistry.register_unit(:mob, 1, MobState, mob_state(1), self())

      :ok = Manager.tick(manager, 1_000)

      assert_received {:struck, 1, {50, 50}, {:mob, 1}, 1_000}
      refute_received {:"$gen_cast", {:ai, {:skill_event, _source, _event, _tick}}}
    end
  end

  defp mob_state(id) do
    struct!(MobState,
      instance_id: id,
      mob_id: 1002,
      mob_data: Aesir.TestMob.definition(),
      spawn_ref: "",
      x: 50,
      y: 50,
      map_name: @map,
      hp: 100,
      sp: 10,
      spawned_at: 0
    )
  end
end
