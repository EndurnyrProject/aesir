defmodule Aesir.ZoneServer.Unit.Player.Handlers.ItemHandlerTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.CardTargetList
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.ItemSkillReady
  alias Aesir.Net.ItemUseResult
  alias Aesir.Net.PetEggList
  alias Aesir.Net.ProgressBarAbort
  alias Aesir.Net.SystemNotice
  alias Aesir.Net.UseItem
  alias Aesir.StatusActionFixture
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Fame.AlchemistBoard
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemCraft
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.ItemManagement.Items
  alias Aesir.ZoneServer.Mmo.ItemManagement.NoEquip
  alias Aesir.ZoneServer.Mmo.ItemManagement.ScriptCompiler
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Script.Interaction
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.ItemEffectHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.ItemHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Client index 2 maps to server index 0 (the +2 offset).
  @red_potion_slot 0
  @red_potion_client_index 2
  @red_potion_id 501
  @warp_item_id 502
  @fly_wing_id 601

  # Restores the real item scripts this file replaces.
  setup_all do
    on_exit(fn -> ScriptCompiler.compile_all!() end)
  end

  # Private mode (not global) keeps stubs process-local so background mob
  # sessions never hit them; async stays false because each test redefines the
  # shared `CompiledItemScripts` module via `ScriptCompiler.compile_all!/1`.
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
    stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)

    # These fixtures build partial Stats structs (no modifiers, no status ETS),
    # so the real post-script stat recalc would crash on them. The recalc math
    # is covered by StatusManagerTest; here it is an identity pass-through so the
    # item-use assertions stay focused on the script/consume path.
    stub(StatusManager, :recalculate_after_status_change, fn state -> state end)

    :ok
  end

  test "a teleport menu cannot replace an active dialog or spend its item" do
    source = "ItemDialogs.stage(ctx, :cash_city, [1])"
    ScriptCompiler.compile_all!([item_def(14582, source)])
    definition = %{usable_definition(14582, source) | type: :usable}
    stub(Items, :by_id, fn 14582 -> {:ok, definition} end)
    reject(&InventoryOps.remove/4)

    state =
      Map.put(state_with_potion(14582), :interaction_lock, {
        self(),
        make_ref(),
        SessionState.system_dialog_gid()
      })

    assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
    assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 4}}}
  end

  test "a rental teleport item opens the menu without spending the item" do
    source = "ItemDialogs.stage(ctx, :cash_city, [1])"
    ScriptCompiler.compile_all!([item_def(14582, source)])
    definition = %{usable_definition(14582, source) | type: :usable}
    stub(Items, :by_id, fn 14582 -> {:ok, definition} end)
    reject(&InventoryOps.remove/4)
    state = state_with_potion(14582)
    state = put_in(state.game_state.inventory[0].expire_time, ~N[2099-01-01 00:00:00])

    expect(Interaction, :start, fn _, _, ctx, _ ->
      assert ctx.game_state.inventory == state.game_state.inventory
      {:ok, self()}
    end)

    assert {:noreply, updated} = ItemHandler.handle_use_item(@red_potion_client_index, state)
    assert updated.interaction_lock
    assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: true}}}
    refute_received {:send, :gameplay, {:item_removed, _}}
  end

  @tag :capture_log
  test "a failed item removal never starts a destination interaction" do
    source = "ItemDialogs.stage(ctx, :cash_city, [1])"
    ScriptCompiler.compile_all!([item_def(14582, source)])
    definition = %{usable_definition(14582, source) | type: :usable}
    stub(Items, :by_id, fn 14582 -> {:ok, definition} end)
    reject(&Interaction.start/4)
    expect(InventoryOps, :remove, fn 1000, _inventory, 0, 1 -> {:error, :inventory_failure} end)
    state = state_with_potion(14582)
    assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
    assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
  end

  @tag :capture_log
  test "startup receives committed inventory without inline authority and failure does not refund" do
    source = "ItemDialogs.stage(ctx, :cash_city, [1])"
    ScriptCompiler.compile_all!([item_def(14582, source)])
    definition = %{usable_definition(14582, source) | type: :usable}
    stub(Items, :by_id, fn 14582 -> {:ok, definition} end)
    expect_potion_consumed()
    owner = self()

    expect(Interaction, :start, fn ^owner, _module, ctx, entry ->
      assert ctx.source == {:item, 14582}
      assert ctx.session_state == nil
      assert ctx.game_state.inventory[0].amount == 4
      assert is_function(entry, 1)
      assert ctx.npc_gid > SessionState.system_dialog_gid()
      assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{amount: 1}}}
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: true}}}
      {:error, :injected_start_failure}
    end)

    assert {:noreply, committed} =
             ItemHandler.handle_use_item(@red_potion_client_index, state_with_potion(14582))

    assert committed.game_state.inventory[0].amount == 4
    refute Map.get(committed, :interaction_lock)
    refute_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
  end

  test "a pending labelled skill menu permits ordinary item use" do
    ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])
    definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")
    stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)

    expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
      {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
       {:reduced, @red_potion_slot, 4}}
    end)

    state = Map.put(state_with_potion(), :pending_skill_menu, %{kind: :OPTIONS})
    assert {:noreply, committed} = ItemHandler.handle_use_item(@red_potion_client_index, state)
    assert committed.game_state.stats.current_state.hp == 150
    assert committed.game_state.inventory[@red_potion_slot].amount == 4
    assert committed.pending_skill_menu == state.pending_skill_menu
  end

  test "a ranked brewer's signature boosts every item heal but not a flat or percent heal" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    brewer_id = 70_001
    stub(AlchemistBoard, :member?, &(&1 == brewer_id))

    source = """
    ctx
    |> item_heal(hp: 40, sp: 20)
    |> item_heal(hp: 20, sp: 10)
    |> heal(hp: 10, sp: 5)
    |> percent_heal(hp: 10, sp: 10)
    """

    definition = usable_definition(@red_potion_id, source)
    ScriptCompiler.compile_all!([definition])
    stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
    expect_potion_consumed()

    state = state_with_potion()
    signature = brewer_id |> ItemCraft.signed() |> ItemCraft.to_map()
    state = put_in(state.game_state.inventory[@red_potion_slot].craft, signature)

    assert {:noreply, committed} = ItemHandler.handle_use_item(@red_potion_client_index, state)
    assert %{hp: 250, sp: 80} = committed.game_state.stats.current_state
  end

  test "only a signed item from a ranked brewer gets the bonus" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    brewer_id = 70_001
    stub(AlchemistBoard, :member?, &(&1 == brewer_id))

    definition = usable_definition(@red_potion_id, "item_heal(ctx, hp: 40, sp: 20)")
    ScriptCompiler.compile_all!([definition])
    stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)

    for signature <- [
          nil,
          ItemCraft.signed(brewer_id + 1),
          ItemCraft.forged(:neutral, 0, brewer_id)
        ] do
      expect_potion_consumed()
      craft = if signature, do: ItemCraft.to_map(signature)
      state = put_in(state_with_potion().game_state.inventory[@red_potion_slot].craft, craft)

      assert {:noreply, committed} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert %{hp: 140, sp: 30} = committed.game_state.stats.current_state
    end
  end

  describe "handle_use_item/2 with a usable item" do
    test "raises HP, consumes one unit, and sends ItemUseResult{ok: true}" do
      ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])

      state = state_with_potion()
      definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.stats.current_state.hp == 150
      assert committed.game_state.inventory[@red_potion_slot].amount == 4

      assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{amount: 1}}}

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: true, reason: 0}}}
    end

    test "a rental potion heals on each use without spending it or changing its expiry" do
      stub_potion()
      reject(&InventoryOps.remove/4)
      state = state_with_potion()

      state =
        put_in(state.game_state.inventory[@red_potion_slot].expire_time, ~N[2099-01-01 00:00:00])

      assert {:noreply, first} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert {:noreply, second} = ItemHandler.handle_use_item(@red_potion_client_index, first)

      assert second.game_state.stats.current_state.hp == 200
      assert second.game_state.inventory == state.game_state.inventory
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: true}}}
      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "a used potion plays its effect to the area" do
      ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])
      definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      expect_potion_consumed()
      expect(SpecialEffect, :play, fn {:player, 1000}, :potion1, :area -> :ok end)

      assert {:noreply, _} =
               ItemHandler.handle_use_item(@red_potion_client_index, state_with_potion())
    end

    test "an item script reads the HP its own heal just restored" do
      source = "ctx = heal(ctx, hp: 50)\nheal(ctx, sp: hp(ctx))"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      state = state_with_potion()

      stub(Items, :by_id, fn @red_potion_id ->
        {:ok, usable_definition(@red_potion_id, source)}
      end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.stats.current_state.hp == 150
      assert committed.game_state.stats.current_state.sp == 160
    end

    test "a lethal heal kills through the session's death handling and still consumes the item" do
      source = "percent_heal(ctx, hp: -100, sp: -100)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      state =
        state_with_potion()
        |> update_in(
          [:game_state, Access.key!(:stats), Access.key!(:progression)],
          fn progression ->
            %{progression | base_exp: 0, job_exp: 0}
          end
        )
        |> put_in([:game_state, Access.key!(:view_range)], 14)
        |> then(&struct!(SessionState, &1))

      stub(Items, :by_id, fn @red_potion_id ->
        {:ok, usable_definition(@red_potion_id, source)}
      end)

      stub(CharacterPersistence, :update_character, fn 1000, _fields, _opts -> :ok end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.action_state == :dead
      assert committed.game_state.stats.current_state.hp == 0
      assert committed.game_state.stats.current_state.sp == 0
      assert committed.game_state.inventory[@red_potion_slot].amount == 4
    end

    test "Fly Wing consumes once, stages Teleport, then relocates on client cast" do
      source = "itemskill(ctx, 26, level: 1)"
      ScriptCompiler.compile_all!([item_def(@fly_wing_id, source)])

      state = Map.put(state_with_potion(@fly_wing_id), :pending_item_skill, nil)
      definition = %{usable_definition(@fly_wing_id, source) | type: :delay_consume}

      stub(Items, :by_id, fn @fly_wing_id -> {:ok, definition} end)
      stub(Cell, :random_traversable, fn "prontera" -> {:ok, {42, 77}} end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      expect(Broadcast, :to_player, fn 1000,
                                       %ItemSkillReady{skill_id: 26, level: 1, target_kind: :SELF} ->
        :ok
      end)

      expect(WarpHandler, :warp, fn session, "prontera", 42, 77 ->
        assert session.game_state.pending_warp == nil
        assert session.game_state.inventory[@red_potion_slot].amount == 4

        relocated = %{session.game_state | x: 42, y: 77, pending_map_load: :warp}
        {:ok, %{session | game_state: relocated}}
      end)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.x == 50
      assert committed.game_state.y == 50

      assert committed.pending_item_skill == %{
               skill_id: 26,
               level: 1,
               item_index: @red_potion_slot,
               item_nameid: @fly_wing_id,
               keep_requirement?: false
             }

      assert committed.game_state.inventory[@red_potion_slot].amount == 5

      assert {:instant, casted} =
               SkillInterpreter.begin_item_cast(committed.game_state, 26, 1, :self, fn gs ->
                 {:ok, inventory, _change} =
                   InventoryOps.remove(gs.character_id, gs.inventory, @red_potion_slot, 1)

                 {:ok, %{gs | inventory: inventory}}
               end)

      relocated = SkillHandler.drain_warp(%{committed | game_state: casted})
      assert relocated.game_state.x == 42
      assert relocated.game_state.y == 77
      assert relocated.game_state.pending_warp == nil
      assert relocated.game_state.inventory[@red_potion_slot].amount == 4
    end

    test "a no-consume item runs its effect, keeps the item and reports no removal" do
      ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])

      state = state_with_potion()

      definition =
        %{usable_definition(@red_potion_id, "heal(ctx, hp: 50)") | no_consume: true}

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.stats.current_state.hp == 150
      assert committed.game_state.inventory[@red_potion_slot].amount == 5
      refute_received {:send, :gameplay, {:item_removed, %ItemRemoved{}}}

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: true, reason: 0}}}
    end

    test "a no-consume item stages its skill with its slot and is never removed" do
      source = "itemskill(ctx, 26, level: 1)"
      ScriptCompiler.compile_all!([item_def(@fly_wing_id, source)])

      state = Map.put(state_with_potion(@fly_wing_id), :pending_item_skill, nil)
      definition = %{usable_definition(@fly_wing_id, source) | type: :usable, no_consume: true}

      stub(Items, :by_id, fn @fly_wing_id -> {:ok, definition} end)
      stub(Broadcast, :to_player, fn 1000, %ItemSkillReady{} -> :ok end)
      reject(&InventoryOps.remove/4)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.pending_item_skill == %{
               skill_id: 26,
               level: 1,
               item_index: @red_potion_slot,
               item_nameid: @fly_wing_id,
               keep_requirement?: false
             }

      assert committed.game_state.inventory[@red_potion_slot].amount == 5
      refute_received {:send, :gameplay, {:item_removed, %ItemRemoved{}}}
    end
  end

  describe "handle_use_item/2 with a delayed item" do
    test "a unitskilluseid script starts the cast once the item is spent" do
      source = "unitskilluseid(ctx, 6, level: 1)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      state = state_with_potion()

      stub(Items, :by_id, fn @red_potion_id ->
        {:ok, usable_definition(@red_potion_id, source)}
      end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      test_pid = self()

      expect(SkillHandler, :start_script_cast, fn state, 6, 1 ->
        send(test_pid, {:script_cast, state.game_state.inventory[@red_potion_slot].amount})
        state
      end)

      assert {:noreply, _committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:script_cast, 4}
      assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{amount: 1}}}
    end

    test "refuses a delayed item while the player sits" do
      source = "unitskilluseid(ctx, 6, level: 1)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      definition = %{usable_definition(@red_potion_id, source) | type: :delay_consume}
      state = put_in(state_with_potion().game_state.action_state, :sitting)

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)
      reject(&SkillHandler.start_script_cast/3)

      assert {:noreply, _} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 3}}}
      refute_received {:send, :gameplay, {:item_removed, %ItemRemoved{}}}
    end

    test "refuses a delayed item while a skill casts" do
      source = "unitskilluseid(ctx, 6, level: 1)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      definition = %{usable_definition(@red_potion_id, source) | type: :delay_consume}
      state = put_in(state_with_potion().game_state.casting, %{skill_id: 6})

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)
      reject(&SkillHandler.start_script_cast/3)

      assert {:noreply, _} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 3}}}
    end
  end

  describe "handle_use_item/2 with Falcon Flute" do
    test "equips the falcon and retains the delayed item in the player session" do
      {:ok, definition} = Items.by_id(12848)
      ScriptCompiler.compile_all!([definition])
      stub(Items, :by_id, fn 12848 -> {:ok, definition} end)

      state = state_with_potion(12848)
      state = put_in(state.game_state.stats.progression.learned_skills, %{127 => 1})

      expect(FalconHandler, :set_falcon, fn session, true ->
        {:ok, put_in(session.game_state.option, Option.id(:falcon))}
      end)

      reject(&InventoryOps.remove/4)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.option == Option.id(:falcon)
      assert committed.game_state.inventory[@red_potion_slot].amount == 5
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: true}}}
      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "does not consume the flute when equipping the falcon fails" do
      {:ok, definition} = Items.by_id(12848)
      ScriptCompiler.compile_all!([definition])
      stub(Items, :by_id, fn 12848 -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      state = state_with_potion(12848)
      state = put_in(state.game_state.stats.progression.learned_skills, %{127 => 1})

      expect(FalconHandler, :set_falcon, fn _session, true ->
        {:error, :falcon_skill_not_learned}
      end)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 stat recalculation" do
    test "commits post-script vitals and inventory without an unrelated full recalculation" do
      ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])

      state = state_with_potion()
      definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      reject(&StatusManager.recalculate_after_status_change/1)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.stats.current_state.hp == 150
      assert committed.game_state.inventory[@red_potion_slot].amount == 4
      assert committed.game_state.stats.derived_stats == state.game_state.stats.derived_stats
    end
  end

  describe "handle_use_item/2 with restrictions" do
    test "rejects a job-restricted consumable before its script runs" do
      source = "heal(ctx, hp: 50)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      definition = %{usable_definition(@red_potion_id, source) | jobs: [:mage]}
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert state.game_state.stats.current_state.hp == 100
      assert state.game_state.inventory[@red_potion_slot].amount == 5

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{
                          index: @red_potion_client_index,
                          ok: false,
                          reason: 3
                        }}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "refuses a consumable the map restricts without running or consuming it" do
      source = "heal(ctx, hp: 50)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      state = state_with_potion()

      stub(Items, :by_id, fn @red_potion_id ->
        {:ok, usable_definition(@red_potion_id, source)}
      end)

      stub(NoEquip, :restricted?, fn @red_potion_id, map ->
        assert map == state.game_state.map_name
        true
      end)

      reject(&InventoryOps.remove/4)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: false, reason: 5}}}
    end

    test "refuses a Dead Branch item on a nobranch or GvG map without running or consuming it" do
      source = "heal(ctx, hp: 50)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      state = state_with_potion()
      definition = %{usable_definition(@red_potion_id, source) | dead_branch: true}
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      for {nobranch?, gvg?} <- [{true, false}, {false, true}] do
        stub(MapFlags, :get, fn _map, flag -> flag == :nobranch and nobranch? end)
        stub(MapFlags, :gvg2?, fn _map -> gvg? end)

        assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

        assert_received {:send, :gameplay,
                         {:item_use_result,
                          %ItemUseResult{index: @red_potion_client_index, ok: false, reason: 3}}}
      end
    end

    test "uses a Dead Branch item on a map without nobranch or GvG" do
      source = "heal(ctx, hp: 50)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      state = state_with_potion()
      definition = %{usable_definition(@red_potion_id, source) | dead_branch: true}
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      stub(MapFlags, :get, fn _map, _flag -> false end)
      stub(MapFlags, :gvg2?, fn _map -> false end)

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
         {:reduced, @red_potion_slot, 4}}
      end)

      ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: true}}}
    end

    test "rejects class, gender, and level restrictions before scripts run" do
      source = "heal(ctx, hp: 50)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      state = state_with_potion()
      reject(&InventoryOps.remove/4)

      restrictions = [
        %{classes: [:upper]},
        %{gender: :female},
        %{equip_level_min: 11}
      ]

      Enum.each(restrictions, fn restriction ->
        definition = struct!(usable_definition(@red_potion_id, source), restriction)
        stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)

        assert {:noreply, ^state} =
                 ItemHandler.handle_use_item(@red_potion_client_index, state)

        assert_received {:send, :gameplay,
                         {:item_use_result,
                          %ItemUseResult{
                            index: @red_potion_client_index,
                            ok: false,
                            reason: 3
                          }}}
      end)

      assert state.game_state.stats.current_state.hp == 100
      assert state.game_state.inventory[@red_potion_slot].amount == 5
      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "rejects a restricted Homunculus consumable before dispatching its effect" do
      source = "homevolution(ctx)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])

      definition = %{usable_definition(@red_potion_id, source) | jobs: [:mage]}
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)
      reject(&ItemEffectHandler.handle/4)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{
                          index: @red_potion_client_index,
                          ok: false,
                          reason: 3
                        }}}

      refute_received {:send, :bulk, {:homunculus_private_state, _}}
    end
  end

  describe "handle_use_item/2 with staged Homunculus effects" do
    test "delegates exactly one effect using the original session" do
      ScriptCompiler.compile_all!([item_def(@red_potion_id, "homevolution(ctx)")])
      definition = usable_definition(@red_potion_id, "homevolution(ctx)")
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      expect(ItemEffectHandler, :handle, fn
        @red_potion_client_index, @red_potion_slot, :homunculus_evolution, ^state ->
          {:noreply, state}
      end)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)
    end

    @tag :capture_log
    test "rejects mixed player mutation before inventory or Homunculus persistence" do
      source = "ctx = heal(ctx, hp: 50)\nhomevolution(ctx)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      definition = usable_definition(@red_potion_id, source)
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)
      reject(&ItemEffectHandler.handle/4)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      refute_receive {:send, :gameplay, {:item_removed, _}}
      assert_receive {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
      refute_receive {:send, :bulk, {:homunculus_private_state, _}}
    end

    @tag :capture_log
    test "rejects a staged effect when the script halts" do
      source = ~s|ctx = homevolution(ctx)\nwarp(ctx, "nowhere", 0, 0)|
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      definition = usable_definition(@red_potion_id, source)
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      stub(WarpHandler, :warp, fn session, _map, _x, _y -> {:error, :map_not_found, session} end)
      reject(&InventoryOps.remove/4)
      reject(&ItemEffectHandler.handle/4)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_receive {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
      refute_receive {:send, _, _}
    end

    @tag :capture_log
    test "rejects a second staged effect before inventory or Homunculus persistence" do
      source = "ctx = homevolution(ctx)\nadd_homunculus_intimacy(ctx, 100)"
      ScriptCompiler.compile_all!([item_def(@red_potion_id, source)])
      definition = usable_definition(@red_potion_id, source)
      state = state_with_potion()
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)
      reject(&ItemEffectHandler.handle/4)

      assert {:noreply, ^state} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_receive {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
      refute_receive {:send, _, _}
    end
  end

  describe "handle_use_item/2 with a card" do
    test "opens target discovery without a use script or consumption" do
      card = %InventoryItem{id: 1, nameid: 4001, amount: 2}
      weapon = %InventoryItem{id: 2, nameid: 1101, amount: 1, identify: 1}

      card_definition = %ItemDefinition{
        id: 4001,
        aegis_name: "Poring_Card",
        name: "Poring Card",
        type: :card,
        locations: [:right_hand],
        on_use: nil
      }

      weapon_definition = %ItemDefinition{
        id: 1101,
        aegis_name: "Sword",
        name: "Sword",
        type: :weapon,
        locations: [:right_hand],
        slots: 1
      }

      stub(Items, :by_id, fn
        4001 -> {:ok, card_definition}
        1101 -> {:ok, weapon_definition}
      end)

      reject(&InventoryOps.remove/4)
      expect(PlayerState, :server_index, fn 2 -> 0 end)

      game_state = %{base_state() | inventory: %{0 => card, 4 => weapon}}
      state = %{connection_pid: self(), game_state: game_state}

      assert {:noreply, ^state} = ItemHandler.handle_use_item(2, state)

      assert_received {:send, :gameplay,
                       {:card_target_list, %CardTargetList{card_index: 2, equipment_indices: [6]}}}

      refute_received {:send, :gameplay, {:item_use_result, _}}
      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 with a non-usable item" do
    test "sends ItemUseResult{ok: false}, consumes nothing" do
      definition = %{usable_definition(@red_potion_id, nil) | on_use: nil}

      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      state = state_with_potion()

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: false}}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 with item use blocked by a status" do
    test "rejects a consumable without consuming it" do
      Aesir.TestEtsSetup.setup_ets_tables(%{})
      Registry.register_module(StatusActionFixture)
      :ok = StatusStorage.apply_status(:player, 1000, StatusActionFixture.id(), duration: 30_000)

      state = state_with_potion()
      definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert state.game_state.inventory[@red_potion_slot].amount == 5

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: false}}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 while busy" do
    for {label, busy} <- [
          {"trading", %{trade: %{pid: nil}}},
          {"vending", %{vending_shop: %{shop_id: "item-fixture"}}},
          {"in a chat room", %{waiting_room: 7}}
        ] do
      @busy busy
      test "a player #{label} gets the busy notice and no result" do
        reject(&InventoryOps.remove/4)
        state = busy(state_with_potion(), @busy)

        assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

        assert_received {:send, :gameplay,
                         {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

        refute_received {:send, _, {:item_use_result, _}}
      end
    end

    @tag game_mode: :pre_renewal
    test "a trade inside an NPC dialog is left to the dialog's checks" do
      stub_potion()
      expect_potion_consumed()

      state =
        state_with_potion()
        |> busy(%{trade: %{pid: nil}})
        |> Map.put(:interaction_lock, {self(), make_ref(), 0x5000_0001})

      assert {:noreply, committed} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert committed.game_state.inventory[@red_potion_slot].amount == 4
      refute_received {:send, :gameplay, {:system_notice, _}}
    end
  end

  describe "handle_use_item/2 during a progress bar" do
    for mode <- [:renewal, :pre_renewal] do
      @tag game_mode: mode
      test "#{mode}: cancels the bar, uses nothing and sends no busy notice" do
        reject(&InventoryOps.remove/4)

        state =
          state_with_potion()
          |> Map.merge(%{
            interaction_lock: {self(), make_ref(), 0x5000_0001},
            npc_item_flag: true
          })
          |> SessionState.hold_progress_bar(0x5000_0001, 5)

        assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

        assert_received {:send, :world,
                         {:progress_bar_abort, %ProgressBarAbort{npc_id: 0x5000_0001}}}

        assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
        refute_received {:send, :gameplay, {:system_notice, _}}
      end
    end

    @tag game_mode: :renewal
    test "an empty slot in a refusing dialog still gets the busy notice first" do
      state = Map.put(state_with_potion(), :interaction_lock, {self(), make_ref(), 0x5000_0001})

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index + 1, state)

      assert_received {:send, :gameplay,
                       {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 4}}}
    end
  end

  defp busy(state, %{trade: trade}), do: Map.put(state, :trade, trade)

  defp busy(state, fields),
    do: Map.update!(state, :game_state, &Map.merge(&1, fields))

  describe "handle_use_item/2 in an NPC dialog" do
    @describetag game_mode: :renewal
    test "renewal refuses item use by default, with the busy notice before the result" do
      reject(&InventoryOps.remove/4)
      state = Map.put(state_with_potion(), :interaction_lock, {self(), make_ref(), 0x5000_0001})
      stub_potion()

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 4}}}
    end

    test "renewal allows item use once the script enables it" do
      stub_potion()
      expect_potion_consumed()

      state =
        Map.merge(state_with_potion(), %{
          interaction_lock: {self(), make_ref(), 0x5000_0001},
          npc_item_flag: true
        })

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.inventory[@red_potion_slot].amount == 4
    end

    test "a new dialog starts from the default, whatever an earlier script set" do
      reject(&InventoryOps.remove/4)
      stub_potion()

      state =
        state_with_potion()
        |> Map.put(:npc_item_flag, true)
        |> SessionState.hold_npc_dialog({self(), make_ref(), 0x5000_0001})

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
    end

    test "a held work flag refuses item use even when the script enables it" do
      reject(&InventoryOps.remove/4)
      stub_potion()

      state =
        Map.merge(state_with_potion(), %{
          interaction_lock: {self(), make_ref(), 0x5000_0001},
          npc_item_flag: true,
          pending_skill_menu: %{kind: :OPTIONS}
        })

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
    end

    test "a skill-staged dialog is the skill's menu, not an NPC dialog" do
      stub_potion()
      expect_potion_consumed()

      state =
        Map.merge(state_with_potion(), %{
          interaction_lock: {self(), make_ref(), 0x6000_0000},
          npc_item_flag: false
        })

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.inventory[@red_potion_slot].amount == 4
    end
  end

  describe "handle_use_item/2 in a pre-renewal NPC dialog" do
    @describetag game_mode: :pre_renewal
    test "allows item use by default" do
      stub_potion()
      expect_potion_consumed()
      state = Map.put(state_with_potion(), :interaction_lock, {self(), make_ref(), 0x5000_0001})

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.inventory[@red_potion_slot].amount == 4
    end

    test "refuses item use the script disables, without a notice" do
      reject(&InventoryOps.remove/4)
      stub_potion()
      state = in_item_refusing_dialog(state_with_potion())

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false}}}
      refute_received {:send, :gameplay, {:system_notice, _}}
    end
  end

  describe "handle_use_item/2 with item use disabled (script disable_items)" do
    test "rejects card discovery with the existing disabled result and consumes nothing" do
      card = %InventoryItem{id: 1, nameid: 4001, amount: 1}

      definition = %ItemDefinition{
        id: 4001,
        aegis_name: "Poring_Card",
        name: "Poring Card",
        type: :card,
        locations: [:right_hand]
      }

      stub(Items, :by_id, fn 4001 -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      game_state = %{base_state() | inventory: %{0 => card}}
      state = in_item_refusing_dialog(%{connection_pid: self(), game_state: game_state})

      assert {:noreply, ^state} = ItemHandler.handle_use_item(2, state)

      assert_received {:send, :gameplay,
                       {:item_use_result, %ItemUseResult{index: 2, ok: false, reason: 4}}}

      refute_received {:send, :gameplay, {:card_target_list, _}}
      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "rejects the request, sends ItemUseResult{ok: false}, consumes nothing" do
      definition = usable_definition(@red_potion_id, ~s|heal(ctx, hp: 45, sp: 0)|)
      stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      state = in_item_refusing_dialog(%{state_with_potion() | game_state: base_state()})

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: false}}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 with an effect that ends the script" do
    test "sends ItemUseResult{ok: false}, consumes nothing" do
      source = "throw({:script_end, %{ctx | status: {:error, :injected_stop}}})"
      ScriptCompiler.compile_all!([item_def(@warp_item_id, source)])

      definition = usable_definition(@warp_item_id, source)
      stub(Items, :by_id, fn @warp_item_id -> {:ok, definition} end)
      reject(&InventoryOps.remove/4)

      state = state_with_potion(@warp_item_id)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{index: @red_potion_client_index, ok: false}}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end
  end

  describe "handle_use_item/2 with an effect that fails" do
    @describetag :capture_log

    test "the script goes on and the item is used and consumed" do
      warp_source = ~s|warp(ctx, "nowhere", 0, 0)|
      ScriptCompiler.compile_all!([item_def(@warp_item_id, warp_source)])

      definition = usable_definition(@warp_item_id, warp_source)
      stub(Items, :by_id, fn @warp_item_id -> {:ok, definition} end)
      stub(WarpHandler, :warp, fn session, _map, _x, _y -> {:error, :map_not_found, session} end)
      expect_potion_consumed()

      state = state_with_potion(@warp_item_id)

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert committed.game_state.inventory[@red_potion_slot].amount == 4
    end
  end

  describe "handle_use_item/2 with pet scripts" do
    @apple 619
    @incubator 643
    @poring_egg 9001

    test "a taming item is spent before its catch starts" do
      stub_pet_item(@apple, "catchpet(ctx)")
      stub(MapFlags, :get, fn "prontera", _flag -> false end)
      expect_potion_consumed()

      assert {:noreply, committed} =
               ItemHandler.handle_use_item(@red_potion_client_index, pet_session(@apple))

      assert committed.pet_runtime.catch_process == %{lure_id: @apple, flag: 0}
      assert committed.game_state.inventory[@red_potion_slot].amount == 4
      assert sent_tags() == [:item_removed, :item_use_result, :pet_catch_start]
    end

    @tag :capture_log
    test "a taming item whose removal fails starts no catch" do
      stub_pet_item(@apple, "catchpet(ctx)")
      stub(MapFlags, :get, fn "prontera", _flag -> false end)
      expect(InventoryOps, :remove, fn 1000, _inventory, 0, 1 -> {:error, :inventory_failure} end)
      state = pet_session(@apple)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)
      assert sent_tags() == [:item_use_result]
    end

    test "a taming item on a nopetcapture map is refused with message 669 and kept" do
      stub_pet_item(@apple, "catchpet(ctx)")
      stub(MapFlags, :get, fn "prontera", :nopetcapture -> true end)
      reject(&InventoryOps.remove/4)
      state = pet_session(@apple)

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, _channel,
                       {:chat_notice, %ChatNotice{text: "You can't catch any pet on this map."}}}

      assert_received {:send, :gameplay, {:item_use_result, %ItemUseResult{ok: false, reason: 3}}}

      refute_received {:send, :gameplay, {:pet_catch_start, _}}
    end

    test "a pet incubator is spent and opens the egg list" do
      stub_pet_item(@incubator, "birthpet(ctx)")

      expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
        {:ok, Map.delete(inventory, @red_potion_slot), {:removed, @red_potion_slot}}
      end)

      state = pet_session(@incubator)
      egg = %InventoryItem{id: 2, nameid: @poring_egg, amount: 1}
      state = put_in(state.game_state.inventory[1], egg)

      assert {:noreply, committed} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert SkillMenuHandler.pet_egg_offer?(committed)
      assert_received {:send, :gameplay, {:pet_egg_list, %PetEggList{indexes: [3]}}}
      assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{amount: 1}}}
    end
  end

  describe "handle_use_item/2 with an empty slot" do
    test "sends ItemUseResult{ok: false} without crashing" do
      reject(&Items.by_id/1)
      reject(&InventoryOps.remove/4)

      state = %{connection_pid: self(), game_state: %{base_state() | inventory: %{}}}

      assert {:noreply, ^state} = ItemHandler.handle_use_item(@red_potion_client_index, state)

      assert_received {:send, :gameplay,
                       {:item_use_result,
                        %ItemUseResult{
                          index: @red_potion_client_index,
                          ok: false,
                          reason: 1
                        }}}
    end
  end

  describe "packet dispatch" do
    test "a UseItem packet dispatches to the handler with the client index" do
      state = %{game_state: %PlayerState{character_id: 1000}}

      expect(ItemHandler, :handle_use_item, fn @red_potion_client_index, st ->
        {:noreply, st}
      end)

      assert {:noreply, ^state} =
               PacketHandler.handle_message(%UseItem{index: @red_potion_client_index}, state)
    end
  end

  defp stub_pet_item(item_id, source) do
    ScriptCompiler.compile_all!([item_def(item_id, source)])
    definition = %{usable_definition(item_id, source) | type: :usable}

    stub(Items, :by_id, fn
      ^item_id -> {:ok, definition}
      id -> call_original(Items, :by_id, [id])
    end)
  end

  defp pet_session(nameid) do
    %{connection_pid: pid, game_state: game_state} = state_with_potion(nameid)
    %SessionState{connection_pid: pid, game_state: game_state}
  end

  defp sent_tags do
    receive do
      {:send, :gameplay, {tag, _message}} -> [tag | sent_tags()]
    after
      0 -> []
    end
  end

  defp stub_potion do
    ScriptCompiler.compile_all!([item_def(@red_potion_id, "heal(ctx, hp: 50)")])
    definition = usable_definition(@red_potion_id, "heal(ctx, hp: 50)")
    stub(Items, :by_id, fn @red_potion_id -> {:ok, definition} end)
  end

  defp expect_potion_consumed do
    expect(InventoryOps, :remove, fn 1000, inventory, @red_potion_slot, 1 ->
      {:ok, %{@red_potion_slot => %{inventory[@red_potion_slot] | amount: 4}},
       {:reduced, @red_potion_slot, 4}}
    end)
  end

  defp in_item_refusing_dialog(state),
    do:
      Map.merge(state, %{
        interaction_lock: {self(), make_ref(), 0x5000_0001},
        npc_item_flag: false
      })

  defp state_with_potion(nameid \\ @red_potion_id) do
    item = %InventoryItem{id: 1, nameid: nameid, amount: 5}
    inventory = %{@red_potion_slot => item}

    %{connection_pid: self(), game_state: %{base_state() | inventory: inventory}}
  end

  defp base_state do
    %PlayerState{
      character_id: 1000,
      account_id: 2000,
      sex: "M",
      x: 50,
      y: 50,
      map_name: "prontera",
      stats: stats(),
      inventory: %{}
    }
  end

  defp stats do
    %Aesir.ZoneServer.Unit.Player.Stats{
      base_stats: %{vit: 0, int: 0},
      current_state: %Aesir.ZoneServer.Unit.Stats.CurrentState{hp: 100, sp: 10},
      derived_stats: %Aesir.ZoneServer.Unit.Stats.DerivedStats{
        max_hp: 500,
        max_sp: 200,
        aspd: 150
      },
      modifiers: %{equipment: %{}, status_effects: %{}, job_bonuses: %{}, passive: %{}},
      progression: %Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression{
        base_level: 10,
        job_level: 3,
        job_id: 0
      }
    }
  end

  defp item_def(id, on_use) do
    %ItemDefinition{id: id, aegis_name: "Item_#{id}", name: "Item #{id}", on_use: on_use}
  end

  defp usable_definition(id, on_use) do
    %ItemDefinition{
      id: id,
      aegis_name: "Item_#{id}",
      name: "Item #{id}",
      type: :healing,
      on_use: on_use
    }
  end
end
