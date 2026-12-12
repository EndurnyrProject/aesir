defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectArcherLineTest do
  @moduledoc """
  The Archer line's no-damage effects: renewal songs, dances and ensembles show
  their effect on the performer while pre-renewal places them on the ground
  with none; status skills report their start result; Remove Trap shows its
  effect on the removed trap, around it; Spring Trap and Remove Trap act on the
  trap they show.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Performance
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Archer.AcConcentration
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaDissonance
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaWhistle
  alias Aesir.ZoneServer.Mmo.Skills.Clown.CgLongingfreedom
  alias Aesir.ZoneServer.Mmo.Skills.Dancer.DcHumming
  alias Aesir.ZoneServer.Mmo.Skills.Dancer.DcUglydance
  alias Aesir.ZoneServer.Mmo.Skills.Ensemble.BdLullaby
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtRemovetrap
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtSpringtrap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.TrapTestHelper
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
    Process.put({Manager, :server}, manager)
    stub(Config, :view_range, fn -> 14 end)

    stub(Broadcast, :to_in_range, fn map, x, y, range, packet ->
      send(test_pid, {:broadcast, {map, x, y, range}, packet})
      :ok
    end)

    :ok
  end

  test "a song shows its effect in renewal and none in pre-renewal" do
    stub(Snapshot, :snapshot, fn caster, _definition, _level, _status, _params, _opts ->
      {:ok, caster}
    end)

    performances = [BaWhistle, DcHumming, BdLullaby, BaDissonance, DcUglydance]

    for {module, index} <- Enum.with_index(performances) do
      id = 20 + index
      x = 100 + 10 * index
      skill_id = module.definition().id
      caster = player(id, x, 100)
      :ok = UnitRegistry.register_player(caster, self())

      assert {:ok, _caster} = module.cast(caster, :self, 1, module.definition())

      case GameMode.mode() do
        :renewal ->
          assert_received {:broadcast, {"prontera", ^x, 100, 14},
                           %SkillEffect{skill_id: ^skill_id, src_id: ^id, target_id: ^id} = effect}

          assert %{level: 1, result: 1} = effect
          refute_received {:broadcast, _origin, %SkillEffect{skill_id: ^skill_id}}

        :pre_renewal ->
          refute_received {:broadcast, _origin, %SkillEffect{}}
      end
    end
  end

  @tag game_mode: :renewal
  test "a monster's renewal performance shows nothing and does nothing" do
    mob =
      %MobState{
        instance_id: 2_000,
        mob_id: 1002,
        mob_data: nil,
        spawn_ref: nil,
        x: 100,
        y: 100,
        map_name: "prontera",
        hp: 100,
        sp: 100,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 100)

    reject(&Snapshot.snapshot/6)

    assert {:ok, ^mob} =
             Performance.perform(mob, BaWhistle.definition(), 1, nil, [], kind: :song)

    refute_received {:broadcast, _origin, %SkillEffect{}}
  end

  test "Improve Concentration shows its start result" do
    caster = player(1, 100, 100)

    stub(StatusInterpreter, :apply_status, fn :player, 1, :sc_concentrate, _params ->
      {:error, :prevented}
    end)

    assert {:ok, ^caster} = AcConcentration.cast(caster, :self, 4, AcConcentration.definition())

    assert_received {:broadcast, {"prontera", 100, 100, 14},
                     %SkillEffect{skill_id: 45, src_id: 1, target_id: 1, level: 4, result: 0}}
  end

  test "Remove Trap shows its effect around the trap" do
    caster = player(1000, 50, 50)
    group_id = register_trap({52, 50}, 1000)
    [%{cell_id: cell_id}] = Storage.get_cells_by_group(group_id)

    stub(ItemManagement, :get_item_by_id, fn 1065 ->
      {:ok, %ItemDefinition{id: 1065, name: "Trap", aegis_name: "Booby_Trap"}}
    end)

    stub(InventoryOps, :add, fn 1000, inventory, _stats, _item, 1 -> {:ok, inventory, nil} end)

    assert {:ok, _caster} =
             HtRemovetrap.cast(caster, {:ground, 52, 50}, 1, HtRemovetrap.definition())

    assert_received {:broadcast, {"prontera", 52, 50, 14},
                     %SkillEffect{skill_id: 124, src_id: 1000, target_id: ^cell_id} = effect}

    assert %{level: 1, result: 1} = effect
    assert Storage.get(group_id) == nil
  end

  test "Spring Trap shows its effect on the trap it springs, not on a newer spent one" do
    caster = player(1000, 50, 50)
    armed = register_trap({52, 50}, 1000)
    spent = register_trap({52, 50}, 1000, stacked: true, trap: [phase: :used])
    [%{cell_id: armed_cell}] = Storage.get_cells_by_group(armed)

    assert {:ok, ^caster} =
             HtSpringtrap.cast(caster, {:ground, 52, 50}, 1, HtSpringtrap.definition())

    assert_received {:broadcast, {"prontera", 52, 50, 14},
                     %SkillEffect{skill_id: 131, src_id: 1000, target_id: target_id}}

    assert target_id == armed_cell
    refute_received {:broadcast, _origin, %SkillEffect{}}
    assert %Group{state: %{trap: %TrapState{phase: :sprung}}} = Storage.get(armed)
    assert %Group{state: %{trap: %TrapState{phase: :used}}} = Storage.get(spent)
  end

  test "Remove Trap never removes a trap other than the one it shows" do
    test_pid = self()
    caster = player(1000, 50, 50)
    shown = register_trap({52, 50}, 1000)
    other = register_trap({52, 50}, 1000, stacked: true)
    [%{cell_id: shown_cell}] = Storage.get_cells_by_group(shown)

    stub(Broadcast, :to_in_range, fn map, x, y, range, packet ->
      if match?(%SkillEffect{skill_id: 124}, packet), do: :ok = Manager.destroy(shown)
      send(test_pid, {:broadcast, {map, x, y, range}, packet})
      :ok
    end)

    reject(&InventoryOps.add/5)

    assert {:failed, ^caster, :not_found} =
             HtRemovetrap.cast(caster, {:ground, 52, 50}, 1, HtRemovetrap.definition())

    assert_received {:broadcast, _origin, %SkillEffect{skill_id: 124, target_id: ^shown_cell}}
    assert %Group{} = Storage.get(other)
  end

  test "Spring Trap aimed at a spent trap shows on it and leaves the armed trap under it alone" do
    caster = player(1000, 50, 50)
    armed = register_trap({52, 50}, 1000)
    spent = register_trap({52, 50}, 1000, stacked: true, trap: [phase: :used])
    [%{cell_id: spent_cell}] = Storage.get_cells_by_group(spent)
    definition = HtSpringtrap.definition()

    assert :ok = CastConditions.check_target(caster, {:unit, spent_cell}, definition)
    assert {:ok, ^caster} = HtSpringtrap.cast(caster, {:unit, spent_cell}, 1, definition)

    assert_received {:broadcast, {"prontera", 52, 50, 14},
                     %SkillEffect{skill_id: 131, src_id: 1000, target_id: ^spent_cell}}

    refute_received {:broadcast, _origin, %SkillEffect{}}
    assert %Group{state: %{trap: %TrapState{phase: :armed}}} = Storage.get(armed)
  end

  test "Remove Trap aimed at one unit removes it, not the lower trap on its cell" do
    caster = player(1000, 50, 50)
    trap = register_trap({52, 50}, 1000)
    other = register_trap({52, 50}, 1000, stacked: true)
    [%{cell_id: other_cell}] = Storage.get_cells_by_group(other)
    definition = HtRemovetrap.definition()

    stub(ItemManagement, :get_item_by_id, fn 1065 ->
      {:ok, %ItemDefinition{id: 1065, name: "Trap", aegis_name: "Booby_Trap"}}
    end)

    stub(InventoryOps, :add, fn 1000, inventory, _stats, _item, 1 -> {:ok, inventory, nil} end)

    assert :ok = CastConditions.check_target(caster, {:unit, other_cell}, definition)

    assert {:ok, _caster} = HtRemovetrap.cast(caster, {:unit, other_cell}, 1, definition)

    assert_received {:broadcast, _origin, %SkillEffect{skill_id: 124, target_id: ^other_cell}}
    refute_received {:broadcast, _origin, %SkillEffect{}}
    assert Storage.get(other) == nil
    assert %Group{} = Storage.get(trap)
  end

  test "Spring Trap aimed at its caster shows on the caster; Remove Trap fails as on any non-trap" do
    caster = player(1000, 50, 50)
    spring = HtSpringtrap.definition()
    remove = HtRemovetrap.definition()

    for definition <- [spring, remove] do
      assert :ok = CastConditions.check_target(caster, :self, definition)
      assert :no_damage = Definition.cast_type(definition, :self)
    end

    assert :ok = HtSpringtrap.validate(caster, :self, 1, spring)
    assert {:ok, ^caster} = HtSpringtrap.cast(caster, :self, 1, spring)

    assert_received {:broadcast, {"prontera", 50, 50, 14},
                     %SkillEffect{skill_id: 131, src_id: 1000, target_id: 1000, level: 1}}

    assert :ok = HtRemovetrap.validate(caster, :self, 1, remove)
    assert {:failed, ^caster, reason} = HtRemovetrap.cast(caster, :self, 1, remove)
    assert {:failed, ^caster, ^reason} = HtRemovetrap.cast(caster, {:unit, 2000}, 1, remove)
    refute_received {:broadcast, _origin, %SkillEffect{}}
  end

  test "a trap skill aimed at an Emperium or a skill-immune monster ends silently before payment" do
    caster = player(1000, 50, 50)
    emperium = stand_mob(52, mob_id: 1288)
    immune = stand_mob(53, modes: [:skill_immune])

    for definition <- [HtSpringtrap.definition(), HtRemovetrap.definition()],
        mob <- [emperium, immune] do
      assert {:error, {:not_ok, :silent}} =
               CastConditions.check_castend_target(caster, {:unit, {:mob, mob}}, definition)

      assert :no_damage = Definition.cast_type(definition, {:unit, {:mob, mob}})
    end

    assert :ground = Definition.cast_type(HtSpringtrap.definition(), {:ground, 52, 50})
  end

  test "an Ankle Snare that failed its catch springs and returns its item; a holding one does neither" do
    caster = player(1000, 50, 50)
    stub_trap_item_return()
    spring = HtSpringtrap.definition()
    remove = HtRemovetrap.definition()
    snare = {117, :ht_anklesnare}
    failed = register_trap({52, 50}, 1000, skill: snare, trap: [phase: :spent])
    holding = register_trap({56, 50}, 1000, skill: snare, trap: [phase: :captured])
    failed_removed = register_trap({60, 50}, 1000, skill: snare, trap: [phase: :spent])
    holding_removed = register_trap({64, 50}, 1000, skill: snare, trap: [phase: :captured])

    assert {:ok, ^caster} = HtSpringtrap.cast(caster, {:unit, cell_of(failed)}, 1, spring)
    assert trap_phase(failed) == :sprung
    assert {:ok, ^caster} = HtSpringtrap.cast(caster, {:unit, cell_of(holding)}, 1, spring)
    assert trap_phase(holding) == :captured

    assert {:ok, _caster} = HtRemovetrap.cast(caster, {:unit, cell_of(failed_removed)}, 1, remove)
    assert_received {:item_returned, %{id: 1065}}

    assert {:ok, _caster} =
             HtRemovetrap.cast(caster, {:unit, cell_of(holding_removed)}, 1, remove)

    refute_received {:item_returned, _item}
    assert Storage.get(failed_removed) == nil
    assert Storage.get(holding_removed) == nil
  end

  @tag game_mode: :pre_renewal
  test "a classic Fire Pillar is a trap Remove Trap takes back as a Trap until it goes off" do
    caster = player(1000, 50, 50)
    stub_trap_item_return()
    remove = HtRemovetrap.definition()
    pillar = {80, :wz_firepillar}

    waiting =
      register_trap({52, 50}, 1000, skill: pillar, state: %{phase: :waiting, hit_budget: 3})

    used = register_trap({56, 50}, 1000, skill: pillar, state: %{phase: :used, hit_budget: 3})
    waiting_cell = cell_of(waiting)

    assert {:ok, _caster} = HtRemovetrap.cast(caster, {:unit, waiting_cell}, 1, remove)
    assert_received {:broadcast, _origin, %SkillEffect{skill_id: 124, target_id: ^waiting_cell}}
    assert_received {:item_returned, %{id: 1065}}

    assert {:ok, _caster} = HtRemovetrap.cast(caster, {:unit, cell_of(used)}, 1, remove)
    refute_received {:item_returned, _item}
    assert Storage.get(waiting) == nil
    assert Storage.get(used) == nil
  end

  @tag game_mode: :renewal
  test "a renewal Fire Pillar is no trap to Remove Trap" do
    caster = player(1000, 50, 50)

    pillar =
      register_trap({52, 50}, 1000,
        skill: {80, :wz_firepillar},
        state: %{phase: :waiting, hit_budget: 3}
      )

    assert {:failed, ^caster, :unsupported_trap} =
             HtRemovetrap.cast(caster, {:unit, cell_of(pillar)}, 1, HtRemovetrap.definition())

    refute_received {:broadcast, _origin, %SkillEffect{}}
    assert %Group{} = Storage.get(pillar)
  end

  @tag game_mode: :pre_renewal
  test "Longing for Freedom shows its start result" do
    caster = player(17, 100, 100)
    :ok = StatusStorage.apply_status(:player, 17, :sc_dancing, val1: 309, val4: 18)

    stub(StatusInterpreter, :apply_status, fn :player, 17, :sc_longing, _params ->
      {:error, :prevented}
    end)

    assert {:ok, ^caster} =
             CgLongingfreedom.cast(caster, :self, 3, CgLongingfreedom.definition())

    assert_received {:broadcast, {"prontera", 100, 100, 14},
                     %SkillEffect{skill_id: 487, src_id: 17, target_id: 17, level: 3, result: 0}}
  end

  # A second trap cannot be placed on a visible one unless its own skill
  # allows it, so a trap stacked over another (`stacked: true`) is a Talkie Box.
  defp register_trap(position, owner_id, opts \\ []) do
    now = System.monotonic_time(:millisecond)
    group_id = System.unique_integer([:monotonic, :positive])

    {skill_id, skill_name} =
      Keyword.get_lazy(opts, :skill, fn ->
        if Keyword.get(opts, :stacked, false),
          do: {125, :ht_talkiebox},
          else: {116, :ht_landmine}
      end)

    state =
      Keyword.get_lazy(opts, :state, fn ->
        %{base_damage: 500, trap: TrapTestHelper.armed_trap(Keyword.get(opts, :trap, []))}
      end)

    :ok =
      Manager.register(%Group{
        group_id: group_id,
        skill_id: skill_id,
        skill_name: skill_name,
        level: 1,
        caster_id: owner_id,
        caster_type: :player,
        map_name: "prontera",
        center: position,
        cells: [position],
        interval: 1_000,
        next_tick_at: now + 60_000,
        expires_at: now + 60_000,
        state: state
      })

    group_id
  end

  defp cell_of(group_id) do
    [%{cell_id: cell_id}] = Storage.get_cells_by_group(group_id)
    cell_id
  end

  defp trap_phase(group_id) do
    %Group{state: %{trap: %TrapState{phase: phase}}} = Storage.get(group_id)
    phase
  end

  defp stub_trap_item_return do
    test_pid = self()

    stub(ItemManagement, :get_item_by_id, fn 1065 ->
      {:ok, %ItemDefinition{id: 1065, name: "Trap", aegis_name: "Booby_Trap"}}
    end)

    stub(InventoryOps, :add, fn 1000, inventory, _stats, item, 1 ->
      send(test_pid, {:item_returned, item})
      {:ok, inventory, nil}
    end)
  end

  defp stand_mob(x, attrs) do
    id = System.unique_integer([:positive])
    {modes, attrs} = Keyword.pop(attrs, :modes, [])
    attrs = Keyword.merge([instance_id: id, map_name: "prontera", x: x, y: 50], attrs)
    mob = build(:mob_state, attrs)
    mob = put_in(mob.calculated.mode, MobMode.mask(modes))
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, 50, "prontera")
    id
  end

  defp player(id, x, y) do
    %Character{
      id: id,
      account_id: id,
      name: "Archer#{id}",
      sex: "M",
      class: 19,
      base_level: 99,
      job_level: 50,
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10,
      hp: 1000,
      sp: 1000,
      last_map: "prontera",
      last_x: x,
      last_y: y
    }
    |> PlayerState.new()
    |> Map.merge(%{map_name: "prontera", x: x, y: y})
  end
end
