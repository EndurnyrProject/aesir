defmodule Aesir.ZoneServer.Unit.Player.Handlers.ItemEquipActionBlockTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.EquipItem
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.SystemNotice
  alias Aesir.Net.UnequipItem
  alias Aesir.Net.UnequipResult
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UseItem
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.ItemHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RentalExpiry
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  test "blocked item use sends the busy notice without consuming the item or sending a result" do
    inventory = %{0 => %InventoryItem{nameid: 501, amount: 5, identify: 1}}
    player = build(:player_state, action_blocks: 0x008, inventory: inventory)
    state = build(:session_state, game_state: player)

    {:noreply, returned} = ItemHandler.handle_use_item(2, state)

    assert_received {:send, :gameplay,
                     {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY}}}

    assert returned.game_state.inventory == inventory
    refute_received {:send, :gameplay, {:item_removed, _}}
    refute_received {:send, :gameplay, {:item_use_result, _}}
  end

  for {item_use, action_blocks} <- [{"blocked", 0x008}, {"unblocked", 0}] do
    test "dead player with #{item_use} item use only resends the death notification" do
      Aesir.TestEtsSetup.setup_ets_tables(%{})
      observer = build(:player_state).character_id
      SpatialIndex.add_player(observer, 151, 150, "prontera")
      inventory = %{0 => %InventoryItem{nameid: 501, amount: 5, identify: 1}}

      player =
        build(:player_state,
          action_state: :dead,
          action_blocks: unquote(action_blocks),
          inventory: inventory
        )

      state = build(:session_state, game_state: player)
      stub(UnitRegistry, :get_player_pid, fn ^observer -> {:ok, self()} end)

      {:noreply, returned} = PacketHandler.handle_message(%UseItem{index: 2}, state)

      gid = player.character_id
      reason = DespawnReason.died()
      assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^gid, reason: ^reason}}}
      assert returned.game_state.inventory == inventory
      refute_received {:send, _, _}
      refute_received {:"$gen_cast", {:send_packet, _}}
    end
  end

  test "a worn rental expires with an NPC shop open and client equipment changes blocked" do
    Aesir.TestEtsSetup.setup_ets_tables(%{})

    rental = %InventoryItem{
      nameid: 1101,
      amount: 1,
      identify: 1,
      equip: 2,
      expire_time: ~N[2026-08-10 11:59:59]
    }

    player =
      build(:player_state,
        action_blocks: 0x400,
        inventory: %{0 => rental},
        stats: %{progression: %{base_level: 1, job_level: 1}}
      )

    state = build(:session_state, game_state: player, npc_shop: 0x5800_0001)
    :ok = UnitRegistry.register_player(player, self())

    stub(InventoryOps, :apply_change, fn _id, _old, new, _change -> {:ok, new} end)

    stub(InventoryOps, :remove, fn _id, %{0 => %InventoryItem{equip: 0}}, 0, 1 ->
      {:ok, %{}, {:removed, 0}}
    end)

    updated = RentalExpiry.sweep(state, ~N[2026-08-10 12:00:00])

    assert updated.game_state.inventory == %{}
    assert updated.game_state.action_blocks == 0x400
    assert_received {:send, :gameplay, {:unequip_result, %UnequipResult{index: 2, result: 0}}}
    assert_received {:send, :gameplay, {:item_removed, %ItemRemoved{index: 2, amount: 1}}}
  end

  test "client equip ignores an invalid index before checking the equipment block" do
    state = build(:session_state, game_state: build(:player_state, action_blocks: 0x400))

    assert {:noreply, ^state} = PacketHandler.handle_message(%EquipItem{index: 1}, state)
    refute_received {:send, :gameplay, {:system_notice, _}}
  end

  test "blocked equip and unequip send the cannot-equip notice even with storage open" do
    inventory = %{
      0 => %InventoryItem{nameid: 1101, amount: 1, identify: 1},
      1 => %InventoryItem{nameid: 1101, amount: 1, identify: 1, equip: 2}
    }

    for storage <- [nil, %{}] do
      player = build(:player_state, action_blocks: 0x400, inventory: inventory, storage: storage)
      state = build(:session_state, game_state: player)

      {:noreply, after_equip} =
        PacketHandler.handle_message(%EquipItem{index: 2, position: 2}, state)

      assert_received {:send, :gameplay,
                       {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_CAN_NOT_EQUIP_ITEM}}}

      assert after_equip.game_state.inventory == inventory
      refute_received {:send, :gameplay, {:equip_result, _}}

      {:noreply, after_unequip} = PacketHandler.handle_message(%UnequipItem{index: 3}, state)

      assert_received {:send, :gameplay,
                       {:system_notice, %SystemNotice{id: :SYSTEM_NOTICE_ID_CAN_NOT_EQUIP_ITEM}}}

      assert after_unequip.game_state.inventory == inventory
      refute_received {:send, :gameplay, {:unequip_result, _}}
    end
  end
end
