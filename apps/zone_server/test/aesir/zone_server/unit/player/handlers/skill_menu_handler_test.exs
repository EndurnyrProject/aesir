defmodule Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandlerTest do
  use ExUnit.Case, async: true
  import Mimic

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.ProductionResult
  alias Aesir.Net.SkillMenu
  alias Aesir.Net.SkillMenuReply
  alias Aesir.ZoneServer.Mmo.ItemManagement.Production.Produce
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  setup :set_mimic_from_context
  setup :verify_on_exit!

  # SA_AUTOSPELL, one of the two Sage menus this transport exists for. An
  # accepted reply routes into its real Skill.Menu implementation, so the ids
  # here are its real bolts (Fire/Cold/Lightning Bolt).
  @src_skill 279
  @entry_ids [19, 14, 20]

  describe "open/5" do
    test "sends the offer to the client and records it as the pending menu" do
      state = SkillMenuHandler.open(build_state(), @src_skill, :SKILLS, @entry_ids, 3)

      assert_receive {:send, :world,
                      {:skill_menu,
                       %SkillMenu{src_skill_id: @src_skill, kind: :SKILLS, entry_ids: @entry_ids}}}

      assert state.pending_skill_menu == %{
               skill_id: @src_skill,
               kind: :SKILLS,
               entry_ids: @entry_ids,
               level: 3
             }
    end

    test "does not replace a pending skill text prompt" do
      pending = %{request_id: 42}
      state = Map.put(build_state(), :pending_skill_text_input, pending)

      assert SkillMenuHandler.open(state, @src_skill, :SKILLS, @entry_ids, 3) == state
      refute_receive {:send, _, {:skill_menu, _}}
    end
  end

  test "the cart picker does not hold a work lock and cancellation clears it" do
    state =
      SkillMenuHandler.open(build_state(), 154, :OPTIONS, [1], 1, context: %{nonblocking: true})

    refute Aesir.ZoneServer.Unit.Player.SessionState.work_in_progress?(state)
    reply = %SkillMenuReply{src_skill_id: 154, cancel: true}
    assert {:noreply, %{pending_skill_menu: nil}} = SkillMenuHandler.handle_reply(reply, state)
  end

  test "Teleport cancellation closes the destination menu and ignores a late reply" do
    state = SkillMenuHandler.open(build_state(), 26, :OPTIONS, [1, 2], 2)
    assert Aesir.ZoneServer.Unit.Player.SessionState.work_in_progress?(state)

    assert {:noreply, cleared} =
             SkillMenuHandler.handle_reply(%SkillMenuReply{src_skill_id: 26, cancel: true}, state)

    assert cleared.pending_skill_menu == nil
    assert cleared.game_state.pending_warp == nil

    assert {:noreply, ^cleared} =
             SkillMenuHandler.handle_reply(
               %SkillMenuReply{src_skill_id: 26, selected_id: 2},
               cleared
             )
  end

  describe "open_produce/2" do
    test "offers the producible products under menu id 0 with the trigger as level" do
      state = SkillMenuHandler.open_produce(produce_state([{998, 2}]), 1)

      assert_receive {:send, :world,
                      {:skill_menu, %SkillMenu{src_skill_id: 0, kind: :ITEMS, entry_ids: [1101]}}}

      assert state.pending_skill_menu == %{skill_id: 0, kind: :ITEMS, entry_ids: [1101], level: 1}
    end

    test "an empty list is still sent and leaves the open menu in place" do
      pending = %{skill_id: @src_skill, kind: :SKILLS, entry_ids: @entry_ids, level: 3}
      state = %{produce_state([]) | pending_skill_menu: pending}

      assert SkillMenuHandler.open_produce(state, 1) == state

      assert_receive {:send, :world,
                      {:skill_menu, %SkillMenu{src_skill_id: 0, kind: :ITEMS, entry_ids: []}}}
    end

    test "nothing is sent while a production list is open" do
      pending = %{skill_id: 0, kind: :ITEMS, entry_ids: [1101], level: 1}
      state = %{produce_state([{998, 2}]) | pending_skill_menu: pending}

      assert SkillMenuHandler.open_produce(state, 2) == state
      refute_receive {:send, _, {:skill_menu, _}}
    end
  end

  describe "handle_reply/2 on a production list" do
    test "re-checks a product outside the listed ids instead of dropping it" do
      pending = %{skill_id: 0, kind: :ITEMS, entry_ids: [], level: 1}
      state = %{produce_state([{998, 2}]) | pending_skill_menu: pending}
      game_state = state.game_state

      expect(Produce, :on_menu_reply, fn ^game_state, %{id: 1101, extras: []}, 1, _context ->
        {:silent, game_state}
      end)

      reply = %SkillMenuReply{src_skill_id: 0, selected_id: 1101, extra_ids: []}
      assert {:noreply, %{pending_skill_menu: nil}} = SkillMenuHandler.handle_reply(reply, state)
    end

    test "a reply while trading fails with the skill being cast, else with no skill" do
      pending = %{skill_id: 0, kind: :ITEMS, entry_ids: [1101], level: 1}
      state = %{produce_state([{998, 2}]) | pending_skill_menu: pending} |> Map.put(:trade, %{})
      reply = %SkillMenuReply{src_skill_id: 0, selected_id: 1101, extra_ids: []}
      test_pid = self()

      stub(SkillHandler, :report_cast_failure, fn skill_id, 1, reason ->
        send(test_pid, {:failed, skill_id, reason})
        :ok
      end)

      assert {:noreply, %{pending_skill_menu: nil}} = SkillMenuHandler.handle_reply(reply, state)
      assert_received {:failed, 0, :skill_failed}

      casting = put_in(state.game_state.casting, %{skill_id: 28})
      assert {:noreply, _cleared} = SkillMenuHandler.handle_reply(reply, casting)
      assert_received {:failed, 28, :skill_failed}
    end
  end

  describe "handle_reply/2 with a matching pending menu" do
    test "accepts an offered id, runs the skill, and clears the pending menu" do
      state = pending_state()
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, _params -> :ok end)

      assert {:noreply, new_state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 14},
                 state
               )

      assert new_state.pending_skill_menu == nil
    end

    # A cancel must not reach the skill: nothing is armed and no SP moves.
    test "a cancel does not run the skill" do
      reject(&StatusInterpreter.apply_status/4)

      assert {:noreply, _} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, cancel: true},
                 pending_state()
               )
    end

    test "an id outside the offered set does not run the skill" do
      reject(&StatusInterpreter.apply_status/4)

      assert {:noreply, _} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 999},
                 pending_state()
               )
    end

    test "cancels silently on cancel: true" do
      state = pending_state()

      assert {:noreply, new_state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, cancel: true},
                 state
               )

      assert new_state.pending_skill_menu == nil
      refute_receive {:send, _, _}
    end

    # INVENTORY_SLOTS menus offer raw container keys and those start at 0, so id 0
    # must be judged by the offered set like any other id instead of being read as
    # a cancel. The accepted-slot-0 half of this lives in the MC_IDENTIFY
    # integration test, which has a real inventory to select from.
    test "selection id 0 is dropped when it was not offered" do
      reject(&StatusInterpreter.apply_status/4)
      state = pending_state()

      assert {:noreply, ^state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 0},
                 state
               )
    end
  end

  describe "handle_reply/2 drops invalid replies" do
    test "drops a reply when no menu is pending, leaving the session alone" do
      state = build_state()

      assert {:noreply, ^state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 14},
                 state
               )
    end

    test "drops a reply for a different skill, keeping the pending menu" do
      state = pending_state()

      assert {:noreply, ^state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: 381, selected_id: 14},
                 state
               )

      assert state.pending_skill_menu.skill_id == @src_skill
    end

    test "drops a selection that was never offered, keeping the pending menu" do
      state = pending_state()

      assert {:noreply, ^state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 999},
                 state
               )

      assert state.pending_skill_menu.entry_ids == @entry_ids
    end

    test "a stale cancel for a different skill does not clear the pending menu" do
      state = pending_state()

      assert {:noreply, ^state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: 381, cancel: true},
                 state
               )
    end
  end

  # SA_CREATECON is the menu skill whose reply mutates the inventory rather than
  # applying a status, so the reply path has to write those changes through the
  # same way a cast's `commit_cast` does. Without the drain the brewed converter
  # exists only in memory: it is never persisted and the client is never told.
  describe "handle_reply/2 drains the inventory a skill staged" do
    test "persists the consumed materials and notifies the granted converter" do
      expect(InventoryOps, :add, fn _char_id, inventory, _stats, item_def, amount ->
        {:ok, new_inventory, change} = Inventory.add(inventory, item_def, amount)
        {:ok, new_inventory, change}
      end)

      expect(InventoryOps, :apply_change, 2, fn _char_id, _old, new_inventory, _change ->
        {:ok, new_inventory}
      end)

      expect(InventoryManager, :notify_added, fn _pid, _inventory, _change -> :ok end)

      assert {:noreply, new_state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: 1007, selected_id: 12_114},
                 createcon_state()
               )

      assert new_state.game_state.pending_inventory_persist == []
      assert new_state.game_state.pending_inventory_notify == []
    end
  end

  describe "handle_reply/2 drains a staged production result" do
    test "sends and clears a staged result after accepting the selection" do
      state = pending_state()
      result = %{success: false, item_id: 1_105}
      game_state = %{state.game_state | pending_production_result: result}
      state = %{state | game_state: game_state}

      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, _params -> :ok end)

      assert {:noreply, new_state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{
                   src_skill_id: @src_skill,
                   selected_id: 14,
                   extra_ids: [994, 1_000, 1_000]
                 },
                 state
               )

      assert_receive {:send, :world,
                      {:production_result, %ProductionResult{success: false, item_id: 1_105}}}

      assert new_state.game_state.pending_production_result == nil
    end

    test "sends every staged result in order when several were staged" do
      game_state = %{
        pending_state().game_state
        | pending_production_result: [
            %{success: true, item_id: 970},
            %{success: false, item_id: 7136}
          ]
      }

      drained = SkillMenuHandler.drain_production_result(self(), game_state)

      {:messages, messages} = Process.info(self(), :messages)

      assert [970, 7136] =
               for(
                 {:send, _, {:production_result, %ProductionResult{item_id: id}}} <- messages,
                 do: id
               )

      assert drained.pending_production_result == nil
    end

    test "sends nothing when no production result was staged" do
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, _params -> :ok end)

      assert {:noreply, new_state} =
               SkillMenuHandler.handle_reply(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 14},
                 pending_state()
               )

      refute_receive {:send, :world, {:production_result, _}}
      assert new_state.game_state.pending_production_result == nil
    end
  end

  describe "PacketHandler routing" do
    test "routes an injected SkillMenuReply to the pending-menu handler" do
      state = pending_state()
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, _params -> :ok end)

      assert {:noreply, new_state} =
               PacketHandler.handle_message(
                 %SkillMenuReply{src_skill_id: @src_skill, selected_id: 20},
                 state
               )

      assert new_state.pending_skill_menu == nil
    end
  end

  describe "clear/1" do
    test "drops the pending menu and is a no-op when none is pending" do
      assert SkillMenuHandler.clear(pending_state()).pending_skill_menu == nil
      assert SkillMenuHandler.clear(build_state()).pending_skill_menu == nil
    end
  end

  defp createcon_state do
    inventory = %{
      0 => %InventoryItem{nameid: 7433, amount: 1, equip: 0},
      1 => %InventoryItem{nameid: 990, amount: 1, equip: 0}
    }

    state = build_state()

    %{
      state
      | game_state: %{state.game_state | inventory: inventory},
        pending_skill_menu: %{skill_id: 1007, kind: :ITEMS, entry_ids: [12_114], level: 1}
    }
  end

  defp pending_state do
    %{
      build_state()
      | pending_skill_menu: %{
          skill_id: @src_skill,
          kind: :SKILLS,
          entry_ids: @entry_ids,
          level: 3
        }
    }
  end

  defp produce_state(items) do
    stats =
      %Character{class: 10, base_level: 99, job_level: 70}
      |> Stats.from_character()
      |> put_in([Access.key!(:progression), Access.key!(:learned_skills)], %{99 => 1})

    inventory =
      items
      |> Enum.with_index()
      |> Map.new(fn {{id, amount}, index} ->
        {index, %InventoryItem{nameid: id, amount: amount, identify: 1}}
      end)

    %{
      build_state()
      | game_state: %PlayerState{character_id: 1, stats: stats, inventory: inventory}
    }
  end

  defp build_state do
    %{
      game_state: %PlayerState{
        character_id: 1,
        map_name: "prontera",
        stats: %{progression: %{learned_skills: %{19 => 10, 14 => 10, 20 => 10}}}
      },
      connection_pid: self(),
      pending_skill_menu: nil
    }
  end
end
