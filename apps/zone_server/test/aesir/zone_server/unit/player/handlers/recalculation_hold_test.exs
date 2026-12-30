defmodule Aesir.ZoneServer.Unit.Player.Handlers.RecalculationHoldTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.StatusParams
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipProcHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RefineOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatAllocationHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @right_accessory 0x08

  setup do
    stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
    stub(StatusSync, :send_stat_updates, fn _pid, _stats -> :ok end)
    stub(StatusSync, :send_params, fn _pid, _params -> :ok end)
    :ok
  end

  test "holds stat point and equipment recalculations until the last landing, then recalculates once" do
    player = calculated_player(status_point: 10)
    first = pending_landing(player)
    last = pending_landing(player, 2_000)
    state = build(:session_state, game_state: player)

    {:noreply, allocated} = StatAllocationHandler.handle_status_up(StatusParams.str(), 1, state)

    held = allocated.game_state
    assert held.stats.base_stats.str == player.stats.base_stats.str + 1
    assert held.stats.combat_stats == player.stats.combat_stats
    assert held.stats.recalc_held

    item = Aesir.Factory.build(:inventory_item, id: 77, nameid: 1201, equip: 2)
    worn = StatusManager.recalculate_stats(held, equipped: [item])
    assert Enum.map(worn.stats.worn_items, & &1.id) == [77]
    assert worn.stats.combat_stats == player.stats.combat_stats
    assert worn.stats.recalc_held

    DirectoryHelpers.receive_as(player.character_id)

    stub(Calculator, :calculate_stats, fn stats, id ->
      send(self(), :full_fold)
      call_original(Calculator, :calculate_stats, [stats, id])
    end)

    {:noreply, still_held} = CombatActionHandler.land_hits(%{allocated | game_state: worn}, first)
    assert still_held.game_state.stats.recalc_held
    refute_received :inventory_changed
    refute_received :full_fold

    {:noreply, released} = CombatActionHandler.land_hits(still_held, last)
    assert_received :full_fold
    refute_received :full_fold

    expected = Calculator.calculate_stats(worn.stats, player.character_id)
    assert released.game_state.stats.combat_stats == expected.combat_stats
    refute released.game_state.stats.combat_stats == player.stats.combat_stats
    refute released.game_state.stats.recalc_held
    assert_received :inventory_changed
    refute_received :inventory_changed
  end

  test "a scripted refine break that folds held equipment publishes the release" do
    player = calculated_player([])
    pending_landing(player)
    held = StatusManager.hold(player)
    broken = put_in(held.stats.recalc_held, false)
    stub(RefineOps, :apply, fn ^held, 0, 1201, :zeny, false -> {broken, {:ok, :broke}} end)
    DirectoryHelpers.receive_as(player.character_id)

    assert {:reply, {:ok, :broke}, _state} =
             ScriptEffectHandler.handle_script_apply(
               {:refine, 0, 1201, :zeny, false},
               build(:session_state, game_state: held)
             )

    assert_received :inventory_changed
    refute_received :inventory_changed
  end

  test "a forced fold that releases a hold takes the walk speed it implies" do
    player = calculated_player([])
    pending_landing(player)
    stale = %{StatusManager.hold(player) | walk_speed: 999}

    {:noreply, leveled} =
      ProgressionHandler.handle_add_base_level(1, build(:session_state, game_state: stale))

    assert leveled.game_state.walk_speed == StatusManager.walk_speed_for(leveled.game_state.stats)
    refute leveled.game_state.walk_speed == 999
  end

  test "a level-up recalculates at once while landings are pending" do
    player = calculated_player([])
    pending_landing(player)
    state = build(:session_state, game_state: player)

    {:noreply, leveled} = ProgressionHandler.handle_add_base_level(10, state)

    stats = leveled.game_state.stats
    assert stats.progression.base_level == player.stats.progression.base_level + 10
    refute stats.derived_stats.max_hp == player.stats.derived_stats.max_hp
  end

  test "a forced recalculation clears the hold, so the last landing does not recalculate again" do
    player = calculated_player([])
    at = pending_landing(player)
    held = build(:session_state, game_state: StatusManager.hold(player))

    {:noreply, leveled} = ProgressionHandler.handle_add_base_level(1, held)
    refute leveled.game_state.stats.recalc_held

    reject(&Calculator.calculate_stats/2)
    assert {:noreply, _landed} = CombatActionHandler.land_hits(leveled, at)
  end

  test "Upgrade Weapon takes a destroyed weapon off at once while landings are pending" do
    weapon = Aesir.Factory.build(:inventory_item, id: 78, nameid: 1201, equip: 2)
    player = calculated_player([])
    player = %{player | inventory: %{3 => weapon}}

    player = %{
      player
      | stats: Calculator.calculate_stats(player.stats, player.character_id, [weapon])
    }

    pending_landing(player)

    destroyed = EquipmentHandler.committed_refine(player, %{}, 3, :recalculate)

    assert destroyed.stats.worn_items == []
    refute destroyed.stats.recalc_held
    assert destroyed.stats == Calculator.calculate_stats(destroyed.stats, player.character_id, [])
  end

  describe "a worn item's status" do
    setup do
      stub(InventoryOps, :apply_change, fn _id, _old, new, _change -> {:ok, new} end)
      :ok
    end

    test "ends within the unequip and starts within the equip" do
      state = wearing_towel()

      {:noreply, unequipped} = EquipmentHandler.handle_unequip(0, state)

      refute StatusStorage.has_status?(:player, state.game_state.character_id, :sc_summer)
      assert unequipped.put_on_items == %{}

      {:noreply, equipped} = EquipmentHandler.handle_equip(0, @right_accessory, unequipped)

      assert StatusStorage.has_status?(:player, state.game_state.character_id, :sc_summer)
      assert equipped.put_on_items == %{79 => 0}
    end

    test "ends within the unequip while landings are pending" do
      state = wearing_towel()
      pending_landing(state.game_state)

      {:noreply, unequipped} = EquipmentHandler.handle_unequip(0, state)

      refute StatusStorage.has_status?(:player, state.game_state.character_id, :sc_summer)
      assert unequipped.put_on_items == %{}
    end

    test "starts within the equip while landings are pending" do
      state = wearing_towel()
      {:noreply, unequipped} = EquipmentHandler.handle_unequip(0, state)
      pending_landing(unequipped.game_state)

      {:noreply, equipped} = EquipmentHandler.handle_equip(0, @right_accessory, unequipped)

      assert StatusStorage.has_status?(:player, state.game_state.character_id, :sc_summer)
      assert equipped.game_state.stats.recalc_held
    end

    test "a worn script's status starts on every full recalculation and outlives the item" do
      state = wearing(%{on_equip: [{:status_start, :sc_endure, 10_000, 1}]})
      id = state.game_state.character_id

      assert StatusStorage.has_status?(:player, id, :sc_endure)
      :ok = StatusStorage.remove_status(:player, id, :sc_endure)

      recalculated = StatusManager.force_recalculate(state)
      assert StatusStorage.has_status?(:player, id, :sc_endure)

      {:noreply, _unequipped} = EquipmentHandler.handle_unequip(0, recalculated)
      assert StatusStorage.has_status?(:player, id, :sc_endure)
    end

    test "an item's own unequip script runs within the unequip" do
      state = wearing(%{on_unequip: [{:status_end, :sc_endure}]})
      id = state.game_state.character_id
      :ok = StatusStorage.apply_status(:player, id, :sc_endure, duration: 30_000)

      {:noreply, _unequipped} = EquipmentHandler.handle_unequip(0, state)

      refute StatusStorage.has_status?(:player, id, :sc_endure)
    end

    test "a scripted refine of a worn item runs its unequip and put-on scripts within the op" do
      state = wearing_towel()
      id = state.game_state.character_id
      :ok = StatusStorage.remove_status(:player, id, :sc_summer)

      stub(RefineOps, :success, fn game_state, 0, 2776, 1 ->
        refined = Map.update!(game_state.inventory, 0, &%{&1 | refine: 1})
        {EquipmentHandler.committed_refine(game_state, refined, 0, :no_recalculation), {:ok, 1}}
      end)

      assert {:reply, {:ok, _game_state}, refined} =
               ScriptEffectHandler.handle_script_apply({:successrefitem, 0, 2776, 1}, state)

      assert StatusStorage.has_status?(:player, id, :sc_summer)
      assert refined.put_on_items == %{79 => 1}
    end
  end

  test "a released hold publishes the effective speed a casting Sage loses with Free Cast" do
    player = calculated_player([])
    base = StatusManager.walk_speed_for(player.stats)
    casting = %{player | casting: %{skill_id: 1}, walk_speed: base}
    free_cast = StatusManager.hold(put_in(casting.stats.ranker_skills, %{278 => 5}))
    refute StatusManager.current_walk_speed(free_cast) == base
    released = put_in(casting.stats.recalc_held, false)
    test_pid = self()
    stub(StatusSync, :send_param, fn _pid, param, value -> send(test_pid, {param, value}) end)

    StateCommit.commit(build(:session_state, game_state: free_cast), released)

    speed = StatusParams.speed()
    assert_received {^speed, ^base}
  end

  test "a forced status refresh that releases a hold publishes the speed once" do
    player = calculated_player([])
    pending_landing(player)
    held = %{StatusManager.hold(player) | walk_speed: 999}
    :ok = UnitRegistry.update_unit_state(:player, player.character_id, held)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_berserk)
    test_pid = self()
    stub(StatusSync, :send_param, fn _pid, param, value -> send(test_pid, {param, value}) end)

    released =
      StatusManager.refresh_events(build(:session_state, game_state: held), [
        {:sc_berserk, :apply}
      ])

    refute released.game_state.stats.recalc_held
    speed = StatusParams.speed()
    expected = StatusManager.current_walk_speed(released.game_state)
    assert_received {^speed, ^expected}
    refute_received {^speed, _}
  end

  test "a forced status refresh that keeps a casting Sage's effective speed sends no speed" do
    player = calculated_player([])
    pending_landing(player)
    casting = %{player | casting: %{skill_id: 1}}
    held = StatusManager.hold(put_in(casting.stats.progression.learned_skills, %{278 => 5}))
    :ok = UnitRegistry.update_unit_state(:player, player.character_id, held)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_berserk)
    test_pid = self()
    stub(StatusSync, :send_param, fn _pid, param, value -> send(test_pid, {param, value}) end)

    released =
      StatusManager.refresh_events(build(:session_state, game_state: held), [
        {:sc_berserk, :apply}
      ])

    refute released.game_state.walk_speed == held.walk_speed

    assert StatusManager.current_walk_speed(released.game_state) ==
             StatusManager.current_walk_speed(held)

    speed = StatusParams.speed()
    refute_received {^speed, _}
  end

  # A player wearing the Adventurer's Trusty Towel, whose worn status (Summer)
  # is already started.
  defp wearing_towel do
    towel = Aesir.Factory.build(:inventory_item, id: 79, nameid: 2776, equip: @right_accessory)
    player = calculated_player([])
    player = %{player | inventory: %{0 => towel}, clothes_color: 0, sex: "M"}

    player = %{
      player
      | stats: Calculator.calculate_stats(player.stats, player.character_id, [towel])
    }

    {:noreply, state} =
      EquipProcHandler.reconcile_statuses(build(:session_state, game_state: player))

    assert StatusStorage.has_status?(:player, player.character_id, :sc_summer)
    state
  end

  # A player wearing a test accessory with the given scripts, whose put-on
  # script and worn scripts already ran.
  defp wearing(scripts) do
    item =
      struct!(
        %ItemDefinition{
          id: 90_301,
          aegis_name: "SCRIPT_TEST_ITEM",
          name: "Script Test Item",
          type: :armor,
          locations: [:right_accessory]
        },
        scripts
      )

    stub(ItemManagement, :get_item_by_id, fn
      90_301 -> {:ok, item}
      id -> call_original(ItemManagement, :get_item_by_id, [id])
    end)

    row = Aesir.Factory.build(:inventory_item, id: 80, nameid: 90_301, equip: @right_accessory)
    player = %{calculated_player([]) | inventory: %{0 => row}, sex: "M"}
    worn = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id, [row])}

    {:noreply, state} =
      build(:session_state, game_state: player)
      |> StateCommit.commit(worn)
      |> EquipProcHandler.reconcile_statuses()

    state
  end

  defp calculated_player(progression) do
    defaults = %{base_level: 20, job_level: 20, status_point: 0, trait_point: 0}
    progression = Map.merge(defaults, Map.new(progression))

    player =
      build(:player_state,
        character_id: System.unique_integer([:positive]),
        stats: %{progression: progression}
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    player
  end

  # A landing whose target is not in the world: it holds recalculations until
  # its timer comes due, then is discarded.
  defp pending_landing(player, offset \\ 1_000) do
    target = build(:mob_combatant, unit_id: 9_201)
    impact = DelayedHit.capture(PlayerState.to_combatant(player), target.position, target, self())
    at = System.monotonic_time(:millisecond) + offset

    :ok =
      DelayedHit.track(%Landing{
        at: at,
        caster: {:player, player.character_id},
        impact: impact,
        land: fn caster, _target -> caster end
      })

    at
  end
end
