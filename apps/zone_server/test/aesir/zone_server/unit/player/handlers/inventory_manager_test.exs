defmodule Aesir.ZoneServer.Unit.Player.Handlers.InventoryManagerTest do
  use Aesir.DataCase, async: true

  @moduletag :capture_log

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.ItemAddFailed
  alias Aesir.Net.UnequipResult
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @sword 1101

  setup :setup_ets_tables

  setup do
    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: "testuser",
        userid: "testuser",
        user_pass: "password",
        email: "test@test.com"
      })
      |> Repo.insert()

    {:ok, character} =
      %Character{}
      |> Character.changeset(%{
        account_id: account.id,
        char_num: 0,
        name: "TestChar",
        class: 1,
        base_level: 99,
        str: 10,
        agi: 10,
        vit: 10,
        int: 10,
        dex: 10,
        luk: 10
      })
      |> Repo.insert()

    %{character: character, stats: Stats.from_character(character)}
  end

  test "persists an unidentified pickup and reloads it", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    assert {:ok, %{game_state: %{inventory: %{0 => %InventoryItem{identify: 0}}}}} =
             InventoryManager.handle_give_item(item_def, 1, state(char.id, stats), false)

    assert [%InventoryItem{nameid: @sword, identify: 0}] = Persistence.load_inventory(char.id)
  end

  test "persists an identified pickup and reloads it", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    assert {:ok, %{game_state: %{inventory: %{0 => %InventoryItem{identify: 1}}}}} =
             InventoryManager.handle_give_item(item_def, 1, state(char.id, stats), true)

    assert [%InventoryItem{nameid: @sword, identify: 1}] = Persistence.load_inventory(char.id)
  end

  test "standard item grants remain identified", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    assert {:ok, %{game_state: %{inventory: %{0 => %InventoryItem{identify: 1}}}}} =
             InventoryManager.handle_give_item(item_def, 1, state(char.id, stats))

    assert [%InventoryItem{nameid: @sword, identify: 1}] = Persistence.load_inventory(char.id)
  end

  test "bound item grants preserve their identify and bound values", %{
    character: char,
    stats: stats
  } do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    assert {:ok, %{game_state: %{inventory: %{0 => %InventoryItem{identify: 0, bound: 2}}}}} =
             InventoryManager.handle_give_item(item_def, 1, state(char.id, stats), false, 2)

    assert [%InventoryItem{nameid: @sword, identify: 0, bound: 2}] =
             Persistence.load_inventory(char.id)
  end

  test "persists item attributes supplied through opts", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)
    expire_time = ~N[2026-08-11 12:00:00]
    random_options = [%{id: 1, value: 10, param: 2}]

    assert {:ok, %{game_state: %{inventory: %{0 => item}}}} =
             InventoryManager.handle_give_item(item_def, 1, state(char.id, stats), %{
               expire_time: expire_time,
               refine: 5,
               card0: 1234,
               random_options: random_options
             })

    assert %InventoryItem{
             expire_time: ^expire_time,
             refine: 5,
             card0: 1234,
             random_options: ^random_options,
             identify: 1
           } = item
  end

  test "opts grant leaves a full inventory unchanged", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    full_inventory =
      for index <- 0..99, into: %{} do
        {index, %InventoryItem{nameid: -index - 1, amount: 1}}
      end

    session = state(char.id, stats)
    session = %{session | game_state: %{session.game_state | inventory: full_inventory}}

    assert {:error, :inventory_full, ^session} =
             InventoryManager.handle_give_item(item_def, 1, session, %{
               expire_time: ~N[2026-08-11 12:00:00]
             })

    assert [] = Persistence.load_inventory(char.id)
  end

  test "reports an add refusal to the client", %{character: char, stats: stats} do
    {:ok, item_def} = ItemManagement.get_item_by_id(@sword)

    full_inventory =
      Map.new(0..99, fn index ->
        {index, %InventoryItem{nameid: -index - 1, amount: 1}}
      end)

    session = state(char.id, stats)
    session = %{session | game_state: %{session.game_state | inventory: full_inventory}}

    assert {:error, :inventory_full, ^session} =
             InventoryManager.handle_give_item(item_def, 1, session)

    assert_received {:send, :gameplay,
                     {:item_add_failed, %ItemAddFailed{result: :ITEM_ADD_RESULT_OVERITEM}}}
  end

  test "loading the inventory puts the worn items on in the character's map", %{
    character: char,
    stats: stats
  } do
    {:ok, worn} = Persistence.insert_item(char.id, %{nameid: @sword, amount: 1, equip: 2})
    game_state = %{state(char.id, stats).game_state | map_name: "gef_fild10"}

    assert {:ok, %{stats: %{worn_items: [row]}}} =
             InventoryManager.load_character_inventory(char, game_state)

    assert %{id: id, equipped_on: "gef_fild10"} = row
    assert id == worn.id
  end

  test "purges expired rentals while loading inventory", %{character: char, stats: stats} do
    now = NaiveDateTime.utc_now()
    expired_at = NaiveDateTime.add(now, -1, :second)
    expires_at = NaiveDateTime.add(now, 1, :day)

    {:ok, expired} =
      Persistence.insert_item(char.id, %{nameid: @sword, amount: 1, expire_time: expired_at})

    {:ok, rental} =
      Persistence.insert_item(char.id, %{nameid: @sword, amount: 1, expire_time: expires_at})

    rental_expires_at = rental.expire_time
    {:ok, ordinary} = Persistence.insert_item(char.id, %{nameid: 501, amount: 2})

    assert {:ok, %{inventory: inventory}} =
             InventoryManager.load_character_inventory(char, state(char.id, stats).game_state)

    assert map_size(inventory) == 2
    refute Enum.any?(inventory, fn {_index, item} -> item.id == expired.id end)

    assert %{
             0 => %InventoryItem{id: rental_id, expire_time: ^rental_expires_at},
             1 => %InventoryItem{id: ordinary_id, amount: 2, expire_time: nil}
           } = inventory

    assert rental_id == rental.id
    assert ordinary_id == ordinary.id
    assert nil == Repo.get(InventoryItem, expired.id)

    assert [%InventoryItem{id: ^rental_id}, %InventoryItem{id: ^ordinary_id}] =
             Persistence.load_inventory(char.id)
  end

  test "an expired rental bow leaves no arrows worn", %{character: char, stats: stats} do
    expired_at = NaiveDateTime.add(NaiveDateTime.utc_now(), -1, :second)

    {:ok, _bow} =
      Persistence.insert_item(char.id, %{
        nameid: 1701,
        amount: 1,
        equip: 34,
        expire_time: expired_at
      })

    {:ok, arrow} =
      Persistence.insert_item(char.id, %{nameid: 1750, amount: 10, identify: 1, equip: 32_768})

    assert {:ok, %{inventory: %{0 => %{equip: 0}}}} =
             InventoryManager.load_character_inventory(char, state(char.id, stats).game_state)

    assert Repo.get!(InventoryItem, arrow.id).equip == 0
  end

  test "equipment break publishes inventory changed only after the committed success", %{
    character: char,
    stats: stats
  } do
    {:ok, equipped} =
      Persistence.insert_item(char.id, %{
        nameid: @sword,
        amount: 1,
        identify: 1,
        equip: 2
      })

    session = state(char.id, stats)
    session = %{session | game_state: %{session.game_state | inventory: %{0 => equipped}}}

    :ok = Aesir.ZoneServer.Unit.UnitRegistry.register_player(session.game_state, self())
    DirectoryHelpers.receive_as(char.id)

    assert {:noreply, broken} = InventoryManager.handle_break_equip(:right_hand, session)
    assert broken.game_state.inventory[0].attribute == 1
    assert broken.game_state.inventory[0].equip == 0
    assert_receive :inventory_changed

    assert {:ok, {_module, committed, _pid}} =
             Aesir.ZoneServer.Unit.UnitRegistry.get_unit(:player, char.id)

    assert committed.inventory[0].attribute == 1
    assert committed.inventory[0].equip == 0

    assert {:noreply, ^broken} = InventoryManager.handle_break_equip(:right_hand, broken)
    refute_receive :inventory_changed
  end

  test "a broken weapon is taken off as an unequip takes it off", %{character: char} do
    {:ok, equipped} =
      Persistence.insert_item(char.id, %{nameid: @sword, amount: 1, identify: 1, equip: 2})

    game_state = %{PlayerState.new(char) | inventory: %{0 => equipped}}
    stats = Calculator.calculate_stats(game_state.stats, char.id, [equipped])
    game_state = %{game_state | stats: stats}
    session = %SessionState{connection_pid: self(), game_state: game_state}

    :ok = UnitRegistry.register_player(game_state, self())
    :ok = StatusStorage.apply_status(:player, char.id, :sc_aspersio, duration: 30_000)

    assert {:noreply, broken} = InventoryManager.handle_break_equip(:right_hand, session)

    refute StatusStorage.has_status?(:player, char.id, :sc_aspersio)
    assert_received {:send, :gameplay, {:unequip_result, %UnequipResult{index: 2}}}
    assert broken.game_state.stats.worn_items == []
    assert broken.game_state.stats.combat_stats.atk < game_state.stats.combat_stats.atk
  end

  test "repairs one row and rejects a stale repeat", %{character: char, stats: stats} do
    broken =
      %InventoryItem{}
      |> InventoryItem.changeset(%{
        char_id: char.id,
        nameid: @sword,
        amount: 1,
        attribute: 1,
        equip: 0
      })
      |> Repo.insert!()

    session = state(char.id, stats)
    session = %{session | game_state: %{session.game_state | inventory: %{4 => broken}}}

    assert {:reply, :ok, repaired_session} =
             InventoryManager.handle_repair_item(4, session)

    assert repaired_session.game_state.inventory[4].attribute == 0
    assert Repo.get!(InventoryItem, broken.id).attribute == 0

    assert {:reply, {:error, :repair_failed}, ^repaired_session} =
             InventoryManager.handle_repair_item(4, repaired_session)
  end

  defp state(character_id, stats) do
    %SessionState{
      connection_pid: self(),
      game_state: %PlayerState{
        character_id: character_id,
        map_name: "prontera",
        inventory: %{},
        stats: stats
      }
    }
  end
end
