defmodule Aesir.ZoneServer.Mmo.Skill.Unit.GroundPermissionsTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.FieldSupport
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlWarp
  alias Aesir.ZoneServer.Mmo.Skills.Clown.CgMoonlit
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap
  alias Aesir.ZoneServer.Mmo.Skills.Shared.CellStatus
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Recorder do
    @moduledoc false
    alias Aesir.ZoneServer.Mmo.Skill.Unit.Group

    def on_interval(%Group{} = group, _now), do: {:ok, group}
    def unit_targets(%Group{}, _cell, refs), do: refs

    def on_unit_hit(%Group{state: %{test_pid: pid} = state} = group, _cell, ref, _now) do
      send(pid, {:struck, group.skill_name, ref})
      {:ok, group, Map.get(state, :commands, [])}
    end
  end

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    manager =
      start_supervised!({Manager, name: nil, schedule_tick: fn _pid, _interval -> :ok end})

    Process.put({Manager, :server}, manager)
    %{manager: manager}
  end

  @map "prontera"

  describe "the timer gate" do
    test "a banned placer's Sanctuary, Basilica and Gospel skip the banned kind", %{
      manager: manager
    } do
      pvp = player(combat_bans: [:pvp])
      pvm = player(combat_bans: [:pvm])
      other = player([])
      mob = mob()

      :ok = Manager.register(manager, field(1, :pr_sanctuary, 70, pvp))
      :ok = Manager.register(manager, field(2, :hp_basilica, 361, pvm))
      :ok = Manager.register(manager, field(3, :pa_gospel, 369, pvm))
      :ok = Manager.tick(manager, 1_000)

      refute_received {:struck, :pr_sanctuary, ^other}
      assert_received {:struck, :pr_sanctuary, ^mob}
      refute_received {:struck, :hp_basilica, ^mob}
      assert_received {:struck, :hp_basilica, ^other}
      refute_received {:struck, :pa_gospel, ^mob}
    end

    test "another player's Storm Gust and Sanctuary skip an immune player", %{manager: manager} do
      immune = player(attack_immune: true)
      other = player([])

      :ok = Manager.register(manager, field(1, :wz_stormgust, 89, other))
      :ok = Manager.register(manager, field(2, :pr_sanctuary, 70, other))
      :ok = Manager.tick(manager, 1_000)

      refute_received {:struck, _skill, ^immune}
      assert_received {:struck, :wz_stormgust, ^other}
    end

    test "an immune player's own Sanctuary still heals them", %{manager: manager} do
      {:player, id} =
        immune =
        player(attack_immune: true, hp: 40, character_id: System.unique_integer([:positive]))

      DirectoryHelpers.receive_as(id)
      sanctuary = group(1, :pr_sanctuary, 70, immune)

      :ok =
        Manager.register(manager, %{sanctuary | unit_range: 1, state: %{hits_remaining: 4}})

      :ok = Manager.tick(manager, 1_000)

      assert_receive {:combat, {:apply_heal, 100, ^id}}
    end
  end

  describe "the enter, move and leave gate" do
    test "a disable_pvm Hunter's trap does not trigger on a monster" do
      hunter = player(combat_bans: [:pvm])
      trap = group(1, :ht_landmine, 116, hunter)

      refute FieldSupport.target?(trap, mob())
      assert FieldSupport.target?(trap, player([]))
    end

    test "a monster's trap does not reach an immune player, a normal one it does" do
      trap = group(1, :ht_landmine, 116, mob())

      refute Trap.enemy?(trap, player(attack_immune: true))
      refute FieldSupport.target?(trap, player(attack_immune: true))
      assert Trap.enemy?(trap, player([]))
    end

    test "on a versus map an occupant who turns immune keeps another player's Quagmire on stepping out",
         %{manager: manager} do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      wizard = player(at: {60, 60})
      {:player, immune_id} = immune = player([])
      {:player, plain_id} = plain = player([])
      :ok = Manager.register(manager, %{group(1, :wz_quagmire, 92, wizard) | level: 1})
      assert StatusStorage.has_status?(:player, immune_id, :sc_quagmire)
      assert StatusStorage.has_status?(:player, plain_id, :sc_quagmire)

      :ok = UnitRegistry.put_combat_flags(immune_id, self(), MapSet.new([:immune]))
      :ok = Manager.step(manager, immune, {@map, 50, 50}, {@map, 52, 50})
      :ok = Manager.step(manager, plain, {@map, 50, 50}, {@map, 52, 50})

      assert StatusStorage.has_status?(:player, immune_id, :sc_quagmire)
      refute StatusStorage.has_status?(:player, plain_id, :sc_quagmire)
    end

    test "Moonlit's first sweep pushes an ordinary occupant but not an immune one" do
      test_pid = self()

      stub(Knockback, :knockback, fn type, id, _x, _y, 2 ->
        send(test_pid, {:pushed, {type, id}})
        :ok
      end)

      {:player, performer_id} = performer = player(at: {60, 60})
      immune = player(attack_immune: true)
      plain = player([])
      moonlit = group(1, :cg_moonlit, 395, performer)
      moonlit = %{moonlit | state: %{performance: %{performers: [performer_id]}}}

      assert {:ok, _swept} = CgMoonlit.on_interval(moonlit, 1_000)

      assert_received {:pushed, ^plain}
      refute_received {:pushed, ^immune}
    end

    test "a versus-map field placed by another player does not reach an immune player" do
      {:player, wizard_id} = player([])
      {:player, immune_id} = player(attack_immune: true)
      group = %{group(1, :wz_quagmire, 92, {:player, wizard_id}) | field_all_targets: true}
      {:ok, {_module, caster, _pid}} = UnitRegistry.get_unit(:player, wizard_id)
      {:ok, {_module, target, _pid}} = UnitRegistry.get_unit(:player, immune_id)

      assert Targeting.validate_field_target(group, caster, target) == {:error, :invalid_target}
      assert Targeting.validate_field_target(group, caster, caster) == :ok
    end
  end

  describe "Claymore Trap's spend" do
    test "a disable_pvp Hunter's Claymore spends traps unless their placer is an online player",
         %{
           manager: manager
         } do
      hunter = player(combat_bans: [:pvp], at: {60, 60})
      {:player, absent_id} = absent = player(at: {60, 60})
      :ok = Manager.register(manager, armed_trap(2, player(at: {60, 60}), {52, 50}))
      :ok = Manager.register(manager, armed_trap(3, mob(), {48, 50}))
      :ok = Manager.register(manager, armed_trap(4, absent, {50, 52}))
      :ok = UnitRegistry.unregister_player(absent_id, self())

      spender = field(1, :wz_stormgust, 89, hunter)
      spend = [{:spend_traps, @map, {50, 50}, 2}]
      :ok = Manager.register(manager, %{spender | state: %{test_pid: self(), commands: spend}})

      :ok = Manager.tick(manager, 1_000)

      assert_received {:struck, :wz_stormgust, {:mob, _id}}
      assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(2)
      assert %Group{state: %{trap: %TrapState{phase: :used}}} = Storage.get(3)
      assert %Group{state: %{trap: %TrapState{phase: :used}}} = Storage.get(4)
    end
  end

  describe "placement occupants" do
    test "another player's Pneuma does not cover an immune player, their own does" do
      {:player, id} = immune = player(attack_immune: true)
      {:ok, pneuma} = Catalog.by_id(25)

      :ok =
        CellStatus.grant_occupants(group(1, :al_pneuma, 25, player([])), pneuma, :sc_pneuma, [])

      refute StatusStorage.has_status?(:player, id, :sc_pneuma)

      :ok = CellStatus.grant_occupants(group(2, :al_pneuma, 25, immune), pneuma, :sc_pneuma, [])
      assert StatusStorage.has_status?(:player, id, :sc_pneuma)
    end

    test "a disable_pvp placer's Pneuma covers a monster but not another player" do
      {:player, player_id} = player([])
      {:mob, mob_id} = mob()
      {:ok, pneuma} = Catalog.by_id(25)
      group = group(1, :al_pneuma, 25, player(combat_bans: [:pvp]))

      :ok = CellStatus.grant_occupants(group, pneuma, :sc_pneuma, [])

      refute StatusStorage.has_status?(:player, player_id, :sc_pneuma)
      assert StatusStorage.has_status?(:mob, mob_id, :sc_pneuma)
    end

    test "another player's opening Warp Portal does not take an immune player, their own does" do
      immune = player(attack_immune: true)
      now = System.monotonic_time(:millisecond)

      assert {:ok, %Group{state: %{uses: 8}}} =
               AlWarp.on_interval(portal(1, player(at: {60, 60}), now), now)

      assert {:ok, %Group{state: %{uses: 7}}} = AlWarp.on_interval(portal(2, immune, now), now)
    end
  end

  describe "Water Ball" do
    test "an immune player's Water Ball finds no water in another player's Deluge", %{
      manager: manager
    } do
      :ok = Manager.register(manager, deluge(1, player([])))

      assert {:error, :no_water_source} =
               Manager.register_water_ball_sequence(
                 manager,
                 sequence(2, player(attack_immune: true)),
                 [{50, 50}]
               )

      assert [_cell] = Storage.get_cells_by_group(1)
    end

    test "a disable_pvp placer's Deluge is no water for another player's Water Ball", %{
      manager: manager
    } do
      :ok = Manager.register(manager, deluge(1, player(combat_bans: [:pvp])))

      assert {:error, :no_water_source} =
               Manager.register_water_ball_sequence(manager, sequence(2, player([])), [{50, 50}])
    end

    test "an immune player's own Deluge and a monster's Water Ball still find water", %{
      manager: manager
    } do
      immune = player(attack_immune: true)
      :ok = Manager.register(manager, deluge(1, immune))
      :ok = Manager.register(manager, deluge(2, player(combat_bans: [:pvp]), {51, 50}))

      assert {:ok, %Group{}} =
               Manager.register_water_ball_sequence(manager, sequence(3, immune), [{50, 50}])

      assert {:ok, %Group{}} =
               Manager.register_water_ball_sequence(manager, sequence(4, mob()), [{51, 50}])

      assert Storage.get_cells_by_group(2) == []
    end
  end

  defp player(attrs) do
    {{x, y}, attrs} = Keyword.pop(attrs, :at, {50, 50})
    {hp, attrs} = Keyword.pop(attrs, :hp, 100)
    attrs = Keyword.update(attrs, :combat_bans, MapSet.new(), &MapSet.new/1)
    stats = %{combat_stats: %CombatStats{}, current_state: %{hp: hp}}
    state = build(:player_state, [map_name: @map, x: x, y: y, dir: 0, stats: stats] ++ attrs)
    :ok = UnitRegistry.register_player(state, self())
    SpatialIndex.add_player(state.character_id, x, y, @map)
    {:player, state.character_id}
  end

  defp mob do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, map_name: @map, x: 50, y: 50)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob)
    SpatialIndex.add_unit(:mob, mob.instance_id, 50, 50, @map)
    {:mob, mob.instance_id}
  end

  defp group(group_id, skill_name, skill_id, {caster_type, caster_id}) do
    %Group{
      group_id: group_id,
      skill_id: skill_id,
      skill_name: skill_name,
      level: 1,
      caster_type: caster_type,
      caster_id: caster_id,
      map_name: @map,
      center: {50, 50},
      cells: [{50, 50}],
      created_at: 0,
      expires_at: 10_000,
      interval: 1_000,
      state: %{test_pid: self()}
    }
  end

  defp field(group_id, skill_name, skill_id, caster),
    do: %{group(group_id, skill_name, skill_id, caster) | unit_range: 0, handler: Recorder}

  defp armed_trap(group_id, placer, cell) do
    {:ok, armed} = TrapState.new(%{claymore_spendable?: true})
    trap = group(group_id, :ht_landmine, 116, placer)
    %{trap | center: cell, cells: [cell], handler: Recorder, state: %{trap: armed}}
  end

  defp deluge(group_id, caster, cell \\ {50, 50}) do
    %{
      group(group_id, :sa_deluge, 285, caster)
      | center: cell,
        cells: [cell],
        visibility: :public,
        next_tick_at: 20_000,
        state: %{cell_attrs: %{cell => %{flags: [:consumable_water]}}}
    }
  end

  defp portal(group_id, caster, now) do
    state = %{dest: {@map, 10, 10}, uses: 8, opens_at: now - 1, opened: false}
    %{group(group_id, :al_warp, 27, caster) | state: state}
  end

  defp sequence(group_id, caster) do
    %{
      group(group_id, :wz_waterball, 86, caster)
      | visibility: :none,
        cells: [],
        next_tick_at: 10_000,
        handler: Recorder
    }
  end
end
