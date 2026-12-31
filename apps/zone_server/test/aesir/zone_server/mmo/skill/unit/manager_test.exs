defmodule Aesir.ZoneServer.Mmo.Skill.Unit.ManagerTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import ExUnit.CaptureLog
  import Mimic
  import Aesir.TestWait, only: [assert_eventually: 1]

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell, as: MapCell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Id
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Traps
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  defmodule FakeUnit do
    @behaviour Ground

    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    @impl Ground
    def on_place(%Group{center: center}) do
      {:ok, %{cells: [center], state: %{}, interval: 450, duration: 5_000}}
    end

    @impl Ground
    def on_interval(%Group{state: state} = group, _now) do
      cond do
        Map.get(state, :expire_now) ->
          {:expire, group}

        drop = Map.get(state, :drop_cells) ->
          {:ok, %{group | state: Map.delete(state, :drop_cells)}, {:remove_cells, drop}}

        true ->
          {:ok, %{group | state: Map.update(state, :ticks, 1, &(&1 + 1))}}
      end
    end

    @impl Ground
    def on_expire(%Group{group_id: group_id, state: state}) do
      if test_pid = state[:test_pid], do: send(test_pid, {:expired, group_id})
      :ok
    end
  end

  defmodule OutUnit do
    @behaviour Ground

    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    @impl Ground
    def on_place(%Group{cells: cells}),
      do: {:ok, %{cells: cells, state: %{}, interval: 450, duration: 5_000}}

    @impl Ground
    def on_interval(%Group{} = group, _now), do: {:ok, group}

    @impl Ground
    def on_out(%Group{group_id: group_id, state: %{test_pid: test_pid}} = group, mover) do
      send(test_pid, {:out, group_id, mover})
      {:ok, group}
    end
  end

  defmodule TouchOutUnit do
    @behaviour Ground

    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    @impl Ground
    def on_place(%Group{cells: cells}),
      do: {:ok, %{cells: cells, state: %{}, interval: 450, duration: 5_000}}

    @impl Ground
    def on_interval(%Group{} = group, _now), do: {:ok, group}

    @impl Ground
    def on_touch(%Group{group_id: group_id, state: %{test_pid: test_pid}} = group, mover) do
      send(test_pid, {:touch, group_id, mover})
      {:ok, group}
    end

    @impl Ground
    def on_out(%Group{group_id: group_id, state: %{test_pid: test_pid}} = group, mover) do
      send(test_pid, {:out, group_id, mover})
      {:ok, group}
    end
  end

  defmodule FieldUnit do
    @behaviour Ground

    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    @impl Ground
    def on_place(%Group{center: center}) do
      {:ok, %{cells: [center], state: %{}, interval: 450, duration: 5_000}}
    end

    @impl Ground
    def on_interval(group, _now), do: {:ok, group}

    @impl Ground
    def on_expire(_group), do: :ok

    @impl Ground
    def field_support(_group) do
      %{status_type: :sc_quagmire, params: [], target?: fn _target -> true end}
    end
  end

  defmodule LingerField do
    def on_interval(group, _now), do: {:ok, group}

    def field_support(_group),
      do: %{
        status_type: :sc_quagmire,
        params: [val2: 10],
        target?: fn _ -> true end,
        linger_ms: 20_000
      }
  end

  defmodule EmptyField do
    def on_interval(group, _now), do: {:ok, group}
    def field_support(_group), do: %{status_type: nil, params: [], target?: fn _ -> true end}
  end

  defmodule SerializedUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    def on_touch(%Group{state: %{test_pid: test_pid}} = group, mover) do
      send(test_pid, {:touch_started, self()})

      receive do
        :release_touch -> :ok
      end

      {:ok,
       %{
         group
         | caster_id: 22,
           target_type: elem(mover, 0),
           target_id: elem(mover, 1),
           map_name: "geffen",
           cells: [{20, 20}],
           expires_at: 30_000,
           state: Map.put(group.state, :touched, true)
       }}
    end

    def on_interval(%Group{state: state} = group, _now) do
      {:ok, %{group | state: Map.put(state, :ticked_after_touch, state[:touched] == true)}}
    end

    def on_expire(_group), do: :ok
  end

  defmodule TrapUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
    alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap

    def unit_targets(%Group{} = group, _cell, refs),
      do: if(Trap.armed?(group), do: refs, else: [])

    def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, _cell, mover, now) do
      if Trap.armed?(group) do
        send(test_pid, {:trap_triggered, mover})
        {:ok, go_off(group, mover, now)}
      else
        {:ok, group}
      end
    end

    defp go_off(%Group{state: %{capture?: true, hold_ms: hold_ms}} = group, mover, now) do
      captured = Trap.transition(group, :captured, now, hold_ms)
      %{captured | visibility: :public, state: Map.put(captured.state, :caught, mover)}
    end

    defp go_off(%Group{} = group, _mover, now), do: Trap.spring(group, now)

    def on_interval(group, _now), do: {:ok, group}

    def on_expire(%Group{state: %{test_pid: test_pid} = state}) do
      send(test_pid, {:trap_ended, Map.get(state, :caught)})
      :ok
    end
  end

  defmodule ClaymoreUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
    alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap

    def unit_targets(%Group{} = group, _cell, refs),
      do: if(Trap.armed?(group), do: refs, else: [])

    def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, _cell, mover, now) do
      send(test_pid, {:claymore_touch, mover})
      {:ok, Trap.spring(group, now), [{:spend_traps, group.map_name, group.center, 2}]}
    end

    def on_interval(group, _now), do: {:ok, group}
    def on_expire(_group), do: :ok
  end

  defmodule NaturalExpiryUnit do
    @behaviour Ground

    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
    alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap

    @impl Ground
    def on_place(%Group{center: center}) do
      {:ok, %{cells: [center], state: %{}, interval: 450, duration: 5_000}}
    end

    @impl Ground
    def on_interval(group, _now), do: {:ok, group}

    @impl Ground
    def unit_targets(%Group{} = group, _cell, refs),
      do: if(Trap.armed?(group), do: refs, else: [])

    @impl Ground
    def on_unit_hit(%Group{state: %{test_pid: test_pid}} = group, _cell, _mover, now) do
      send(test_pid, {:detonated, :contact, group.group_id})
      {:ok, Trap.spring(group, now)}
    end

    @impl Ground
    def on_natural_expiry(%Group{state: %{test_pid: test_pid}} = group) do
      live = Storage.get(group.group_id)

      send(
        test_pid,
        {:detonated, :natural, group.group_id, live.state.trap.phase, live.expires_at}
      )

      case group.state[:natural_expiry_result] do
        :raise -> raise "natural expiry callback failed"
        nil -> :ok
        result -> result
      end
    end
  end

  defmodule FailingUnit do
    def on_interval(_group, _now), do: raise("callback failed")
    def on_expire(_group), do: :ok
  end

  defmodule OriginUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Origin

    def on_interval(%{state: %{test_pid: test_pid}} = group, _now) do
      send(test_pid, {:ground_origin, Origin.current()})
      {:ok, group}
    end

    def on_expire(_group), do: :ok
  end

  defmodule ForeignIdUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    def on_interval(%Group{state: state} = group, _now) do
      updated = %{group | group_id: state.foreign_group_id, state: %{foreign: true}}

      case state.result do
        :ok -> {:ok, updated}
        :expire -> {:expire, updated}
      end
    end

    def on_expire(%Group{group_id: group_id, state: state}) do
      send(state.test_pid, {:expired, group_id})
      :ok
    end
  end

  defmodule WaterBallSequenceUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    def on_interval(%Group{state: %{test_pid: test_pid}} = group, _now) do
      send(test_pid, :water_ball_hit)
      {:ok, group}
    end
  end

  defmodule BlockedWaterBallUnit do
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    def on_interval(%Group{state: state} = group, _now) do
      {:ok, %{group | state: Map.put(state, :water_ball_fired, false)}}
    end
  end

  setup do
    stub(Catalog, :ground_module_for, fn
      :fake_unit -> {:ok, FakeUnit}
      :serialized_unit -> {:ok, SerializedUnit}
      :trap_unit -> {:ok, TrapUnit}
      :natural_expiry_unit -> {:ok, NaturalExpiryUnit}
      :failing_unit -> {:ok, FailingUnit}
      :origin_unit -> {:ok, OriginUnit}
      :foreign_id_unit -> {:ok, ForeignIdUnit}
      :field_unit -> {:ok, FieldUnit}
      :water_ball_sequence -> {:ok, WaterBallSequenceUnit}
      :blocked_water_ball -> {:ok, BlockedWaterBallUnit}
      :ht_landmine -> {:ok, FakeUnit}
      :other_exclusive_unit -> {:ok, FakeUnit}
      :barrier_unit -> {:ok, FakeUnit}
      :mg_safetywall -> {:ok, FakeUnit}
      :mg_firewall -> {:ok, FakeUnit}
      :pr_magnus -> {:ok, FakeUnit}
    end)

    :ok
  end

  defp start_manager(now, opts \\ []) do
    manager =
      start_supervised!(
        {Manager,
         Keyword.merge(
           [
             name: nil,
             clock: fn -> now end,
             schedule_tick: fn _pid, _interval -> :ok end,
             unit_available?: fn _unit_type, _unit_id, _map_name -> true end
           ],
           opts
         )}
      )

    Process.put({Manager, :server}, manager)
    manager
  end

  defp group(group_id, attrs) do
    build(:skill_unit_group,
      group_id: group_id,
      skill_id: 0,
      skill_name: :fake_unit,
      level: 1,
      caster_id: 1,
      caster_type: :player,
      map_name: "prontera",
      center: {100, 100},
      cells: [{100, 100}],
      created_at: 10_000,
      next_tick_at: 0,
      expires_at: 1_000_000,
      interval: 450,
      state: %{}
    )
    |> struct!(attrs)
  end

  defp trap_group(group_id, attrs \\ []) do
    group(
      group_id,
      Keyword.merge(
        [
          skill_id: 116,
          skill_name: :ht_landmine,
          visibility: :none,
          state: %{base_damage: 100, trap: %TrapState{reclaim_item_id: 1065}}
        ],
        attrs
      )
    )
  end

  defp trap_state(attrs \\ []),
    do: struct(TrapState, Keyword.merge([reclaim_item_id: 1065], attrs))

  defp register_player(player_id, party_id) do
    state = %PlayerState{character_id: player_id, party_id: party_id}
    :ok = UnitRegistry.register_unit(:player, player_id, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, player_id, 100, 100, "prontera")
  end

  describe "Hunter trap transitions" do
    test "delivers a party-only trap only to its caster and party members" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, %Aesir.Net.SkillUnitSpawn{} ->
        send(test_pid, {:spawn, player_id})
        :ok
      end)

      manager = start_manager(10_000)
      register_player(1, 10)
      register_player(2, 10)
      register_player(3, 20)

      assert :ok =
               Manager.register(manager, trap_group(1, visibility: :party_only, party_id: 10))

      assert_receive {:spawn, 1}
      assert_receive {:spawn, 2}
      refute_receive {:spawn, 3}
    end

    test "despawns a party-only trap for an observer who has since left the party" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, packet ->
        send(test_pid, {:published, player_id, packet})
        :ok
      end)

      manager = start_manager(10_000)
      register_player(1, 10)
      register_player(2, 10)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   visibility: :party_only,
                   party_id: 10,
                   next_tick_at: 11_000,
                   expires_at: 11_000
                 )
               )

      assert_receive {:published, 1, %Aesir.Net.SkillUnitSpawn{}}
      assert_receive {:published, 2, %Aesir.Net.SkillUnitSpawn{}}
      assert MapSet.new([1]) == Storage.get_observer_groups(2)

      register_player(2, 0)
      assert :ok = Manager.tick(manager, 11_500)

      assert_receive {:published, 1,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_EXPIRED
                      }}

      assert_receive {:published, 2,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_EXPIRED
                      }}

      assert MapSet.new() == Storage.get_observer_groups(2)
    end

    test "keeps Blast Mine and Claymore Trap on the public area seam" do
      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map,
                                       _x,
                                       _y,
                                       _range,
                                       %Aesir.Net.SkillUnitSpawn{group: %{skill_id: skill_id}} ->
        send(test_pid, {:public_spawn, skill_id})
        :ok
      end)

      manager = start_manager(10_000)
      register_player(3, 20)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_id: 121,
                   skill_name: :ht_blastmine,
                   handler: FakeUnit,
                   visibility: :public
                 )
               )

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(2,
                   skill_id: 123,
                   skill_name: :ht_claymoretrap,
                   handler: FakeUnit,
                   visibility: :public,
                   center: {103, 100},
                   cells: [{103, 100}]
                 )
               )

      assert_receive {:public_spawn, 121}
      assert_receive {:public_spawn, 123}
    end

    test "filters party-only groups from observer snapshots" do
      test_pid = self()

      stub(Broadcast, :to_player, fn
        player_id, %Aesir.Net.SkillUnitSnapshot{} = snapshot ->
          send(test_pid, {:snapshot, player_id, snapshot})
          :ok

        _player_id, %Aesir.Net.SkillUnitSpawn{} ->
          :ok
      end)

      manager = start_manager(10_000)
      register_player(2, 10)
      register_player(3, 20)

      assert :ok =
               Manager.register(manager, trap_group(1, visibility: :party_only, party_id: 10))

      assert MapSet.new([1]) == Manager.snapshot_for(manager, 2, "prontera", 100, 100, 0)
      assert_receive {:snapshot, 2, %Aesir.Net.SkillUnitSnapshot{groups: [%{group_id: 1}]}}

      assert MapSet.new() == Manager.snapshot_for(manager, 3, "prontera", 100, 100, 0)
      assert_receive {:snapshot, 3, %Aesir.Net.SkillUnitSnapshot{groups: []}}
    end

    test "Detecting reveals a party-only trap without duplicating a tracked spawn" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, %Aesir.Net.SkillUnitSpawn{} ->
        send(test_pid, {:spawn, player_id})
        :ok
      end)

      manager = start_manager(10_000)
      register_player(3, 20)

      assert :ok =
               Manager.register(manager, trap_group(1, visibility: :party_only, party_id: 10))

      refute_receive {:spawn, 3}
      assert {:ok, [1]} = Manager.reveal_traps(manager, "prontera", 100, 100, 0)
      assert_receive {:spawn, 3}
      assert MapSet.new([1]) == Storage.get_observer_groups(3)

      assert {:ok, []} = Manager.reveal_traps(manager, "prontera", 100, 100, 0)
      refute_receive {:spawn, 3}
    end

    test "preserves party-only visibility through the first armed trigger" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, packet ->
        send(test_pid, {:published, player_id, packet})
        :ok
      end)

      manager = start_manager(10_000)
      :ok = SpatialIndex.add_unit(:player, 99, 105, 100, "prontera")

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :trap_unit,
                   visibility: :party_only,
                   unit_range: 1,
                   state: %{base_damage: 100, test_pid: self(), trap: trap_state()}
                 )
               )

      :ok = SpatialIndex.add_unit(:mob, 20, 101, 100, "prontera")
      assert :ok = Manager.tick(manager, 10_000)
      :ok = SpatialIndex.add_unit(:mob, 21, 100, 101, "prontera")
      assert :ok = Manager.tick(manager, 11_000)

      assert_received {:trap_triggered, {:mob, 20}}
      refute_received {:trap_triggered, {:mob, 21}}

      assert %Group{
               visibility: :party_only,
               expires_at: 11_500,
               state: %{trap: %TrapState{phase: :used}}
             } = Storage.get(1)

      assert [%Cell{group_id: 1}] = Storage.get_cells_by_group(1)
      refute_receive {:published, 99, %Aesir.Net.SkillUnitSpawn{}}
    end

    test "persists a captured trap until its capped expiry, then ends it through on_expire" do
      manager = start_manager(10_000)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :trap_unit,
                   visibility: :party_only,
                   unit_range: 1,
                   expires_at: 14_000,
                   state: %{
                     base_damage: 100,
                     test_pid: self(),
                     capture?: true,
                     hold_ms: 8_000,
                     trap: trap_state()
                   }
                 )
               )

      :ok = SpatialIndex.add_unit(:mob, 20, 100, 100, "prontera")
      assert :ok = Manager.tick(manager, 10_000)

      assert_received {:trap_triggered, {:mob, 20}}

      assert %Group{
               visibility: :public,
               expires_at: 14_000,
               state: %{caught: {:mob, 20}, trap: %TrapState{phase: :captured}}
             } = Storage.get(1)

      assert :ok = Manager.tick(manager, 13_999)
      assert %Group{} = Storage.get(1)
      refute_received {:trap_triggered, _}
      refute_received {:trap_ended, _}

      assert :ok = Manager.tick(manager, 14_000)
      assert nil == Storage.get(1)
      assert_received {:trap_ended, {:mob, 20}}
    end

    test "returns one floor trap only on paid live-player natural expiry" do
      test_pid = self()

      stub(Coordinator, :drop_items, fn map_name, items, x, y ->
        send(test_pid, {:dropped, map_name, items, x, y})
        :ok
      end)

      manager = start_manager(10_000)

      paid =
        trap_state(return_item_on_expiry?: true, natural_expiry: :drop_item)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1, expires_at: 10_000, state: %{base_damage: 100, trap: paid})
               )

      assert :ok = Manager.tick(manager, 10_000)
      assert_received {:dropped, "prontera", [{1065, 1, 100, 100, true}], 100, 100}
      assert nil == Storage.get(1)
    end

    test "a spent trap returns its item on paid live-player natural expiry, as an armed one does" do
      test_pid = self()

      stub(Coordinator, :drop_items, fn map_name, items, x, y ->
        send(test_pid, {:dropped, map_name, items, x, y})
        :ok
      end)

      manager = start_manager(10_000)
      spent = trap_state(phase: :spent, return_item_on_expiry?: true, natural_expiry: :drop_item)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1, expires_at: 10_000, state: %{base_damage: 100, trap: spent})
               )

      assert :ok = Manager.tick(manager, 10_000)
      assert_received {:dropped, "prontera", [{1065, 1, 100, 100, true}], 100, 100}
      assert nil == Storage.get(1)
    end

    test "does not return a paid trap during caster-loss cleanup" do
      test_pid = self()

      stub(Coordinator, :drop_items, fn map_name, items, x, y ->
        send(test_pid, {:dropped, map_name, items, x, y})
        :ok
      end)

      manager = start_manager(10_000)
      paid = trap_state(return_item_on_expiry?: true, natural_expiry: :drop_item)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   expires_at: 20_000,
                   state: %{base_damage: 100, trap: paid},
                   lifecycle_policy: %LifecyclePolicy{on_caster_loss: :expire}
                 )
               )

      assert :ok = Lifecycle.publish_departure(:player, 1, "prontera", :termination)
      assert :ok = Manager.tick(manager, 10_000)
      assert nil == Storage.get(1)
      refute_received {:dropped, _, _, _, _}
    end

    test "runs natural detonation before exactly 1.5 seconds of visible used state" do
      manager = start_manager(10_000)
      trap = trap_state(natural_expiry: :become_used, return_item_on_expiry?: true)

      reject(&Coordinator.drop_items/4)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :natural_expiry_unit,
                   visibility: :public,
                   expires_at: 10_000,
                   state: %{
                     base_damage: 100,
                     natural_expiry_result: :ok,
                     test_pid: self(),
                     trap: trap
                   }
                 )
               )

      assert :ok = Manager.tick(manager, 10_000)
      assert_received {:detonated, :natural, 1, :armed, 10_000}

      assert %Group{
               visibility: :public,
               expires_at: 11_500,
               state: %{trap: %TrapState{phase: :used}}
             } = Storage.get(1)

      assert :ok = Manager.tick(manager, 11_499)
      assert %Group{} = Storage.get(1)
      refute_received {:detonated, :natural, 1, _, _}

      assert :ok = Manager.tick(manager, 11_500)
      assert nil == Storage.get(1)
    end

    test "continues the used lifecycle when natural expiry returns an error" do
      manager = start_manager(10_000)
      trap = trap_state(natural_expiry: :become_used)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :natural_expiry_unit,
                   visibility: :public,
                   expires_at: 10_000,
                   state: %{
                     base_damage: 100,
                     natural_expiry_result: {:error, :detonation_failed},
                     test_pid: self(),
                     trap: trap
                   }
                 )
               )

      log = capture_log(fn -> assert :ok = Manager.tick(manager, 10_000) end)

      assert log =~ "callback=on_natural_expiry failed"
      assert log =~ "{:returned_error, :detonation_failed}"
      refute log =~ "invalid_natural_expiry_return"
      assert_received {:detonated, :natural, 1, :armed, 10_000}

      assert %Group{expires_at: 11_500, state: %{trap: %TrapState{phase: :used}}} =
               Storage.get(1)
    end

    test "continues the used lifecycle when natural expiry returns an invalid value" do
      manager = start_manager(10_000)
      trap = trap_state(natural_expiry: :become_used)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :natural_expiry_unit,
                   visibility: :public,
                   expires_at: 10_000,
                   state: %{
                     base_damage: 100,
                     natural_expiry_result: :invalid,
                     test_pid: self(),
                     trap: trap
                   }
                 )
               )

      log = capture_log(fn -> assert :ok = Manager.tick(manager, 10_000) end)

      assert log =~ "callback=on_natural_expiry failed"
      assert log =~ "{:invalid_natural_expiry_return, :invalid}"
      assert_received {:detonated, :natural, 1, :armed, 10_000}

      assert %Group{expires_at: 11_500, state: %{trap: %TrapState{phase: :used}}} =
               Storage.get(1)
    end

    test "continues the used lifecycle when natural expiry raises" do
      manager = start_manager(10_000)
      trap = trap_state(natural_expiry: :become_used)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   skill_name: :natural_expiry_unit,
                   visibility: :public,
                   expires_at: 10_000,
                   state: %{
                     base_damage: 100,
                     natural_expiry_result: :raise,
                     test_pid: self(),
                     trap: trap
                   }
                 )
               )

      log = capture_log(fn -> assert :ok = Manager.tick(manager, 10_000) end)

      assert log =~ "callback=on_natural_expiry failed"
      assert log =~ "natural expiry callback failed"
      assert_received {:detonated, :natural, 1, :armed, 10_000}

      assert %Group{expires_at: 11_500, state: %{trap: %TrapState{phase: :used}}} =
               Storage.get(1)
    end

    test "serializes contact and timeout so only the winning path detonates" do
      manager = start_manager(9_000)
      trap = trap_state(natural_expiry: :become_used)

      for {group_id, center} <- [{1, {100, 100}}, {2, {110, 100}}] do
        assert :ok =
                 Manager.register(
                   manager,
                   trap_group(group_id,
                     skill_name: :natural_expiry_unit,
                     visibility: :public,
                     unit_range: 1,
                     center: center,
                     cells: [center],
                     expires_at: 10_000,
                     state: %{
                       base_damage: 100,
                       natural_expiry_result: :ok,
                       test_pid: self(),
                       trap: trap
                     }
                   )
                 )
      end

      :ok = SpatialIndex.add_unit(:mob, 20, 101, 100, "prontera")
      assert :ok = Manager.tick(manager, 9_000)
      :ok = SpatialIndex.add_unit(:mob, 21, 111, 100, "prontera")
      assert :ok = Manager.tick(manager, 10_000)
      assert :ok = Manager.tick(manager, 10_100)

      assert_received {:detonated, :contact, 1}
      refute_received {:detonated, :natural, 1, _, _}
      assert_received {:detonated, :natural, 2, :armed, 10_000}
      refute_received {:detonated, :contact, 2}

      assert nil == Storage.get(1)

      assert %Group{expires_at: 11_500, state: %{trap: %TrapState{phase: :used}}} =
               Storage.get(2)
    end

    test "reveals a hidden supported trap and materializes it once" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))
      assert [] == Storage.get_cells_by_group(1)

      assert {:ok, [1]} = Manager.reveal_traps(manager, "prontera", 100, 100, 0)
      assert %Group{visibility: :public} = Storage.get(1)
      assert [%Cell{group_id: 1}] = Storage.get_cells_by_group(1)

      assert {:ok, []} = Manager.reveal_traps(manager, "prontera", 100, 100, 0)
      assert [_cell] = Storage.get_cells_by_group(1)
    end

    test "reveals only supported traps in a bounded area and publishes each group once" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, packet ->
        send(test_pid, {:published, player_id, packet})
        :ok
      end)

      manager = start_manager(10_000)
      :ok = SpatialIndex.add_unit(:player, 99, 100, 100, "prontera")
      assert :ok = Manager.register(manager, trap_group(2, cells: [{99, 100}, {100, 100}]))
      assert :ok = Manager.register(manager, trap_group(1, cells: [{101, 101}]))
      assert :ok = Manager.register(manager, trap_group(3, cells: [{102, 100}]))
      assert :ok = Manager.register(manager, group(4, visibility: :none, cells: [{100, 100}]))

      assert {:ok, [1, 2]} = Manager.reveal_traps(manager, "prontera", 100, 100, 1)
      assert %Group{visibility: :none} = Storage.get(3)
      assert %Group{visibility: :none} = Storage.get(4)

      assert_receive {:published, 99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}
      assert_receive {:published, 99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 2}}}
      refute_receive {:published, _, %Aesir.Net.SkillUnitSpawn{}}
    end

    test "includes revealed traps in observer snapshots and cleanup publication" do
      test_pid = self()

      stub(Broadcast, :to_player, fn observer_id, packet ->
        send(test_pid, {:observer, observer_id, packet})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:area, packet})
        :ok
      end)

      manager = start_manager(10_000)
      :ok = SpatialIndex.add_unit(:player, 99, 100, 100, "prontera")
      assert :ok = Manager.register(manager, trap_group(1))

      assert MapSet.new() == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 0)
      assert_receive {:observer, 99, %Aesir.Net.SkillUnitSnapshot{groups: []}}

      assert {:ok, [1]} = Manager.reveal_traps(manager, "prontera", 100, 100, 0)
      assert_receive {:observer, 99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}
      assert MapSet.new([1]) == Storage.get_observer_groups(99)

      assert MapSet.new([1]) == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 0)

      assert_receive {:observer, 99,
                      %Aesir.Net.SkillUnitSnapshot{groups: [%{group_id: 1, cells: [_cell]}]}}

      assert MapSet.new([1]) == Storage.get_observer_groups(99)

      assert {:ok, %{group_id: 1}} =
               Manager.reclaim_trap_group({:player, 1}, 1)

      assert_receive {:area,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_CANCELED
                      }}

      assert MapSet.new() == Storage.get_observer_groups(99)
    end

    test "rolls a failed reveal materialization back to the untouched hidden group" do
      manager = start_manager(10_000)

      blocker =
        group(9,
          visibility: :public,
          state: %{
            exclusive_terrain: true,
            cell_attrs: %{
              {100, 100} => %{flags: [:blocks_movement], state: %{exclusive_terrain: true}}
            }
          }
        )

      trap =
        trap_group(1,
          state: %{
            base_damage: 100,
            trap: trap_state(),
            exclusive_terrain: true
          }
        )

      assert :ok = Manager.register(manager, blocker)
      assert :ok = Manager.register(manager, trap)
      stored = Storage.get(1)

      assert {:error, :exclusive_terrain_overlap} =
               Manager.reveal_traps(manager, "prontera", 100, 100, 0)

      assert ^stored = Storage.get(1)
      assert [] == Storage.get_cells_by_group(1)

      assert [^stored, %Group{group_id: 9}] =
               "prontera"
               |> Storage.get_groups_at_cell(100, 100)
               |> Enum.sort_by(& &1.group_id)
    end

    test "reveals several materialized party-only traps atomically" do
      manager = start_manager(10_000)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1, visibility: :party_only, center: {99, 100}, cells: [{99, 100}])
               )

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(2, visibility: :party_only, center: {101, 100}, cells: [{101, 100}])
               )

      assert {:ok, [1, 2]} = Manager.reveal_traps(manager, "prontera", 100, 100, 1)

      for group_id <- [1, 2] do
        assert %Group{visibility: :public} = Storage.get(group_id)
        assert [%Cell{group_id: ^group_id}] = Storage.get_cells_by_group(group_id)
      end
    end

    test "rejects an invalid trap state before revealing any group in the area" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1, cells: [{100, 100}]))

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(2,
                   cells: [{101, 100}],
                   state: %{base_damage: 100, trap: %TrapState{phase: :invalid}}
                 )
               )

      assert {:error, :invalid_trap_state} =
               Manager.reveal_traps(manager, "prontera", 100, 100, 1)

      assert %Group{visibility: :none} = Storage.get(1)
      assert %Group{visibility: :none} = Storage.get(2)
      assert [] == Storage.get_cells_by_group(1)
      assert [] == Storage.get_cells_by_group(2)
    end

    test "reclaims the lowest-ID eligible owned trap and returns its item" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(2))
      assert :ok = Manager.register(manager, trap_group(1))

      owner = {:player, 1}
      assert {:ok, %{group_id: group_id}} = Traps.aim("prontera", 100, 100, {:reclaim, owner})
      assert {:ok, %{group_id: 1, item_id: 1065}} = Manager.reclaim_trap_group(owner, group_id)

      assert nil == Storage.get(1)
      assert %Group{} = Storage.get(2)
    end

    test "an armed trap set without an item hands back a Trap" do
      manager = start_manager(10_000)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1, state: %{base_damage: 100, trap: %TrapState{reclaim_item_id: nil}})
               )

      assert {:ok, %{group_id: 1, item_id: 1065}} = Manager.reclaim_trap_group({:player, 1}, 1)
    end

    test "serializes concurrent reclaim attempts so only one claims the trap" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))

      results =
        1..2
        |> Task.async_stream(
          fn _ -> Manager.reclaim_trap_group({:player, 1}, 1) end,
          ordered: false
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &match?({:ok, %{group_id: 1, item_id: 1065}}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :not_found})) == 1
      assert nil == Storage.get(1)
    end

    test "rejects ineligible reclaim targets without mutating them" do
      manager = start_manager(10_000)

      assert :ok = Manager.register(manager, trap_group(1, caster_id: 2, cells: [{100, 100}]))

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(2,
                   cells: [{101, 100}],
                   state: %{base_damage: 100, trap: trap_state(phase: :used)}
                 )
               )

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(3,
                   cells: [{102, 100}],
                   state: %{base_damage: 100, trap: %TrapState{phase: :invalid}}
                 )
               )

      assert :ok = Manager.register(manager, group(4, visibility: :none, cells: [{103, 100}]))

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(5,
                   cells: [{104, 100}],
                   state: %{base_damage: 100, trap: trap_state(reclaim_item_id: 1066)}
                 )
               )

      before = Map.new([1, 3, 4], &{&1, Storage.get(&1)})

      assert {:error, :not_owner} =
               Manager.reclaim_trap_group({:player, 1}, 1)

      assert {:error, :invalid_trap_state} =
               Manager.reclaim_trap_group({:player, 1}, 3)

      assert {:error, :unsupported_trap} =
               Manager.reclaim_trap_group({:player, 1}, 4)

      assert {:error, :not_found} =
               Manager.reclaim_trap_group({:player, 1}, 6)

      # A trap past its armed phase is removed without returning an item, and
      # any trap item is returned for an armed one.
      assert {:ok, %{group_id: 2, item_id: nil}} =
               Manager.reclaim_trap_group({:player, 1}, 2)

      assert {:ok, %{group_id: 5, item_id: 1066}} =
               Manager.reclaim_trap_group({:player, 1}, 5)

      assert before == Map.new([1, 3, 4], &{&1, Storage.get(&1)})
      assert Storage.get(2) == nil
      assert Storage.get(5) == nil
    end

    test "springs the lowest-ID eligible trap when groups overlap" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(2))
      assert :ok = Manager.register(manager, trap_group(1))

      assert {:ok, %{group_id: group_id}} = Traps.aim("prontera", 100, 100, :spring)
      assert {:ok, %{group_id: 1, expires_at: 11_500}} = Manager.spring_trap_group(group_id)

      assert %Group{state: %{trap: %TrapState{phase: :sprung}}} = Storage.get(1)
      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(2)
    end

    test "tracks a hidden materialization recipient through out-of-range expiry cleanup" do
      test_pid = self()

      stub(Broadcast, :to_player, fn player_id, packet ->
        send(test_pid, {:published, player_id, packet})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:published_in_range, packet})
        :ok
      end)

      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))
      :ok = SpatialIndex.add_unit(:player, 99, 100, 100, "prontera")

      assert {:ok, %{group_id: 1, expires_at: 11_500}} =
               Manager.spring_trap_group(1)

      assert %Group{
               visibility: :public,
               expires_at: 11_500,
               state: %{trap: %TrapState{phase: :sprung}}
             } = Storage.get(1)

      assert [%Cell{group_id: 1}] = Storage.get_cells_by_group(1)
      assert_receive {:published_in_range, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}

      refute_receive {:published, 99, %Aesir.Net.SkillUnitSpawn{}}
      assert MapSet.new([1]) == Storage.get_observer_groups(99)

      expiry_index = EtsTable.table_for(:skill_unit_expiry_index)
      assert [] == :ets.lookup(expiry_index, {1_000_000, 1})
      assert [{{11_500, 1}, true}] == :ets.lookup(expiry_index, {11_500, 1})

      :ok = SpatialIndex.update_unit_position(:player, 99, 1_000, 1_000, "prontera")
      assert :ok = Manager.tick(manager, 11_500)

      assert_receive {:published, 99,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_EXPIRED
                      }}

      refute_receive {:published, 99, %Aesir.Net.SkillUnitDespawn{group_id: 1}}
      assert MapSet.new() == Storage.get_observer_groups(99)
      assert nil == Storage.get(1)
    end

    test "reaps a sprung trap only when its short expiry becomes due" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))
      assert {:ok, %{expires_at: 11_500}} = Manager.spring_trap_group(1)

      assert :ok = Manager.tick(manager, 11_499)
      assert %Group{} = Storage.get(1)

      assert :ok = Manager.tick(manager, 11_500)
      assert nil == Storage.get(1)
    end

    test "springs an already visible trap without replacing or duplicating its cells" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1, visibility: :public))
      [original_cell] = Storage.get_cells_by_group(1)

      assert {:ok, %{group_id: 1, expires_at: 11_500}} =
               Manager.spring_trap_group(1)

      assert [^original_cell] = Storage.get_cells_by_group(1)

      assert %Group{visibility: :public, state: %{trap: %TrapState{phase: :sprung}}} =
               Storage.get(1)
    end

    test "tracks old and newly in-range replacement recipients through expiry cleanup" do
      test_pid = self()

      stub(Broadcast, :to_player, fn observer_id, packet ->
        send(test_pid, {:observer, observer_id, packet})
        :ok
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:area, packet})
        :ok
      end)

      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1, visibility: :public))
      assert MapSet.new([1]) == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 0)
      assert_receive {:observer, 99, %Aesir.Net.SkillUnitSnapshot{}}

      :ok = SpatialIndex.add_unit(:player, 99, 100, 100, "prontera")
      :ok = SpatialIndex.add_unit(:player, 100, 100, 100, "prontera")
      assert {:ok, %{group_id: 1}} = Manager.spring_trap_group(1)

      assert_receive {:area,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_DESTROYED
                      }}

      assert_receive {:area,
                      %Aesir.Net.SkillUnitSpawn{
                        group: %{group_id: 1, phase: :SKILL_UNIT_PHASE_SPRUNG}
                      }}

      for observer_id <- [99, 100] do
        assert MapSet.new([1]) == Storage.get_observer_groups(observer_id)
      end

      refute_receive {:observer, _, %Aesir.Net.SkillUnitDespawn{group_id: 1}}
      refute_receive {:observer, _, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}

      :ok = SpatialIndex.update_unit_position(:player, 100, 1_000, 1_000, "prontera")
      assert :ok = Manager.tick(manager, 11_500)

      assert_receive {:area,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_EXPIRED
                      }}

      assert_receive {:observer, 100,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        reason: :SKILL_UNIT_DESPAWN_REASON_EXPIRED
                      }}

      refute_receive {:observer, _, %Aesir.Net.SkillUnitDespawn{group_id: 1}}
      assert MapSet.new() == Storage.get_observer_groups(99)
      assert MapSet.new() == Storage.get_observer_groups(100)
    end

    test "rolls a failed spring materialization back with its original state and timing index" do
      manager = start_manager(10_000)

      blocker =
        group(9,
          visibility: :public,
          state: %{
            exclusive_terrain: true,
            cell_attrs: %{
              {100, 100} => %{flags: [:blocks_movement], state: %{exclusive_terrain: true}}
            }
          }
        )

      trap =
        trap_group(1,
          state: %{
            base_damage: 100,
            trap: trap_state(),
            exclusive_terrain: true
          }
        )

      assert :ok = Manager.register(manager, blocker)
      assert :ok = Manager.register(manager, trap)
      stored = Storage.get(1)

      assert {:error, :exclusive_terrain_overlap} =
               Manager.spring_trap_group(1)

      assert ^stored = Storage.get(1)
      assert [] == Storage.get_cells_by_group(1)

      expiry_index = EtsTable.table_for(:skill_unit_expiry_index)
      assert [{{1_000_000, 1}, true}] == :ets.lookup(expiry_index, {1_000_000, 1})
      assert [] == :ets.lookup(expiry_index, {11_500, 1})
    end

    test "serializes concurrent spring attempts so only one spends the trap" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))

      results =
        1..2
        |> Task.async_stream(
          fn _ -> Manager.spring_trap_group(1) end,
          ordered: false
        )
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &match?({:ok, %{group_id: 1, expires_at: 11_500}}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :already_spent})) == 1

      assert %Group{state: %{trap: %TrapState{phase: :sprung}}} = Storage.get(1)
      assert [_cell] = Storage.get_cells_by_group(1)
    end

    test "serializes reclaim against spring so the trap has only one winning transition" do
      manager = start_manager(10_000)
      assert :ok = Manager.register(manager, trap_group(1))

      reclaim =
        Task.async(fn ->
          Manager.reclaim_trap_group({:player, 1}, 1)
        end)

      spring = Task.async(fn -> Manager.spring_trap_group(1) end)
      reclaim_result = Task.await(reclaim)
      spring_result = Task.await(spring)

      # The armed trap is acted on exactly once. The loser finds it gone, and a
      # reclaim that runs second removes the sprung trap without an item, which
      # the reference allows.
      armed_actions =
        Enum.count([reclaim_result, spring_result], fn
          {:ok, %{item_id: 1065}} -> true
          {:ok, %{expires_at: _}} -> true
          _other -> false
        end)

      assert armed_actions == 1

      assert reclaim_result in [
               {:ok, %{group_id: 1, item_id: 1065}},
               {:ok, %{group_id: 1, item_id: nil}},
               {:error, :not_found}
             ]

      assert spring_result in [
               {:ok, %{group_id: 1, expires_at: 11_500}},
               {:error, :not_found},
               {:error, :already_spent}
             ]

      assert Storage.get(1) == nil
    end

    test "rejects ineligible spring targets without mutation" do
      manager = start_manager(10_000)

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(1,
                   cells: [{100, 100}],
                   state: %{base_damage: 100, trap: trap_state(phase: :used)}
                 )
               )

      assert :ok =
               Manager.register(
                 manager,
                 trap_group(2,
                   cells: [{101, 100}],
                   state: %{base_damage: 100, trap: %TrapState{phase: :invalid}}
                 )
               )

      assert :ok = Manager.register(manager, group(3, visibility: :none, cells: [{102, 100}]))
      before = Map.new(1..3, &{&1, Storage.get(&1)})

      assert {:error, :already_spent} = Manager.spring_trap_group(1)
      assert {:error, :invalid_trap_state} = Manager.spring_trap_group(2)
      assert {:error, :unsupported_trap} = Manager.spring_trap_group(3)
      assert {:error, :not_found} = Manager.spring_trap_group(4)

      assert before == Map.new(1..3, &{&1, Storage.get(&1)})
    end
  end

  describe "Claymore Trap spend command" do
    test "spends only the fixed eligible armed set in area without running their callbacks" do
      manager = start_manager(10_000)

      claymore =
        trap_group(1,
          skill_id: 123,
          skill_name: :ht_claymoretrap,
          handler: ClaymoreUnit,
          caster_type: :mob,
          visibility: :public,
          unit_range: 1,
          center: {100, 100},
          cells: [{100, 100}],
          state: %{
            base_damage: 100,
            test_pid: self(),
            trap: trap_state(claymore_spendable?: true)
          }
        )

      eligible =
        for {group_id, skill_name, visibility, {x, y}} <- [
              {2, :ht_landmine, :party_only, {98, 98}},
              {3, :ht_blastmine, :public, {102, 98}},
              {4, :ht_shockwave, :party_only, {98, 102}},
              {5, :ht_sandman, :party_only, {102, 102}},
              {6, :ht_flasher, :party_only, {100, 98}},
              {7, :ht_freezingtrap, :party_only, {98, 100}},
              {8, :ht_claymoretrap, :public, {102, 100}}
            ] do
          trap_group(group_id,
            skill_name: skill_name,
            handler: TrapUnit,
            caster_type: :mob,
            visibility: visibility,
            center: {x, y},
            cells: [{x, y}],
            state: %{
              base_damage: 50,
              test_pid: self(),
              trap: trap_state(claymore_spendable?: true)
            }
          )
        end

      excluded =
        for {group_id, skill_name, {x, y}, trap_attrs} <- [
              {9, :ht_skidtrap, {101, 100}, [claymore_spendable?: false]},
              {10, :ht_anklesnare, {99, 100}, [claymore_spendable?: false]},
              {11, :ht_talkiebox, {100, 101}, [claymore_spendable?: false]},
              {12, :ht_landmine, {101, 101}, [claymore_spendable?: true, phase: :used]},
              {13, :ht_landmine, {99, 99}, [claymore_spendable?: true, phase: :sprung]},
              {14, :ht_landmine, {102, 99}, [claymore_spendable?: true, phase: :captured]},
              {15, :ht_landmine, {105, 105}, [claymore_spendable?: true]}
            ] do
          trap_group(group_id,
            skill_name: skill_name,
            handler: TrapUnit,
            caster_type: :mob,
            center: {x, y},
            cells: [{x, y}],
            state: %{
              base_damage: 50,
              test_pid: self(),
              trap: trap_state(trap_attrs)
            }
          )
        end

      unrelated =
        group(16,
          skill_name: :fake_unit,
          center: {99, 101},
          cells: [{99, 101}],
          visibility: :public
        )

      for g <- [claymore | eligible ++ excluded ++ [unrelated]] do
        assert :ok = Manager.register(manager, g)
      end

      :ok = SpatialIndex.add_unit(:mob, 500, 100, 100, "prontera")
      assert :ok = Manager.tick(manager, 10_000)

      assert_received {:claymore_touch, {:mob, 500}}
      refute_received {:trap_triggered, _}

      assert %Group{
               visibility: :public,
               expires_at: 11_500,
               state: %{trap: %TrapState{phase: :used}}
             } = Storage.get(1)

      for group_id <- [2, 4, 5, 6, 7] do
        assert %Group{
                 visibility: :party_only,
                 expires_at: 11_500,
                 state: %{trap: %TrapState{phase: :used}}
               } = Storage.get(group_id)
      end

      for group_id <- [3, 8] do
        assert %Group{
                 visibility: :public,
                 expires_at: 11_500,
                 state: %{trap: %TrapState{phase: :used}}
               } = Storage.get(group_id)
      end

      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(9)
      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(10)
      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(11)
      assert %Group{state: %{trap: %TrapState{phase: :used}}} = Storage.get(12)
      assert %Group{state: %{trap: %TrapState{phase: :sprung}}} = Storage.get(13)
      assert %Group{state: %{trap: %TrapState{phase: :captured}}} = Storage.get(14)
      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(15)
      assert %Group{} = Storage.get(16)
    end
  end

  describe "targetable cells" do
    test "allocates unique contiguous IDs while advancing through a large visible footprint" do
      manager = start_manager(10_000)
      first = Id.first()
      cells = for index <- 0..80, do: {100 + rem(index, 9), 100 + div(index, 9)}

      :erlang.trace(manager, true, [:call])
      :erlang.trace_pattern({Id, :allocate, 1}, true, [:local])

      on_exit(fn ->
        :erlang.trace_pattern({Id, :allocate, 1}, false, [:local])
      end)

      assert :ok = Manager.register(manager, group(1, visibility: :public, cells: cells))

      :erlang.trace(manager, false, [:call])
      :erlang.trace_pattern({Id, :allocate, 1}, false, [:local])

      for expected_start <- first..(first + 80) do
        assert_receive {:trace, ^manager, :call, {Id, :allocate, [[start: ^expected_start]]}}
      end

      ids = Storage.get_cells_by_group(1) |> Enum.map(& &1.cell_id) |> Enum.sort()
      assert ids == Enum.to_list(first..(first + 80))
    end

    test "keeps ordinary visible groups on the contiguous allocation path" do
      manager = start_manager(10_000)
      first = Id.first()

      assert :ok = Manager.register(manager, group(1, visibility: :public))
      assert :ok = Manager.register(manager, group(2, visibility: :public, cells: [{101, 100}]))

      assert [%Cell{cell_id: ^first, group_id: 1}] = Storage.get_cells_by_group(1)
      assert [%Cell{cell_id: second, group_id: 2}] = Storage.get_cells_by_group(2)
      assert second == first + 1
    end

    test "keeps visible group membership only in storage" do
      manager = start_manager(10_000)

      assert :ok = Manager.register(manager, group(1, visibility: :public))

      refute Map.has_key?(Storage.get(1), :cell_ids)
      assert [%Cell{group_id: 1}] = Storage.get_cells_by_group(1)
    end

    test "materializes terrain and target indexes from a ground unit's cell attributes and publishes decayed HP in snapshots" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            next_tick_at: now,
            interval: 1_000,
            state: %{
              cell_decay: 50,
              cell_attrs: %{
                {100, 100} => %{
                  hp: 100,
                  max_hp: 100,
                  flags: [:targetable, :blocks_movement, :blocks_projectiles],
                  state: %{exclusive_terrain: true}
                }
              }
            }
          )
        )

      [cell] = Storage.get_cells_by_group(1)
      assert MapCell.dynamically_blocked?("prontera", 100, 100)
      assert {:ok, {_module, ^cell, ^manager}} = UnitRegistry.get_unit(:skill_unit, cell.cell_id)

      assert :ok = Manager.tick(manager, now)
      assert %Cell{hp: 50, max_hp: 100} = Storage.get_cell(cell.cell_id)
    end

    test "registers targetable group cells and removes every index on destruction" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 101}],
            state: %{cell_attrs: %{{100, 101} => %{hp: 20, max_hp: 20, flags: [:targetable]}}}
          )
        )

      [cell] = Storage.get_cells_by_group(1)

      assert {:ok, {_module, ^cell, ^manager}} = UnitRegistry.get_unit(:skill_unit, cell.cell_id)

      assert {:ok, {100, 101, "prontera"}} =
               SpatialIndex.get_unit_position(:skill_unit, cell.cell_id)

      assert [cell.cell_id] ==
               SpatialIndex.get_units_in_range(:skill_unit, "prontera", 100, 101, 0)

      assert {:destroyed, ^cell} =
               Manager.damage_targetable_cell(manager, cell.cell_id, 20, {:player, 1})

      assert {:error, :not_found} = UnitRegistry.get_unit(:skill_unit, cell.cell_id)
      assert {:error, :not_found} = SpatialIndex.get_unit_position(:skill_unit, cell.cell_id)
      assert {:error, :not_found} = Manager.targetable_cell(manager, cell.cell_id)
    end

    test "expires the group immediately when damage destroys its last cell" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 101}],
            state: %{cell_attrs: %{{100, 101} => %{hp: 20, max_hp: 20, flags: [:targetable]}}}
          )
        )

      [cell] = Storage.get_cells_by_group(1)

      assert {:destroyed, ^cell} =
               Manager.damage_targetable_cell(manager, cell.cell_id, 20, {:player, 1})

      assert Storage.get(1) == nil
    end

    test "keeps the group alive when damage destroys a non-last cell" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 101}, {100, 102}],
            state: %{
              cell_attrs: %{
                {100, 101} => %{hp: 20, max_hp: 20, flags: [:targetable]},
                {100, 102} => %{hp: 20, max_hp: 20, flags: [:targetable]}
              }
            }
          )
        )

      [first | _] = Storage.get_cells_by_group(1)

      assert {:destroyed, ^first} =
               Manager.damage_targetable_cell(manager, first.cell_id, 20, {:player, 1})

      assert %{group_id: 1} = Storage.get(1)
      assert [_survivor] = Storage.get_cells_by_group(1)
    end

    test "does not expose non-targetable cells as combat targets" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 101}],
            state: %{cell_attrs: %{{100, 101} => %{hp: 20, max_hp: 20, flags: []}}}
          )
        )

      [cell] = Storage.get_cells_by_group(1)

      assert {:error, :not_found} = UnitRegistry.get_unit(:skill_unit, cell.cell_id)
      assert {:error, :not_found} = SpatialIndex.get_unit_position(:skill_unit, cell.cell_id)
      assert {:error, :not_targetable} = Manager.targetable_cell(manager, cell.cell_id)
    end
  end

  describe "exclusive terrain" do
    test "rejects a synthetic exclusive skill while allowing nonexclusive terrain contributions" do
      manager = start_manager(10_000)

      exclusive =
        group(1,
          visibility: :public,
          state: %{
            exclusive_terrain: true,
            cell_attrs: %{
              {100, 100} => %{
                flags: [:blocks_movement],
                state: %{exclusive_terrain: true}
              }
            }
          }
        )

      other_exclusive =
        group(2,
          skill_name: :other_exclusive_unit,
          visibility: :public,
          state: %{
            exclusive_terrain: true,
            cell_attrs: %{
              {100, 100} => %{
                flags: [:blocks_projectiles],
                state: %{exclusive_terrain: true}
              }
            }
          }
        )

      nonexclusive =
        group(3,
          skill_name: :barrier_unit,
          visibility: :public,
          state: %{cell_attrs: %{{100, 100} => %{flags: [:blocks_projectiles]}}}
        )

      assert :ok = Manager.register(manager, exclusive)
      assert {:error, :exclusive_terrain_overlap} = Manager.register(manager, other_exclusive)
      assert :ok = Manager.register(manager, nonexclusive)
      assert MapCell.dynamically_blocked?("prontera", 100, 100)
      assert MapCell.blocks_projectiles?("prontera", 100, 100)
    end
  end

  describe "Venom Dust admission" do
    test "keeps ordinary groups stackable and marks admitted Venom Dust" do
      manager = start_manager(10_000)

      assert :ok = Manager.register(manager, group(1, skill_id: 1))
      assert :ok = Manager.register(manager, group(2, skill_id: 140))
      assert %Group{state: %{removed_by_fire_rain: true}} = Storage.get(2)
      assert %Group{} = ordinary = Storage.get(1)
      assert ordinary.state == %{}
    end
  end

  describe "Safety Wall serialization" do
    test "admits only one of two concurrent same-cell casts from different casters" do
      manager = start_manager(10_000)

      walls = [
        group(1, skill_id: 12, skill_name: :mg_safetywall, caster_id: 100),
        group(2, skill_id: 12, skill_name: :mg_safetywall, caster_id: 200)
      ]

      results =
        walls
        |> Enum.map(&Task.async(fn -> Manager.register(manager, &1) end))
        |> Task.await_many()

      assert Enum.frequencies(results) == %{:ok => 1, {:error, :unit_placement_refused} => 1}
      assert [%Group{skill_id: 12}] = Storage.all()
    end

    test "keeps Magnus visibility and expiry authoritative in the unit manager" do
      test_pid = self()

      stub(Broadcast, :to_player, fn observer_id, packet ->
        send(test_pid, {observer_id, packet})
      end)

      manager = start_manager(10_000)

      magnus =
        group(1,
          skill_id: 79,
          skill_name: :pr_magnus,
          visibility: :public,
          created_at: 10_000,
          next_tick_at: 20_000,
          expires_at: 10_001
        )

      assert :ok = Manager.register(manager, magnus)
      assert MapSet.new([1]) == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 0)
      assert_receive {99, %Aesir.Net.SkillUnitSnapshot{groups: [%{group_id: 1}]}}

      assert :ok = Manager.tick(manager, 10_001)
      assert nil == Storage.get(1)
    end

    test "preserves ordinary same-cell group stacking" do
      manager = start_manager(10_000)

      assert :ok = Manager.register(manager, group(1, caster_id: 100))
      assert :ok = Manager.register(manager, group(2, caster_id: 200))
      assert length(Storage.all()) == 2
    end

    test "serializes two occupant hits against the latest shared wall budget" do
      manager = start_manager(10_000)

      wall =
        group(1,
          skill_id: 12,
          skill_name: :mg_safetywall,
          state: %{hits_remaining: 2, shield_hp: 1_000}
        )

      assert :ok = Manager.register(manager, wall)

      results =
        [100, 200]
        |> Enum.map(fn _occupant ->
          Task.async(fn -> Manager.absorb_safetywall_hit(manager, wall.group_id, 100) end)
        end)
        |> Task.await_many()

      assert Enum.frequencies(results) == %{
               {:block, :keep} => 1,
               {:block, :remove} => 1
             }

      assert nil == Storage.get(wall.group_id)
      assert :pass = Manager.absorb_safetywall_hit(manager, wall.group_id, 100)
    end

    test "serializes concurrent hits against the latest shared HP pool" do
      manager = start_manager(10_000)

      wall =
        group(1,
          skill_id: 12,
          skill_name: :mg_safetywall,
          state: %{hits_remaining: 6, shield_hp: 150}
        )

      assert :ok = Manager.register(manager, wall)

      results =
        [100, 200]
        |> Enum.map(fn _occupant ->
          Task.async(fn -> Manager.absorb_safetywall_hit(manager, wall.group_id, 100) end)
        end)
        |> Task.await_many()

      assert Enum.frequencies(results) == %{
               {:block, :keep} => 1,
               {:block, :remove} => 1
             }

      assert nil == Storage.get(wall.group_id)
    end

    test "a wall with no damage pool blocks any size of hit until its quota runs out" do
      manager = start_manager(10_000)

      wall =
        group(1,
          skill_id: 12,
          skill_name: :mg_safetywall,
          state: %{hits_remaining: 2, shield_hp: nil}
        )

      assert :ok = Manager.register(manager, wall)

      assert {:block, :keep} = Manager.absorb_safetywall_hit(manager, wall.group_id, 999_999)
      assert %Group{state: %{hits_remaining: 1, shield_hp: nil}} = Storage.get(wall.group_id)

      assert {:block, :remove} = Manager.absorb_safetywall_hit(manager, wall.group_id, 999_999)
      assert nil == Storage.get(wall.group_id)
    end
  end

  describe "Water Ball sequences" do
    test "claims water sources in caller order when source cell IDs are reused" do
      manager = start_manager(10_000)

      second_source =
        group(1,
          visibility: :public,
          cells: [{101, 100}],
          next_tick_at: 20_000,
          state: %{cell_attrs: %{{101, 100} => %{flags: [:consumable_water]}}}
        )

      first_source =
        group(2,
          visibility: :public,
          cells: [{100, 100}],
          next_tick_at: 20_000,
          state: %{cell_attrs: %{{100, 100} => %{flags: [:consumable_water]}}}
        )

      assert :ok = Manager.register(manager, second_source)
      assert :ok = Manager.register(manager, first_source)

      sequence =
        group(3,
          skill_name: :water_ball_sequence,
          visibility: :none,
          cells: [],
          next_tick_at: 10_000,
          state: %{water_ball_sequence: true, test_pid: self()}
        )

      assert {:ok, %Group{}} =
               Manager.register_water_ball_sequence(manager, sequence, [{100, 100}, {101, 100}])

      assert :ok = Manager.tick(manager, 10_000)
      assert [%Cell{x: 101, y: 100}] = Storage.get_cells_by_group(sequence.group_id)
    end

    test "uses each claimed water cell once and expires when the sequence is empty" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            state: %{cell_attrs: %{{100, 100} => %{flags: [:consumable_water]}}}
          )
        )

      sequence =
        group(2,
          skill_name: :water_ball_sequence,
          visibility: :none,
          cells: [],
          next_tick_at: 10_000,
          state: %{water_ball_sequence: true, test_pid: self()}
        )

      assert {:ok, %Group{}} =
               Manager.register_water_ball_sequence(manager, sequence, [{100, 100}])

      [%Cell{cell_id: claimed_id}] = Storage.get_cells_by_group(2)
      assert %Cell{cell_id: ^claimed_id, group_id: 2} = Storage.get_cell(claimed_id)

      assert :ok = Manager.tick(manager, 10_000)
      assert_received :water_ball_hit
      assert nil == Storage.get_cell(claimed_id)

      assert :ok = Manager.tick(manager, 10_450)
      assert nil == Storage.get(2)
      refute_received :water_ball_hit
    end

    test "retains the claimed water charge when a blocked shot does not fire" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            state: %{cell_attrs: %{{100, 100} => %{flags: [:consumable_water]}}}
          )
        )

      sequence =
        group(2,
          skill_name: :blocked_water_ball,
          visibility: :none,
          cells: [],
          interval: 150,
          next_tick_at: 10_000,
          state: %{water_ball_sequence: true}
        )

      assert {:ok, %Group{}} =
               Manager.register_water_ball_sequence(manager, sequence, [{100, 100}])

      assert [%Cell{cell_id: claimed_id}] = Storage.get_cells_by_group(2)

      assert :ok = Manager.tick(manager, 10_000)

      assert [%Cell{cell_id: ^claimed_id}] = Storage.get_cells_by_group(2)
      assert %Group{next_tick_at: 10_150} = Storage.get(2)
    end

    test "concurrent casts cannot convert another Water Ball token into a source" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            state: %{cell_attrs: %{{100, 100} => %{flags: [:consumable_water]}}}
          )
        )

      results =
        [2, 3]
        |> Task.async_stream(fn group_id ->
          Manager.register_water_ball_sequence(
            manager,
            group(group_id,
              skill_name: :water_ball_sequence,
              visibility: :none,
              cells: [],
              state: %{water_ball_sequence: true}
            ),
            [{100, 100}]
          )
        end)
        |> Enum.map(fn {:ok, result} -> result end)

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, :no_water_source})) == 1
    end
  end

  describe "tick/1" do
    test "runs a ground callback with the origin stored on its group as an unflagged timer invocation" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            skill_name: :origin_unit,
            caster_type: :homunculus,
            caster_id: 1_500_001,
            next_tick_at: now,
            state: %{test_pid: self()}
          )
        )

      assert :ok = Manager.tick(manager)

      assert_receive {:ground_origin,
                      %{
                        skill: :origin_unit,
                        caster: {:homunculus, 1_500_001},
                        invocation: :direct,
                        autocast_flag?: false
                      }}
    end

    test "runs only due groups, re-arms their deadline, and uses the injected clock" do
      now = 10_000
      manager = start_manager(now)
      :ok = Manager.register(manager, group(1, next_tick_at: now - 10, interval: 450))
      :ok = Manager.register(manager, group(2, next_tick_at: now + 500))

      assert :ok = Manager.tick(manager)

      assert %Group{next_tick_at: 10_450, state: %{ticks: 1}} = Storage.get(1)
      assert %Group{next_tick_at: 10_500, state: %{}} = Storage.get(2)
    end

    test "an interval may drop some of its own cells and keeps running" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            cells: [{100, 100}, {101, 100}],
            next_tick_at: now,
            interval: 450,
            state: %{drop_cells: [{101, 100}]}
          )
        )

      assert :ok = Manager.tick(manager)

      assert %Group{cells: [{100, 100}], next_tick_at: 10_450, state: state} = Storage.get(1)
      refute Map.has_key?(state, :drop_cells)
      assert [] == Storage.get_groups_at_cell("prontera", 101, 100)
    end

    test "uses the reindexed deadline after an interval update" do
      now = 10_000
      manager = start_manager(now)
      :ok = Manager.register(manager, group(1, next_tick_at: now, interval: 450))

      assert :ok = Manager.tick(manager, now)
      assert :ok = Manager.tick(manager, now + 449)
      assert Storage.get(1).state[:ticks] == 1

      assert :ok = Manager.tick(manager, now + 450)
      assert Storage.get(1).state[:ticks] == 2
    end

    test "expires a due group at most once" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            next_tick_at: now - 10,
            expires_at: now - 10,
            state: %{expire_now: true, test_pid: self()}
          )
        )

      assert :ok = Manager.tick(manager)

      assert_received {:expired, 1}
      refute_received {:expired, 1}
      assert nil == Storage.get(1)
    end

    test "tears down a group when on_interval returns expire before its deadline" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            next_tick_at: now,
            expires_at: now + 5_000,
            state: %{expire_now: true, test_pid: self()}
          )
        )

      assert :ok = Manager.tick(manager)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
    end

    test "runs expiry cleanup for a group that is not due for an interval" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1,
            next_tick_at: now + 5_000,
            expires_at: now,
            state: %{test_pid: self()}
          )
        )

      assert :ok = Manager.tick(manager)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
    end

    test "cleans only a callback's group and logs its skill and group identity" do
      now = 10_000
      manager = start_manager(now)

      :ok =
        Manager.register(
          manager,
          group(1, skill_name: :failing_unit, next_tick_at: now)
        )

      :ok = Manager.register(manager, group(2, next_tick_at: now))

      log = capture_log(fn -> assert :ok = Manager.tick(manager) end)

      assert log =~ "failing_unit"
      assert log =~ "group_id=1"
      assert nil == Storage.get(1)
      assert %Group{state: %{ticks: 1}} = Storage.get(2)
    end

    test "rejects an updated group with a foreign id without overwriting that group" do
      now = 10_000
      manager = start_manager(now)
      other = group(2, next_tick_at: now + 5_000, state: %{untouched: true})

      :ok =
        Manager.register(
          manager,
          group(1,
            skill_name: :foreign_id_unit,
            next_tick_at: now,
            state: %{
              result: :ok,
              foreign_group_id: other.group_id,
              test_pid: self()
            }
          )
        )

      :ok = Manager.register(manager, other)

      log = capture_log(fn -> assert :ok = Manager.tick(manager) end)

      assert log =~ "foreign_id_unit"
      assert log =~ "group_id=1"
      assert_received {:expired, 1}
      assert nil == Storage.get(1)
      assert ^other = Storage.get(2)
      assert [] == Storage.get_due_groups(now)
      assert [%Group{group_id: 2}] = Storage.get_due_groups(now + 5_000)
    end

    test "rejects an expired group with a foreign id without deleting that group" do
      now = 10_000
      manager = start_manager(now)
      other = group(2, next_tick_at: now + 5_000, state: %{untouched: true})

      :ok =
        Manager.register(
          manager,
          group(1,
            skill_name: :foreign_id_unit,
            next_tick_at: now,
            state: %{
              result: :expire,
              foreign_group_id: other.group_id,
              test_pid: self()
            }
          )
        )

      :ok = Manager.register(manager, other)

      log = capture_log(fn -> assert :ok = Manager.tick(manager) end)

      assert log =~ "foreign_id_unit"
      assert log =~ "group_id=1"
      assert_received {:expired, 1}
      assert nil == Storage.get(1)
      assert ^other = Storage.get(2)
      assert [] == Storage.get_due_groups(now)
      assert [%Group{group_id: 2}] = Storage.get_due_groups(now + 5_000)
    end
  end

  describe "unit lifecycle events" do
    test "caster death ends only the caster's groups tied to it, and duplicate events stay idempotent" do
      now = 10_000
      manager = start_manager(now)

      affected =
        group(1,
          next_tick_at: now + 5_000,
          expires_at: now + 10_000,
          state: %{test_pid: self()},
          lifecycle_policy: %LifecyclePolicy{on_caster_death: :expire}
        )

      unrelated =
        group(2,
          caster_id: 2,
          next_tick_at: now + 50_000,
          expires_at: now + 100_000,
          state: %{untouched: true}
        )

      :ok = Manager.register(manager, affected)
      :ok = Manager.register(manager, unrelated)

      :ok = Lifecycle.publish_death(:player, 1, "prontera")
      assert :ok = Manager.tick(manager, now)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
      assert ^unrelated = Storage.get(2)

      :ok = Lifecycle.publish_death(:player, 1, "prontera")
      assert :ok = Manager.tick(manager, now + 10_000)
      refute_received {:expired, 1}
      assert ^unrelated = Storage.get(2)
    end

    test "a dead caster's groups go on acting until they expire" do
      now = 10_000

      manager =
        start_supervised!(
          {Manager, name: nil, clock: fn -> now end, schedule_tick: fn _pid, _interval -> :ok end}
        )

      dead_player = %{build(:player_state) | action_state: :dead}
      dead_mob = %{build(:mob_state, instance_id: 70) | is_dead: true, hp: 0}
      register = &UnitRegistry.register_unit(&1, &2, &3.__struct__, &3, self())
      :ok = register.(:player, dead_player.character_id, dead_player)
      :ok = register.(:mob, 70, dead_mob)

      group = fn id, type, caster_id ->
        group(id,
          caster_type: type,
          caster_id: caster_id,
          map_name: "prontera",
          next_tick_at: now,
          expires_at: now + 10_000,
          state: %{test_pid: self()}
        )
      end

      :ok = Manager.register(manager, group.(1, :player, dead_player.character_id))
      :ok = Manager.register(manager, group.(2, :mob, 70))
      :ok = Lifecycle.publish_death(:player, dead_player.character_id, "prontera")
      :ok = Lifecycle.publish_death(:mob, 70, "prontera")
      assert :ok = Manager.tick(manager, now)

      # The monster's session is gone before its field is.
      :ok = UnitRegistry.unregister_unit(:mob, 70)
      assert :ok = Manager.tick(manager, now + 9_999)
      assert %Group{} = Storage.get(1)
      assert %Group{} = Storage.get(2)
      refute_received {:expired, _group_id}

      assert :ok = Manager.tick(manager, now + 10_000)
      assert_received {:expired, 1}
      assert_received {:expired, 2}
    end

    test "a monster no spawn placed takes its groups with it" do
      now = 10_000
      manager = start_manager(now)
      summoned = build(:mob_state, instance_id: 71)
      summoned = put_in(summoned.spawn_ref.summoned, true)
      :ok = UnitRegistry.register_unit(:mob, 71, summoned.__struct__, summoned, self())

      :ok =
        Manager.register(
          manager,
          group(1, caster_type: :mob, caster_id: 71, state: %{test_pid: self()})
        )

      :ok = Lifecycle.publish_death(:mob, 71, "prontera")
      assert :ok = Manager.tick(manager, now)

      assert_received {:expired, 1}
    end

    test "map loss expires groups only on the old map" do
      now = 10_000

      manager = start_manager(now)
      old_map = group(1, next_tick_at: now + 5_000, state: %{test_pid: self()})
      new_map = group(2, map_name: "geffen", next_tick_at: now + 5_000)

      Enum.each([old_map, new_map], &Manager.register(manager, &1))

      :ok = Lifecycle.publish_transition(:player, 1, "prontera", "geffen")
      assert :ok = Manager.tick(manager, now)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
      assert ^new_map = Storage.get(2)
    end

    test "target disappearance expires only groups in the target index" do
      now = 10_000
      manager = start_manager(now)

      affected =
        group(1,
          target_type: :mob,
          target_id: 99,
          next_tick_at: now + 5_000,
          state: %{test_pid: self()},
          lifecycle_policy: %LifecyclePolicy{on_target_loss: :expire}
        )

      unrelated =
        group(2,
          target_type: :mob,
          target_id: 100,
          next_tick_at: now + 5_000,
          state: %{untouched: true},
          lifecycle_policy: %LifecyclePolicy{on_target_loss: :expire}
        )

      :ok = Manager.register(manager, affected)
      :ok = Manager.register(manager, unrelated)

      :ok = Lifecycle.publish_departure(:mob, 99, "prontera", :termination)
      assert :ok = Manager.tick(manager, now)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
      assert ^unrelated = Storage.get(2)
    end

    test "tick revalidation applies loss policy when a lifecycle event was missed" do
      now = 10_000

      manager =
        start_supervised!(
          {Manager, name: nil, clock: fn -> now end, schedule_tick: fn _pid, _interval -> :ok end}
        )

      :ok =
        Manager.register(
          manager,
          group(1,
            next_tick_at: now,
            state: %{test_pid: self()},
            lifecycle_policy: %LifecyclePolicy{on_caster_loss: :expire}
          )
        )

      assert :ok = Manager.tick(manager, now)

      assert_received {:expired, 1}
      assert nil == Storage.get(1)
    end
  end

  test "a redirected caster's field keeps its due tick until the caster is known to be gone" do
    now = 10_000
    manager = start_manager(now)
    caster = System.unique_integer([:positive])
    session = {:player_session, caster}
    {:ok, _owner} = Registry.register(Aesir.ZoneServer.ProcessRegistry, session, nil)

    {ended, ref} = spawn_monitor(fn -> :ok end)
    assert_receive {:DOWN, ^ref, :process, ^ended, _reason}
    peer = "gone@127.0.0.1"
    unreachable = :erlang.binary_to_term(<<131, 88, 119, byte_size(peer), peer::binary, 9::96>>)

    [arriving, unknown] =
      for {id, source} <- [{1, ended}, {2, unreachable}] do
        :ok =
          Manager.register(
            manager,
            group(id,
              caster_id: caster,
              redirect_pid: source,
              next_tick_at: now,
              lifecycle_policy: %LifecyclePolicy{on_caster_loss: :expire}
            )
          )

        Storage.get(id)
      end

    :ok = Manager.tick(manager, now)
    assert Storage.get(1) == arriving
    assert Storage.get(2) == unknown

    :ok = Registry.unregister(Aesir.ZoneServer.ProcessRegistry, session)
    :ok = Manager.tick(manager, now)
    assert Storage.get(1) == nil
    assert Storage.get(2) == unknown
  end

  test "clear_map/1 destroys every group on the map and leaves other maps" do
    manager = start_manager(10_000)

    assert :ok = Manager.register(manager, trap_group(1, map_name: "prontera"))
    assert :ok = Manager.register(manager, trap_group(2, map_name: "izlude"))

    assert :ok = Manager.clear_map(manager, "prontera")

    assert Storage.get(1) == nil
    assert %Group{group_id: 2} = Storage.get(2)

    assert Storage.get_groups_at_cell("prontera", 100, 100) == []
    assert [%Group{group_id: 2}] = Storage.get_groups_at_cell("izlude", 100, 100)
  end

  test "serializes a concurrent touch before a queued tick and keeps every index consistent" do
    now = 10_000
    manager = start_manager(now)

    :ok =
      Manager.register(
        manager,
        group(1,
          skill_name: :serialized_unit,
          next_tick_at: now,
          expires_at: 20_000,
          state: %{test_pid: self()}
        )
      )

    touch = Task.async(fn -> Manager.trigger(manager, 1, {:player, 99}, :on_touch) end)
    assert_receive {:touch_started, ^manager}

    tick = Task.async(fn -> Manager.tick(manager) end)
    send(manager, :release_touch)

    assert :ok = Task.await(touch)
    assert :ok = Task.await(tick)

    assert %Group{
             caster_type: :player,
             caster_id: 22,
             target_type: :player,
             target_id: 99,
             map_name: "geffen",
             cells: [{20, 20}],
             next_tick_at: 10_450,
             expires_at: 30_000,
             state: %{ticked_after_touch: true}
           } = Storage.get(1)

    assert [] == Storage.get_groups_at_cell("prontera", 100, 100)
    assert [] == Storage.get_groups_by_caster(:player, 1)
    assert [] == Storage.get_expired_groups(20_000)
    assert [%Group{group_id: 1}] = Storage.get_groups_at_cell("geffen", 20, 20)
    assert [%Group{group_id: 1}] = Storage.get_groups_by_caster(:player, 22)
    assert [%Group{group_id: 1}] = Storage.get_groups_by_target(:player, 99)
    assert [%Group{group_id: 1}] = Storage.get_due_groups(10_450)
    assert [%Group{group_id: 1}] = Storage.get_expired_groups(30_000)
  end

  test "serializes concurrent delete and late update without resurrecting any index" do
    manager = start_manager(10_000)

    :ok =
      Manager.register(
        manager,
        group(1, target_type: :mob, target_id: 33, next_tick_at: 20_000, expires_at: 30_000)
      )

    delete = Task.async(fn -> Manager.destroy(manager, 1) end)
    update = Task.async(fn -> Manager.update_state(manager, 1, %{late: true}) end)

    assert :ok = Task.await(delete)
    assert :ok = Task.await(update)
    assert nil == Storage.get(1)

    for table <- [
          :skill_unit_coordinate_index,
          :skill_unit_due_index,
          :skill_unit_expiry_index,
          :skill_unit_caster_index,
          :skill_unit_target_index
        ] do
      assert [] == :ets.tab2list(EtsTable.table_for(table))
    end
  end

  test "materializes visible groups and excludes invisible groups from the range index" do
    manager = start_manager(10_000)
    visible = group(1, visibility: :public, cells: [{100, 100}], created_at: 10_000)
    later_visible = group(3, visibility: :public, cells: [{100, 100}], created_at: 10_000)
    invisible = group(2, visibility: :none, cells: [{100, 100}])
    Enum.each([later_visible, visible, invisible], &Manager.register(manager, &1))

    assert [%Group{group_id: 1}, %Group{group_id: 3}] =
             Storage.get_visible_groups_in_range("prontera", 100, 100, 0)
  end

  test "publishes observer-specific snapshots and visibility transitions with current cells" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    manager = start_manager(10_000)

    :ok =
      Manager.register(
        manager,
        group(1,
          visibility: :public,
          cells: [{100, 100}, {101, 100}],
          created_at: 10_000,
          state: %{cell_attrs: %{{100, 100} => %{hp: 60, max_hp: 100}}}
        )
      )

    :ok = Manager.register(manager, group(2, visibility: :none, cells: [{100, 100}]))
    [damaged | _] = Storage.get_cells_by_group(1)

    assert MapSet.new([1]) == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 1)

    assert_receive {99,
                    %Aesir.Net.SkillUnitSnapshot{
                      groups: [%{group_id: 1, cells: cells}]
                    }}

    assert Enum.find(cells, &(&1.cell_id == damaged.cell_id)).hp == 60

    assert MapSet.new() == Manager.sync_view(manager, 99, [], [1])

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      reason: :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW
                    }}

    assert MapSet.new([1]) == Manager.sync_view(manager, 99, [1], [])
    assert_receive {99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1, cells: cells}}}
    assert Enum.find(cells, &(&1.cell_id == damaged.cell_id)).hp == 60

    assert MapSet.new() == Manager.sync_view(manager, 99, [], [1])

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      cell_ids: cell_ids,
                      reason: :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW
                    }}

    assert Enum.sort(cell_ids) == Enum.sort(Enum.map(cells, & &1.cell_id))

    assert MapSet.new() == Manager.sync_view(manager, 99, [999], [])
  end

  test "keeps a registered corpse as an observer while excluding it from field support" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    :ok = SpatialIndex.add_unit(:player, 43, 100, 100, "prontera")

    :ok =
      UnitRegistry.register_unit(
        :player,
        43,
        PlayerState,
        %PlayerState{character_id: 43, action_state: :dead, stats: %{current_state: %{hp: 0}}},
        self()
      )

    manager = start_manager(10_000)

    assert :ok =
             Manager.register(
               manager,
               group(1,
                 skill_name: :field_unit,
                 visibility: :public,
                 cells: [{100, 100}],
                 created_at: 10_000
               )
             )

    refute StatusStorage.has_status?(:player, 43, :sc_quagmire)
    assert MapSet.new([1]) == Manager.snapshot_for(manager, 43, "prontera", 100, 100, 0)
    assert_receive {43, %Aesir.Net.SkillUnitSnapshot{groups: [%{group_id: 1}]}}
  end

  test "syncs multiple visibility transitions once, in order, and idempotently" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    manager = start_manager(10_000)

    assert :ok = Manager.register(manager, group(1, visibility: :public, created_at: 10_000))
    assert :ok = Manager.register(manager, group(2, visibility: :public, created_at: 10_000))

    assert MapSet.new([1, 2]) == Manager.sync_view(manager, 99, [2, 1, 2], [])

    assert_receive {99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}
    assert_receive {99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 2}}}
    refute_receive {99, %Aesir.Net.SkillUnitSpawn{}}

    assert MapSet.new([1, 2]) == Manager.sync_view(manager, 99, [1, 2], [])
    refute_receive {99, %Aesir.Net.SkillUnitSpawn{}}

    assert MapSet.new() == Manager.sync_view(manager, 99, [2], [1, 1, 2])

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      reason: :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW
                    }}

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 2,
                      reason: :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW
                    }}

    assert :ok = Manager.destroy(manager, 1)
    assert :ok = Manager.destroy(manager, 2)
    refute_receive {99, %Aesir.Net.SkillUnitDespawn{}}
  end

  test "returns current visibility when an entered group expires before sync" do
    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, visibility: :public, created_at: 10_000))
    assert :ok = Manager.destroy(manager, 1)

    assert MapSet.new() == Manager.sync_view(manager, 99, [1], [])
  end

  test "despawns a destroyed multi-cell group for a movement-edge observer outside its center range" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    manager = start_manager(10_000)

    assert :ok =
             Manager.register(
               manager,
               group(1,
                 visibility: :public,
                 center: {100, 100},
                 cells: [{100, 100}, {115, 100}],
                 created_at: 10_000
               )
             )

    assert MapSet.new([1]) == Manager.sync_view(manager, 99, [1], [])
    assert_receive {99, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1}}}

    assert :ok = Manager.destroy(manager, 1)

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      reason: :SKILL_UNIT_DESPAWN_REASON_CANCELED
                    }}
  end

  test "despawns an early-torn-down public group through the area seam" do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:area, packet})
      :ok
    end)

    manager = start_manager(10_000)

    :ok = SpatialIndex.add_unit(:player, 42, 100, 100, "prontera")

    assert :ok =
             Manager.register(
               manager,
               group(1, visibility: :public, center: {100, 100}, created_at: 10_000)
             )

    assert MapSet.new() == Storage.get_observer_groups(42)

    assert :ok = Manager.destroy(manager, 1)

    assert_receive {:area,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      reason: :SKILL_UNIT_DESPAWN_REASON_CANCELED
                    }}
  end

  test "tears down post-registration cells and despawns every captured ID" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, visibility: :public, created_at: 10_000))
    [initial] = Storage.get_cells_by_group(1)

    post_registration = %Cell{
      cell_id: initial.cell_id + 1,
      group_id: 1,
      map_name: "prontera",
      x: 101,
      y: 100,
      flags: Cell.visible()
    }

    assert :ok = Storage.insert_cell(post_registration)
    assert MapSet.new([1]) == Manager.sync_view(manager, 99, [1], [])
    assert_receive {99, %Aesir.Net.SkillUnitSpawn{}}

    assert :ok = Manager.destroy(manager, 1)

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      cell_ids: cell_ids,
                      reason: :SKILL_UNIT_DESPAWN_REASON_CANCELED
                    }}

    assert Enum.sort(cell_ids) == Enum.sort([initial.cell_id, post_registration.cell_id])
    assert nil == Storage.get_cell(initial.cell_id)
    assert nil == Storage.get_cell(post_registration.cell_id)
  end

  test "despawns a group destroyed immediately after its map-load snapshot" do
    test_pid = self()

    stub(Broadcast, :to_player, fn observer_id, packet ->
      send(test_pid, {observer_id, packet})
    end)

    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, visibility: :public, created_at: 10_000))

    assert MapSet.new([1]) == Manager.snapshot_for(manager, 99, "prontera", 100, 100, 0)
    assert_receive {99, %Aesir.Net.SkillUnitSnapshot{groups: [%{group_id: 1}]}}

    assert :ok = Manager.destroy(manager, 1)

    assert_receive {99,
                    %Aesir.Net.SkillUnitDespawn{
                      group_id: 1,
                      reason: :SKILL_UNIT_DESPAWN_REASON_CANCELED
                    }}
  end

  test "leaves explicitly invisible group-only fields unmaterialized" do
    manager = start_manager(10_000)
    invisible = group(1, visibility: :none, cells: [{100, 100}], created_at: 10_000)

    assert :ok = Manager.register(manager, invisible)
    assert [] == Storage.get_cells_by_group(1)
    refute Map.has_key?(Storage.get(1), :cell_ids)
  end

  test "re-registering a visible group replaces every owned cell and index" do
    manager = start_manager(10_000)

    original =
      group(1,
        visibility: :public,
        cells: [{100, 100}, {101, 100}],
        created_at: 10_000
      )

    replacement =
      group(1,
        visibility: :public,
        cells: [{102, 100}],
        created_at: 10_000
      )

    assert :ok = Manager.register(manager, original)
    assert :ok = Manager.register(manager, replacement)

    assert [%Cell{x: 102, y: 100}] = Storage.get_cells_by_group(1)
  end

  test "deleting a cell runs on_out for the units standing on it" do
    manager = start_manager(10_000)
    SpatialIndex.add_player(501, 100, 100, "prontera")
    SpatialIndex.add_player(502, 101, 100, "prontera")

    assert :ok =
             Manager.register(
               manager,
               group(1,
                 handler: OutUnit,
                 cells: [{100, 100}, {101, 100}],
                 state: %{test_pid: self()}
               )
             )

    assert :ok = Manager.clear_area(manager, "prontera", [{101, 100}])
    assert_received {:out, 1, {:player, 502}}
    refute_received {:out, 1, {:player, 501}}

    assert :ok = Manager.destroy(manager, 1)
    assert_received {:out, 1, {:player, 501}}
    refute_received {:out, _, _}
  end

  test "a ground unit never acts on an invincible player stepping on, off or under it" do
    manager = start_manager(10_000)
    player = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}

    :ok =
      UnitRegistry.register_unit(:player, 504, PlayerState, %{
        player
        | character_id: 504,
          invincible_timer: make_ref()
      })

    :ok = UnitRegistry.register_unit(:player, 505, PlayerState, %{player | character_id: 505})
    SpatialIndex.add_player(504, 100, 100, "prontera")
    SpatialIndex.add_player(505, 100, 100, "prontera")

    assert :ok =
             Manager.register(
               manager,
               group(1, handler: TouchOutUnit, state: %{test_pid: self()})
             )

    for mover <- [{:player, 504}, {:player, 505}] do
      assert :ok = Manager.trigger(manager, 1, mover, :on_touch)

      assert :ok =
               Manager.step(manager, mover, {"prontera", 100, 100}, {"prontera", 105, 105})
    end

    assert :ok = Manager.destroy(manager, 1)

    assert_received {:touch, 1, {:player, 505}}
    assert_received {:out, 1, {:player, 505}}
    assert_received {:out, 1, {:player, 505}}
    refute_received {_event, 1, {:player, 504}}
  end

  test "a Safety Wall broken by its last hit runs on_out for every unit on it" do
    manager = start_manager(10_000)
    SpatialIndex.add_player(503, 100, 100, "prontera")

    wall =
      group(1,
        skill_id: 12,
        skill_name: :mg_safetywall,
        handler: OutUnit,
        state: %{hits_remaining: 1, shield_hp: nil, test_pid: self()}
      )

    assert :ok = Manager.register(manager, wall)
    assert {:block, :remove} = Manager.absorb_safetywall_hit(manager, 1, 100)
    assert_received {:out, 1, {:player, 503}}
  end

  test "death and departure clear a unit's Storm Gust counter while a warp keeps it" do
    manager = start_manager(10_000)
    StatusStorage.increment_storm_gust_counter(:mob, 77)
    StatusStorage.increment_storm_gust_counter(:player, 78)
    StatusStorage.increment_storm_gust_counter(:player, 79)

    assert :ok = Lifecycle.publish_death(:mob, 77, "prontera")
    assert :ok = Lifecycle.publish_departure(:player, 78, "prontera", :disconnect)
    assert :ok = Lifecycle.publish_transition(:player, 79, "prontera", "geffen")
    assert :ok = Manager.tick(manager, 10_000)

    assert StatusStorage.storm_gust_counter(:mob, 77) == 0
    assert StatusStorage.storm_gust_counter(:player, 78) == 0
    assert StatusStorage.storm_gust_counter(:player, 79) == 1
  end

  test "async destruction cleans up once and ignores an unknown group" do
    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, state: %{test_pid: self()}))

    assert :ok = Manager.destroy_async(manager, 1)
    assert_eventually(fn -> Storage.get(1) == nil end)
    assert_received {:expired, 1}

    assert :ok = Manager.destroy_async(manager, 1)
    assert :ok = Manager.destroy_async(manager, 999)
    assert :ok = Manager.tick(manager, 10_000)
    refute_received {:expired, 1}
  end

  test "natural field expiry ends the status of every occupant" do
    player = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}

    mob =
      %MobState{
        instance_id: 22,
        mob_id: 1,
        mob_data: Aesir.TestMob.definition(),
        spawn_ref: nil,
        x: 100,
        y: 100,
        map_name: "prontera",
        hp: 100,
        sp: 10,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 10)

    :ok = UnitRegistry.register_unit(:player, 21, PlayerState, player)
    :ok = UnitRegistry.register_unit(:mob, 22, MobState, mob)
    :ok = SpatialIndex.add_unit(:player, 21, 100, 100, "prontera")
    :ok = SpatialIndex.add_unit(:mob, 22, 100, 100, "prontera")

    stub(Interpreter, :apply_status, fn type, id, status, params ->
      StatusStorage.apply_status(type, id, status, params)
    end)

    stub(Interpreter, :remove_status, fn type, id, status ->
      StatusStorage.remove_status(type, id, status)
    end)

    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, handler: LingerField, expires_at: 11_000))
    assert StatusStorage.has_status?(:player, 21, :sc_quagmire)
    assert StatusStorage.has_status?(:mob, 22, :sc_quagmire)

    assert :ok = Manager.tick(manager, 11_000)
    assert Storage.get(1) == nil
    refute StatusStorage.has_status?(:player, 21, :sc_quagmire)
    refute StatusStorage.has_status?(:mob, 22, :sc_quagmire)
  end

  test "stepping off a field ends the status" do
    player = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}
    :ok = UnitRegistry.register_unit(:player, 21, PlayerState, player)
    :ok = SpatialIndex.add_unit(:player, 21, 100, 100, "prontera")

    stub(Interpreter, :apply_status, fn type, id, status, params ->
      StatusStorage.apply_status(type, id, status, params)
    end)

    stub(Interpreter, :remove_status, fn type, id, status ->
      StatusStorage.remove_status(type, id, status)
    end)

    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(1, handler: LingerField))
    assert StatusStorage.has_status?(:player, 21, :sc_quagmire)

    :ok = SpatialIndex.remove_unit(:player, 21)
    :ok = SpatialIndex.add_unit(:player, 21, 105, 105, "prontera")

    assert :ok =
             Manager.step(manager, {:player, 21}, {"prontera", 100, 100}, {"prontera", 105, 105})

    refute StatusStorage.has_status?(:player, 21, :sc_quagmire)
  end

  test "a hidden occupant gains a field status only from a TargetHidden skill, and keeps one it holds" do
    player = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}

    for id <- [21, 22] do
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, player)
      :ok = SpatialIndex.add_unit(:player, id, 100, 100, "prontera")
    end

    :ok = StatusStorage.apply_status(:player, 22, :sc_hiding)

    stub(Interpreter, :apply_status, fn type, id, status, params ->
      StatusStorage.apply_status(type, id, status, params)
    end)

    manager = start_manager(10_000)

    assert :ok = Manager.register(manager, group(1, handler: FieldUnit, skill_id: 285))
    assert StatusStorage.has_status?(:player, 21, :sc_quagmire)
    refute StatusStorage.has_status?(:player, 22, :sc_quagmire)

    :ok = StatusStorage.apply_status(:player, 21, :sc_hiding)
    assert :ok = Manager.trigger(manager, 1, {:player, 21}, :on_touch)
    assert StatusStorage.has_status?(:player, 21, :sc_quagmire)

    assert :ok = Manager.register(manager, group(2, handler: FieldUnit, skill_id: 92))
    assert StatusStorage.has_status?(:player, 22, :sc_quagmire)
  end

  test "a field without an occupant status does not grant one on touch" do
    manager = start_manager(10_000)
    assert :ok = Manager.register(manager, group(2, handler: EmptyField))
    assert :ok = Manager.trigger(manager, 2, {:player, 21}, :on_touch)
    refute StatusStorage.has_status?(:player, 21, :sc_quagmire)
  end

  test "re-registering a group ends the field status of the replaced group's occupants" do
    player = %PlayerState{action_state: :idle, stats: %{current_state: %{hp: 100}}}
    :ok = UnitRegistry.register_unit(:player, 99, PlayerState, player)
    :ok = SpatialIndex.add_unit(:player, 99, 100, 100, "prontera")

    stub(Interpreter, :apply_status, fn type, id, status, params ->
      StatusStorage.apply_status(type, id, status, params)
    end)

    stub(Interpreter, :remove_status, fn type, id, status ->
      StatusStorage.remove_status(type, id, status)
    end)

    manager = start_manager(10_000)
    original = group(1, handler: FieldUnit, visibility: :none, cells: [{100, 100}])
    replacement = group(1, handler: FieldUnit, visibility: :none, cells: [{101, 100}])

    assert :ok = Manager.register(manager, original)
    assert StatusStorage.has_status?(:player, 99, :sc_quagmire)
    assert :ok = Manager.register(manager, replacement)
    refute StatusStorage.has_status?(:player, 99, :sc_quagmire)
  end

  test "commits, removes, and reconciles terrain contributions owned by groups" do
    manager = start_unmanaged_manager(10_000)
    :ok = MapCell.put("prontera", 102, 100, :other_owner, 1, blocks_movement: true)

    :ok =
      Manager.register(
        manager,
        group(1,
          visibility: :public,
          cells: [{100, 100}],
          state: %{cell_attrs: %{{100, 100} => %{flags: [:blocks_movement, :blocks_projectiles]}}}
        )
      )

    refute MapCell.traversable?("prontera", 100, 100)
    assert MapCell.blocks_projectiles?("prontera", 100, 100)

    assert :ok = Manager.destroy(manager, 1)
    assert MapCell.traversable?("prontera", 100, 100)
    refute MapCell.blocks_projectiles?("prontera", 100, 100)

    :ok =
      Manager.register(
        manager,
        group(2,
          visibility: :public,
          cells: [{101, 100}],
          state: %{cell_attrs: %{{101, 100} => %{flags: [:consumable_water]}}}
        )
      )

    :ok = MapCell.put("prontera", 103, 100, :skill_unit, 999, blocks_movement: true)
    assert :ok = GenServer.stop(manager)

    [water] = Storage.get_cells_by_group(2)
    water_id = water.cell_id

    assert %MapCell.WaterSource{origin: :skill_unit, cell_id: ^water_id} =
             MapCell.water_source("prontera", 101, 100)

    restarted_manager = start_unmanaged_manager(10_000)

    assert %MapCell.WaterSource{origin: :skill_unit, cell_id: ^water_id} =
             MapCell.water_source("prontera", 101, 100)

    refute MapCell.traversable?("prontera", 102, 100)
    assert MapCell.traversable?("prontera", 103, 100)

    assert :ok = Manager.destroy(restarted_manager, 2)
    assert MapCell.water_source("prontera", 101, 100) == nil
    refute MapCell.traversable?("prontera", 102, 100)
  end

  test "an icewall cell marks its map cell as icewall until it is removed" do
    manager = start_unmanaged_manager(10_000)

    :ok =
      Manager.register(
        manager,
        group(1,
          visibility: :public,
          cells: [{100, 100}],
          state: %{cell_attrs: %{{100, 100} => %{flags: [:blocks_movement, :icewall]}}}
        )
      )

    assert MapCell.icewall?("prontera", 100, 100)
    refute MapCell.traversable?("prontera", 100, 100)

    assert :ok = Manager.destroy(manager, 1)
    refute MapCell.icewall?("prontera", 100, 100)
  end

  test "logs and survives an unknown cast" do
    manager = start_manager(10_000)

    log =
      capture_log(fn ->
        GenServer.cast(manager, :unexpected)
        assert :ok = Manager.tick(manager)
      end)

    assert Process.alive?(manager)
    assert log =~ "Ignoring unknown skill-unit manager cast: :unexpected"
  end

  describe "remove_cells/3" do
    test "despawns only the removed coordinates and keeps the surviving cells live" do
      test_pid = self()

      stub(SpatialIndex, :get_players_in_range, fn _map_name, _x, _y, _range -> [42] end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        send(test_pid, {:in_range, packet})
      end)

      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, visibility: :public, cells: [{100, 100}, {101, 100}], next_tick_at: 10_000)
        )

      removed = Enum.find(Storage.get_cells_by_group(1), &(&1.x == 101))

      assert :ok = Manager.remove_cells(manager, 1, [{101, 100}])

      assert_receive {:in_range,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        cell_ids: cell_ids,
                        reason: :SKILL_UNIT_DESPAWN_REASON_DESTROYED
                      }}

      assert cell_ids == [removed.cell_id]

      assert %Group{cells: [{100, 100}]} = Storage.get(1)
      assert [%Cell{x: 100}] = Storage.get_cells_by_group(1)
      assert [] == Storage.get_groups_at_cell("prontera", 101, 100)
      assert [%Group{group_id: 1}] = Storage.get_groups_at_cell("prontera", 100, 100)

      assert :ok = Manager.remove_cells(manager, 1, [{101, 100}])
      refute_received {:in_range, %Aesir.Net.SkillUnitDespawn{}}
      assert %Group{cells: [{100, 100}]} = Storage.get(1)

      assert :ok = Manager.tick(manager, 10_000)
      assert %Group{state: %{ticks: 1}} = Storage.get(1)
    end

    test "expires the group through the cleanup path when its last cell goes" do
      test_pid = self()

      stub(Broadcast, :to_player, fn observer_id, packet ->
        send(test_pid, {observer_id, packet})
      end)

      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, visibility: :public, cells: [{100, 100}], state: %{test_pid: test_pid})
        )

      :ok = Storage.add_observer_group(99, 1)
      [cell] = Storage.get_cells_by_group(1)

      assert :ok = Manager.remove_cells(manager, 1, [{100, 100}])

      assert_received {:expired, 1}

      assert_received {99,
                       %Aesir.Net.SkillUnitDespawn{
                         group_id: 1,
                         cell_ids: [cell_id],
                         reason: :SKILL_UNIT_DESPAWN_REASON_DESTROYED
                       }}

      assert cell_id == cell.cell_id
      assert nil == Storage.get(1)
      assert [] == Storage.get_cells_by_group(1)
      assert [] == Storage.get_groups_at_cell("prontera", 100, 100)
    end

    test "ends the field status for occupants of removed cells only" do
      stub(Interpreter, :apply_status, fn type, id, status, params ->
        StatusStorage.apply_status(type, id, status, params)
      end)

      stub(Interpreter, :remove_status, fn type, id, status ->
        StatusStorage.remove_status(type, id, status)
      end)

      manager = start_manager(10_000)

      :ok = SpatialIndex.add_unit(:player, 42, 100, 100, "prontera")
      :ok = SpatialIndex.add_unit(:player, 43, 101, 100, "prontera")

      :ok =
        UnitRegistry.register_unit(
          :player,
          42,
          PlayerState,
          %PlayerState{
            character_id: 42,
            action_state: :idle,
            stats: %{current_state: %{hp: 100}}
          },
          self()
        )

      :ok =
        UnitRegistry.register_unit(
          :player,
          43,
          PlayerState,
          %PlayerState{character_id: 43, action_state: :dead, stats: %{current_state: %{hp: 0}}},
          self()
        )

      :ok =
        Manager.register(
          manager,
          group(1, skill_name: :field_unit, cells: [{100, 100}, {101, 100}])
        )

      assert StatusStorage.has_status?(:player, 42, :sc_quagmire)
      refute StatusStorage.has_status?(:player, 43, :sc_quagmire)

      assert :ok = Manager.remove_cells(manager, 1, [{101, 100}])

      assert StatusStorage.has_status?(:player, 42, :sc_quagmire)
    end

    test "ignores coordinates the group does not own and leaves the group untouched" do
      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map_name, _x, _y, _range, packet ->
        send(test_pid, {:in_range, packet})
      end)

      manager = start_manager(10_000)
      :ok = Manager.register(manager, group(1, visibility: :public, cells: [{100, 100}]))
      cells = Storage.get_cells_by_group(1)

      assert :ok = Manager.remove_cells(manager, 1, [{101, 100}])
      assert :ok = Manager.remove_cells(manager, 1, [])
      assert :ok = Manager.remove_cells(manager, 404, [{100, 100}])

      refute_received {:in_range, %Aesir.Net.SkillUnitDespawn{}}
      assert %Group{cells: [{100, 100}]} = Storage.get(1)
      assert cells == Storage.get_cells_by_group(1)
      assert [%Group{group_id: 1}] = Storage.get_groups_at_cell("prontera", 100, 100)
    end
  end

  describe "clear_area/3" do
    @area for x <- 100..102, y <- 99..101, do: {x, y}

    test "removes Land Protector and trap cells inside the area, destroying groups left empty" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, cells: [{99, 100}, {100, 100}], state: %{land_protector: true})
        )

      :ok = Manager.register(manager, trap_group(2, cells: [{102, 100}], center: {102, 100}))
      :ok = Manager.register(manager, group(3, cells: [{110, 100}], center: {110, 100}))
      :ok = Manager.register(manager, group(4, map_name: "geffen", cells: [{101, 100}]))

      assert :ok = Manager.clear_area(manager, "prontera", @area)

      assert %Group{cells: [{99, 100}]} = Storage.get(1)
      assert nil == Storage.get(2)
      assert %Group{cells: [{110, 100}]} = Storage.get(3)
      assert %Group{cells: [{101, 100}]} = Storage.get(4)
    end

    test "destroys a caster-following group only when its centre lies inside the area" do
      manager = start_manager(10_000)
      follows = %{follows_caster: true}

      :ok =
        Manager.register(
          manager,
          group(1,
            center: {98, 100},
            cells: [{97, 100}, {98, 100}, {99, 100}, {100, 100}],
            state: follows
          )
        )

      :ok =
        Manager.register(
          manager,
          group(2, center: {101, 101}, cells: [{101, 101}, {104, 101}], state: follows)
        )

      assert :ok = Manager.clear_area(manager, "prontera", @area)

      assert %Group{cells: [{97, 100}, {98, 100}, {99, 100}, {100, 100}]} = Storage.get(1)
      assert nil == Storage.get(2)
    end

    test "removes a Pneuma whole only when its centre cell lies inside the area" do
      manager = start_manager(10_000)

      pneuma = fn id, {cx, cy} ->
        cells = for dx <- -1..1, dy <- -1..1, do: {cx + dx, cy + dy}
        group(id, skill_id: 25, skill_name: :fake_unit, center: {cx, cy}, cells: cells)
      end

      :ok = Manager.register(manager, pneuma.(1, {103, 100}))
      :ok = Manager.register(manager, pneuma.(2, {101, 104}))

      assert :ok = Manager.clear_area(manager, "prontera", @area ++ [{101, 104}])

      assert %Group{cells: cells} = Storage.get(1)
      assert length(cells) == 9
      assert nil == Storage.get(2)
    end

    test "an empty area is a no-op" do
      manager = start_manager(10_000)
      :ok = Manager.register(manager, group(1, cells: [{100, 100}]))

      assert :ok = Manager.clear_area(manager, "prontera", [])
      assert %Group{cells: [{100, 100}]} = Storage.get(1)
    end
  end

  describe "follow_caster/4" do
    test "shifts the footprint, moves field support and publishes the move by observer" do
      test_pid = self()

      stub(Interpreter, :apply_status, fn type, id, status, params ->
        StatusStorage.apply_status(type, id, status, params)
      end)

      stub(Interpreter, :remove_status, fn type, id, status ->
        StatusStorage.remove_status(type, id, status)
      end)

      stub(SpatialIndex, :get_players_in_range, fn _map_name, _x, _y, _range -> [43, 99] end)
      stub(Broadcast, :to_in_range, fn _map_name, _x, _y, _range, _packet -> :ok end)
      stub(Broadcast, :to_player, fn player_id, packet -> send(test_pid, {player_id, packet}) end)

      manager = start_manager(10_000)

      for {id, x} <- [{42, 100}, {43, 102}] do
        :ok = SpatialIndex.add_unit(:player, id, x, 100, "prontera")

        living = %PlayerState{
          character_id: id,
          action_state: :idle,
          stats: %{current_state: %{hp: 100}}
        }

        :ok = UnitRegistry.register_unit(:player, id, PlayerState, living, test_pid)
      end

      :ok =
        Manager.register(
          manager,
          group(1,
            skill_name: :field_unit,
            visibility: :public,
            cells: [{100, 100}, {101, 100}],
            state: %{follows_caster: true}
          )
        )

      :ok = Storage.add_observer_group(98, 1)
      :ok = Storage.add_observer_group(99, 1)
      ids_by_x = Map.new(Storage.get_cells_by_group(1), &{&1.x, &1.cell_id})
      ids = ids_by_x |> Map.values() |> Enum.sort()
      assert StatusStorage.has_status?(:player, 42, :sc_quagmire)
      refute StatusStorage.has_status?(:player, 43, :sc_quagmire)

      :ok = Manager.follow_caster(manager, 1, "prontera", {101, 100})
      _ = :sys.get_state(manager)

      assert %Group{center: {101, 100}, origin: {101, 100}, cells: [{101, 100}, {102, 100}]} =
               Storage.get(1)

      assert %{ids_by_x[100] => {101, 100}, ids_by_x[101] => {102, 100}} ==
               Map.new(Storage.get_cells_by_group(1), &{&1.cell_id, {&1.x, &1.y}})

      assert [] == Storage.get_groups_at_cell("prontera", 100, 100)
      assert [%Group{group_id: 1}] = Storage.get_groups_at_cell("prontera", 102, 100)
      refute StatusStorage.has_status?(:player, 42, :sc_quagmire)
      assert StatusStorage.has_status?(:player, 43, :sc_quagmire)

      assert_receive {43, %Aesir.Net.SkillUnitSpawn{group: %{group_id: 1, center_x: 101}}}

      assert_receive {99,
                      %Aesir.Net.SkillUnitMove{
                        group_id: 1,
                        center_x: 101,
                        center_y: 100,
                        cells: moved_cells
                      }}

      assert ids == Enum.map(moved_cells, & &1.cell_id)
      assert [101, 102] == Enum.map(moved_cells, & &1.x)

      assert_receive {98,
                      %Aesir.Net.SkillUnitDespawn{
                        group_id: 1,
                        cell_ids: ^ids,
                        reason: :SKILL_UNIT_DESPAWN_REASON_LEFT_VIEW
                      }}

      refute_received {99, %Aesir.Net.SkillUnitSpawn{}}
      refute_received {43, %Aesir.Net.SkillUnitMove{}}

      for observer <- [43, 99],
          do: assert(MapSet.new([1]) == Storage.get_observer_groups(observer))

      assert MapSet.new() == Storage.get_observer_groups(98)
    end

    test "a cell moved into another block becomes its newest unit; one moved within keeps its place" do
      manager = start_manager(10_000)
      follower = [skill_name: :field_unit, visibility: :none, state: %{follows_caster: true}]

      :ok =
        Manager.register(manager, group(1, [center: {97, 100}, cells: [{97, 100}]] ++ follower))

      :ok =
        Manager.register(manager, group(3, [center: {95, 100}, cells: [{95, 100}]] ++ follower))

      :ok =
        Manager.register(
          manager,
          group(2, skill_name: :field_unit, visibility: :none, cells: [{96, 100}, {98, 100}])
        )

      :ok = Manager.follow_caster(manager, 1, "prontera", {98, 100})
      :ok = Manager.follow_caster(manager, 3, "prontera", {96, 100})
      _ = :sys.get_state(manager)

      assert [2, 1] == Enum.map(Storage.get_groups_at_cell("prontera", 98, 100), & &1.group_id)
      assert [3, 2] == Enum.map(Storage.get_groups_at_cell("prontera", 96, 100), & &1.group_id)
    end

    test "ignores stale requests" do
      manager = start_manager(10_000)
      :ok = Manager.register(manager, group(1, visibility: :public, cells: [{100, 100}]))
      cells = Storage.get_cells_by_group(1)

      :ok = Manager.follow_caster(manager, 1, "prontera", {100, 100})
      :ok = Manager.follow_caster(manager, 1, "geffen", {101, 100})
      :ok = Manager.follow_caster(manager, 404, "prontera", {101, 100})
      _ = :sys.get_state(manager)

      assert %Group{center: {100, 100}, cells: [{100, 100}]} = Storage.get(1)
      assert cells == Storage.get_cells_by_group(1)
    end
  end

  describe "land protector" do
    test "placement destroys overlapping foreign cells per cell, not per group" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(manager, group(1, visibility: :public, cells: [{100, 100}, {101, 100}]))

      :ok =
        Manager.register(
          manager,
          group(2,
            visibility: :public,
            cells: [{101, 100}, {102, 100}],
            state: %{land_protector: true}
          )
        )

      assert %Group{cells: [{100, 100}]} = Storage.get(1)
      assert [%Cell{x: 100}] = Storage.get_cells_by_group(1)
      assert Enum.sort(Storage.get(2).cells) == [{101, 100}, {102, 100}]
      assert [%Group{group_id: 2}] = Storage.get_groups_at_cell("prontera", 101, 100)
    end

    test "land protector on land protector destroys both overlapping cells" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 100}, {101, 100}],
            state: %{land_protector: true}
          )
        )

      :ok =
        Manager.register(
          manager,
          group(2,
            visibility: :public,
            cells: [{101, 100}, {102, 100}],
            state: %{land_protector: true}
          )
        )

      assert %Group{cells: [{100, 100}]} = Storage.get(1)
      assert %Group{cells: [{102, 100}]} = Storage.get(2)
      assert [] == Storage.get_groups_at_cell("prontera", 101, 100)
    end

    test "a fully overlapping land protector destroys the old one and fails placement" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, visibility: :public, cells: [{100, 100}], state: %{land_protector: true})
        )

      assert {:error, :land_protector} =
               Manager.register(
                 manager,
                 group(2,
                   visibility: :public,
                   cells: [{100, 100}],
                   state: %{land_protector: true}
                 )
               )

      assert nil == Storage.get(1)
      assert nil == Storage.get(2)
      assert [] == Storage.get_groups_at_cell("prontera", 100, 100)
    end

    test "drops a later placement's candidate cells that fall on a land protector" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, visibility: :public, cells: [{100, 100}], state: %{land_protector: true})
        )

      :ok =
        Manager.register(manager, group(2, visibility: :public, cells: [{100, 100}, {101, 100}]))

      assert %Group{cells: [{101, 100}]} = Storage.get(2)
      assert [%Cell{x: 101}] = Storage.get_cells_by_group(2)
      assert [%Group{group_id: 1}] = Storage.get_groups_at_cell("prontera", 100, 100)
    end

    test "fails a later placement whose footprint falls entirely on a land protector" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 100}, {101, 100}],
            state: %{land_protector: true}
          )
        )

      assert {:error, :land_protector} =
               Manager.register(
                 manager,
                 group(2, visibility: :public, cells: [{100, 100}, {101, 100}])
               )

      assert nil == Storage.get(2)
      assert Enum.sort(Storage.get(1).cells) == [{100, 100}, {101, 100}]
    end

    test "leaves ignore-flagged groups alone in both directions" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1,
            visibility: :public,
            cells: [{100, 100}],
            state: %{ignore_land_protector: true}
          )
        )

      :ok =
        Manager.register(
          manager,
          group(2, visibility: :public, cells: [{100, 100}], state: %{land_protector: true})
        )

      :ok =
        Manager.register(
          manager,
          group(3,
            visibility: :public,
            cells: [{100, 100}],
            state: %{ignore_land_protector: true}
          )
        )

      assert %Group{cells: [{100, 100}]} = Storage.get(1)
      assert %Group{cells: [{100, 100}]} = Storage.get(2)
      assert %Group{cells: [{100, 100}]} = Storage.get(3)
    end

    test "no live unit cell ever sits on a land protector cell" do
      manager = start_manager(10_000)

      :ok =
        Manager.register(
          manager,
          group(1, visibility: :public, cells: for(x <- 100..102, do: {x, 100}))
        )

      :ok =
        Manager.register(
          manager,
          group(2,
            visibility: :public,
            cells: for(x <- 101..103, do: {x, 100}),
            state: %{land_protector: true}
          )
        )

      _ =
        Manager.register(manager, group(3, visibility: :public, cells: [{102, 100}, {104, 100}]))

      _ = Manager.register(manager, group(4, visibility: :public, cells: [{103, 100}]))

      :ok =
        Manager.register(
          manager,
          group(5,
            visibility: :public,
            cells: for(x <- 103..105, do: {x, 100}),
            state: %{land_protector: true}
          )
        )

      groups = Storage.all()

      protected =
        for %Group{} = lp <- groups,
            Group.land_protector?(lp),
            cell <- lp.cells,
            into: MapSet.new() do
          {lp.map_name, cell}
        end

      occupied =
        for %Group{} = other <- groups,
            not Group.land_protector?(other),
            cell <- other.cells,
            into: MapSet.new() do
          {other.map_name, cell}
        end

      assert MapSet.disjoint?(protected, occupied)
      refute Enum.empty?(protected)
      refute Enum.empty?(occupied)
    end
  end

  defp start_unmanaged_manager(now) do
    {:ok, manager} =
      Manager.start_link(
        name: nil,
        clock: fn -> now end,
        schedule_tick: fn _pid, _interval -> :ok end,
        unit_available?: fn _unit_type, _unit_id, _map_name -> true end
      )

    on_exit(fn -> if Process.alive?(manager), do: GenServer.stop(manager) end)
    manager
  end
end
