defmodule Aesir.ZoneServer.Unit.Player.Handlers.CartHandlerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Bitwise

  alias Aesir.Commons.Models.CartItem
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.CartInfo
  alias Aesir.Net.CartItemAdded
  alias Aesir.Net.CartItemRemoved
  alias Aesir.Net.ItemAdded
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.UnitStateChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemCraft
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Cart
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.CartOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  @char_id 7001
  @pushcart_level 5
  @cart1_bit Option.id(:cart1)

  setup do
    stub(Cart, :load_cart, fn @char_id -> [] end)

    stub(UnitRegistry, :get_unit_info, fn _unit_type, unit_id ->
      {:ok,
       %{
         unit_id: unit_id,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{level: 50, base_level: 50, str: 10, agi: 10, vit: 10, int: 10, dex: 10, luk: 10}
       }}
    end)

    :ok
  end

  defp character(opts) do
    %Character{
      id: @char_id,
      account_id: 2000,
      name: "Merchy",
      last_map: "prontera",
      last_x: 150,
      last_y: 150,
      sex: "M",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10,
      base_level: Keyword.get(opts, :base_level, 50),
      job_level: 50,
      class: 0,
      hp: 800,
      sp: 300,
      cart: Keyword.get(opts, :cart, 0),
      learned_skills: Keyword.get(opts, :learned_skills, %{})
    }
  end

  defp state(opts) do
    base = PlayerState.new(character(opts))

    game_state = %{
      base
      | cart: Keyword.get(opts, :cart_map, %{}),
        cart_type: Keyword.get(opts, :cart_type, 0),
        inventory: Keyword.get(opts, :inventory, %{})
    }

    %SessionState{connection_pid: self(), game_state: game_state, interaction_lock: nil}
  end

  defp pushcart(level), do: %{Integer.to_string(catalog_pushcart_id()) => level}

  # Settles the recalculation basis so only the cart event can bump the generation.
  defp primed(%{game_state: game_state} = state) do
    stats = Calculator.calculate_stats(game_state.stats, @char_id)
    %{state | game_state: %{game_state | stats: stats}}
  end

  defp item(nameid, amount) do
    %InventoryItem{
      id: 11,
      char_id: @char_id,
      nameid: nameid,
      amount: amount,
      equip: 0,
      identify: 1,
      refine: 0,
      attribute: 0,
      card0: 0,
      card1: 0,
      card2: 0,
      card3: 0,
      random_options: [],
      bound: 0,
      favorite: 0
    }
  end

  defp stub_item_definition do
    stub(ItemManagement, :get_item_by_id, fn nameid ->
      {:ok,
       %ItemDefinition{
         id: nameid,
         aegis_name: "Apple",
         name: "Apple",
         type: :healing,
         weight: 10,
         view: 0
       }}
    end)
  end

  describe "mount/1" do
    test "with MC_PUSHCART learned sets cart_type, persists, sends CartInfo, broadcasts the sprite" do
      test_pid = self()
      learned = %{Integer.to_string(catalog_pushcart_id()) => @pushcart_level}

      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      stub(SpatialIndex, :get_unit_position, fn :player, @char_id ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
        send(test_pid, {:cart_sprite, packet})
        :ok
      end)

      expect(CharacterPersistence, :update_character, fn @char_id, %{cart: 1}, [async: true] ->
        :ok
      end)

      assert {:noreply, new_state} = CartHandler.mount(state(learned_skills: learned))

      assert new_state.game_state.cart_type == 1
      assert StatusStorage.has_status?(:player, @char_id, :sc_push_cart)

      assert_received {:send, :bulk, {:cart_info, %CartInfo{items: []}}}

      assert_received {:cart_sprite,
                       %UnitStateChange{unit_id: @char_id, effect_state: effect_state}}

      assert (effect_state &&& @cart1_bit) == @cart1_bit

      assert_received {:send, :gameplay,
                       {:cart_mount_result, %Aesir.Net.CartMountResult{result: :CART_OK}}}
    end

    test "without MC_PUSHCART learned is rejected and the client is told" do
      reject(&CharacterPersistence.update_character/3)

      base = state(learned_skills: %{})

      assert {:noreply, ^base} = CartHandler.mount(base)
      refute StatusStorage.has_status?(:player, @char_id, :sc_push_cart)
      refute_received {:send, :bulk, {:cart_info, _}}

      assert_received {:send, :gameplay,
                       {:cart_mount_result,
                        %Aesir.Net.CartMountResult{result: :CART_SKILL_NOT_LEARNED}}}
    end

    test "while already mounted is rejected as CART_ALREADY_MOUNTED" do
      reject(&CharacterPersistence.update_character/3)

      learned = %{Integer.to_string(catalog_pushcart_id()) => @pushcart_level}
      base = put_in(state(learned_skills: learned).game_state.cart_type, 1)

      assert {:noreply, ^base} = CartHandler.mount(base)

      assert_received {:send, :gameplay,
                       {:cart_mount_result,
                        %Aesir.Net.CartMountResult{result: :CART_ALREADY_MOUNTED}}}
    end
  end

  describe "mount and unmount as full recalculations" do
    setup do
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      stub(SpatialIndex, :get_unit_position, fn :player, @char_id ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet, _opts -> :ok end)

      stub(CharacterPersistence, :update_character, fn @char_id, _fields, [async: true] -> :ok end)

      :ok
    end

    test "mounting a cart of the requested tier below Pushcart 10 restarts the regen intervals" do
      state = primed(state(learned_skills: pushcart(5)))

      assert {:noreply, mounted} = CartHandler.mount(state, 2)
      assert mounted.game_state.cart_type == 2
      assert mounted.game_state.stats.generation == state.game_state.stats.generation + 1

      assert {:noreply, unmounted} = CartHandler.unmount(mounted)
      assert unmounted.game_state.stats.generation == mounted.game_state.stats.generation + 1
    end

    test "at Pushcart 10 mounting is no full recalculation" do
      state = primed(state(learned_skills: pushcart(10)))

      assert {:noreply, mounted} = CartHandler.mount(state)
      assert mounted.game_state.stats.generation == state.game_state.stats.generation
    end
  end

  describe "unmount/1" do
    test "is rejected while the cart is not empty" do
      reject(&CharacterPersistence.update_character/3)

      base = state(cart_type: 1, cart_map: %{0 => item(501, 2)})

      assert {:noreply, ^base} = CartHandler.unmount(base)
    end
  end

  describe "move_to_cart/3" do
    test "moves an inventory item and emits the paired ItemRemoved + CartItemAdded" do
      stub_item_definition()
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      moved = item(501, 4)
      new_cart = %{0 => moved}

      stub(CartOps, :move_to_cart, fn @char_id, _inv, _cart, 0, 4 ->
        {:ok, %{}, new_cart, {:removed, 0}, {:added, 0, moved}}
      end)

      base = state(cart_type: 1, cart_map: %{}, learned_skills: %{})
      client_index = PlayerState.client_index(0)

      assert {:noreply, committed} =
               CartHandler.move_to_cart(client_index, 4, base)

      assert committed.game_state.cart == new_cart

      assert_received {:send, :gameplay,
                       {:item_removed, %ItemRemoved{index: ^client_index, amount: 4}}}

      assert_received {:send, :gameplay,
                       {:cart_item_added,
                        %CartItemAdded{index: ^client_index, nameid: 501, amount: 4}}}
    end

    test "a weight/availability error changes nothing and emits no deltas" do
      reject(&UnitRegistry.update_unit_state/3)

      stub(CartOps, :move_to_cart, fn @char_id, _inv, _cart, 0, 4 -> {:error, :overweight} end)

      base = state(cart_type: 1)
      client_index = PlayerState.client_index(0)

      assert {:noreply, ^base} = CartHandler.move_to_cart(client_index, 4, base)
      refute_received {:send, :gameplay, {:item_removed, _}}
      refute_received {:send, :gameplay, {:cart_item_added, _}}
    end

    test "is rejected while the cart is not mounted, writing nothing" do
      reject(&CartOps.move_to_cart/5)
      reject(&UnitRegistry.update_unit_state/3)

      base = state(cart_type: 0, inventory: %{0 => item(501, 4)})
      client_index = PlayerState.client_index(0)

      assert {:noreply, ^base} = CartHandler.move_to_cart(client_index, 4, base)
      refute_received {:send, :gameplay, {:item_removed, _}}
      refute_received {:send, :gameplay, {:cart_item_added, _}}
    end

    test "is rejected for an equipped source item, writing nothing" do
      reject(&CartOps.move_to_cart/5)

      equipped = %{item(1201, 1) | equip: 2}
      base = state(cart_type: 1, inventory: %{0 => equipped})
      client_index = PlayerState.client_index(0)

      assert {:noreply, ^base} = CartHandler.move_to_cart(client_index, 1, base)
    end

    test "moves a favourite or rental source item" do
      test_pid = self()
      stub_item_definition()
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      stub(CartOps, :move_to_cart, fn @char_id, inventory, _cart, 0, 4 ->
        send(test_pid, :cart_move)
        moved = Map.fetch!(inventory, 0)
        {:ok, %{}, %{0 => moved}, {:removed, 0}, {:added, 0, moved}}
      end)

      client_index = PlayerState.client_index(0)

      for source <- [
            %{item(501, 4) | favorite: 1},
            %{item(501, 4) | expire_time: ~N[2030-01-01 00:00:00]}
          ] do
        base = state(cart_type: 1, inventory: %{0 => source})

        assert {:noreply, %{game_state: %{inventory: %{}, cart: %{0 => ^source}}}} =
                 CartHandler.move_to_cart(client_index, 4, base)

        assert_received :cart_move
      end
    end
  end

  describe "move_to_inventory/3" do
    test "moves a cart item and emits the paired CartItemRemoved + ItemAdded" do
      stub_item_definition()
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      moved = item(501, 3)
      new_inventory = %{0 => moved}

      stub(CartOps, :move_to_inventory, fn @char_id, _inv, _cart, %Stats{}, 0, 3 ->
        {:ok, new_inventory, %{}, {:added, 0, moved}, {:removed, 0}}
      end)

      base = state(cart_type: 1, cart_map: %{0 => item(501, 3)})
      client_index = PlayerState.client_index(0)

      assert {:noreply, committed} =
               CartHandler.move_to_inventory(client_index, 3, base)

      assert committed.game_state.inventory == new_inventory

      assert_received {:send, :gameplay,
                       {:cart_item_removed, %CartItemRemoved{index: ^client_index, amount: 3}}}

      assert_received {:send, :gameplay,
                       {:item_added, %ItemAdded{index: ^client_index, nameid: 501, amount: 3}}}
    end

    test "deletes an expired rental as soon as it re-enters the inventory" do
      stub_item_definition()
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      expired = %{item(501, 3) | expire_time: ~N[2020-01-01 00:00:00]}
      moved_inventory = %{0 => expired}

      stub(CartOps, :move_to_inventory, fn @char_id, _inv, _cart, %Stats{}, 0, 3 ->
        {:ok, moved_inventory, %{}, {:added, 0, expired}, {:removed, 0}}
      end)

      expect(InventoryOps, :remove, fn @char_id, ^moved_inventory, 0, 3 ->
        {:ok, %{}, {:removed, 0}}
      end)

      base = state(cart_type: 1, cart: %{0 => expired})
      client_index = PlayerState.client_index(0)

      assert {:noreply, committed} = CartHandler.move_to_inventory(client_index, 3, base)
      assert committed.game_state.inventory == %{}

      assert_received {:send, :gameplay, {:item_added, %ItemAdded{index: ^client_index}}}

      assert_received {:send, :gameplay,
                       {:item_removed, %ItemRemoved{index: ^client_index, amount: 3}}}
    end

    test "is rejected while the cart is not mounted, writing nothing" do
      reject(&CartOps.move_to_inventory/6)
      reject(&UnitRegistry.update_unit_state/3)

      base = state(cart_type: 0)
      client_index = PlayerState.client_index(0)

      assert {:noreply, ^base} = CartHandler.move_to_inventory(client_index, 3, base)
      refute_received {:send, :gameplay, {:cart_item_removed, _}}
      refute_received {:send, :gameplay, {:item_added, _}}
    end
  end

  describe "load_on_spawn/2" do
    test "restores cart contents, sets the tier, and re-applies SC_PUSHCART" do
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      row = %CartItem{
        id: 42,
        char_id: @char_id,
        nameid: 501,
        amount: 7,
        equip: 0,
        identify: 1,
        refine: 0,
        attribute: 0,
        card0: 0,
        card1: 0,
        card2: 0,
        card3: 0,
        random_options: [],
        favorite: 0,
        bound: 0,
        unique_id: 0,
        equip_switch: 0,
        enchant_grade: 0
      }

      stub(Cart, :load_cart, fn @char_id -> [row] end)

      learned = %{Integer.to_string(catalog_pushcart_id()) => @pushcart_level}
      character = character(cart: 1, learned_skills: learned)

      base = %SessionState{
        connection_pid: self(),
        game_state: %{PlayerState.new(character) | cart: %{}, cart_type: 0},
        interaction_lock: nil
      }

      restored = CartHandler.load_on_spawn(character, base)

      assert restored.game_state.cart_type == 1
      assert %{0 => %InventoryItem{nameid: 501, amount: 7}} = restored.game_state.cart
      assert StatusStorage.has_status?(:player, @char_id, :sc_push_cart)
      assert restored.game_state.walk_speed > 150
    end

    test "restores craft metadata so a forged item keeps its creator" do
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      craft = ItemCraft.to_map(ItemCraft.forged(:fire, 3, @char_id))

      row = %CartItem{
        id: 43,
        char_id: @char_id,
        nameid: 1101,
        amount: 1,
        equip: 0,
        identify: 1,
        refine: 0,
        attribute: 0,
        card0: 0,
        card1: 0,
        card2: 0,
        card3: 0,
        craft: craft,
        random_options: [],
        favorite: 0,
        bound: 0,
        unique_id: 0,
        equip_switch: 0,
        enchant_grade: 0
      }

      stub(Cart, :load_cart, fn @char_id -> [row] end)

      learned = %{Integer.to_string(catalog_pushcart_id()) => @pushcart_level}
      character = character(cart: 1, learned_skills: learned)

      base = %SessionState{
        connection_pid: self(),
        game_state: %{PlayerState.new(character) | cart: %{}, cart_type: 0},
        interaction_lock: nil
      }

      restored = CartHandler.load_on_spawn(character, base)

      assert %{0 => %InventoryItem{craft: ^craft}} = restored.game_state.cart
    end

    test "is a no-op when the character has no cart" do
      base = state(learned_skills: %{})
      character = character(cart: 0)

      assert ^base = CartHandler.load_on_spawn(character, base)
      refute StatusStorage.has_status?(:player, @char_id, :sc_push_cart)
    end
  end

  describe "change_cart_tier/2" do
    @cart2_bit Option.id(:cart2)
    @cart4_bit Option.id(:cart4)
    @cart5_bit Option.id(:cart5)

    setup do
      test_pid = self()

      stub(SpatialIndex, :get_unit_position, fn :player, @char_id ->
        {:ok, {150, 150, "prontera"}}
      end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
        send(test_pid, {:cart_sprite, packet})
        :ok
      end)

      StatusStorage.apply_status(:player, @char_id, :sc_push_cart, val1: @pushcart_level, val2: 1)
      :ok
    end

    test "each tier opens strictly above its base level" do
      assert CartHandler.permitted_cart_tiers(40) == [1]
      assert CartHandler.permitted_cart_tiers(41) == [1, 2]
      assert CartHandler.permitted_cart_tiers(65) == [1, 2]
      assert CartHandler.permitted_cart_tiers(66) == [1, 2, 3]
      assert CartHandler.permitted_cart_tiers(80) == [1, 2, 3]
      assert CartHandler.permitted_cart_tiers(81) == [1, 2, 3, 4]
      assert CartHandler.permitted_cart_tiers(90) == [1, 2, 3, 4]
      assert CartHandler.permitted_cart_tiers(91) == [1, 2, 3, 4, 5]
    end

    test "a permitted tier sets cart_type, persists, writes val2 and broadcasts its sprite" do
      expect(CharacterPersistence, :update_character, fn @char_id, %{cart: 2}, [async: true] ->
        :ok
      end)

      game_state = state(cart_type: 1, learned_skills: pushcart(@pushcart_level)).game_state

      assert {:ok, updated} = CartHandler.change_cart_tier(game_state, 2)

      assert updated.cart_type == 2
      assert StatusStorage.get_status(:player, @char_id, :sc_push_cart).val2 == 2

      assert_received {:cart_sprite,
                       %UnitStateChange{unit_id: @char_id, effect_state: effect_state}}

      assert (effect_state &&& @cart2_bit) == @cart2_bit
    end

    test "below Pushcart 10 is a full recalculation, at 10 it is not" do
      stub(CharacterPersistence, :update_character, fn @char_id, %{cart: 2}, [async: true] ->
        :ok
      end)

      slow = state(cart_type: 1, learned_skills: pushcart(5)).game_state
      fast = state(cart_type: 1, learned_skills: pushcart(10)).game_state

      assert {:ok, slow_updated} = CartHandler.change_cart_tier(slow, 2)
      assert {:ok, fast_updated} = CartHandler.change_cart_tier(fast, 2)

      assert slow_updated.stats.generation == slow.stats.generation + 1
      assert fast_updated.stats.generation == fast.stats.generation
    end

    test "change_type/2 sets the requested tier as a full recalculation below Pushcart 10" do
      stub(UnitRegistry, :update_unit_state, fn :player, @char_id, _gs -> :ok end)

      expect(CharacterPersistence, :update_character, fn @char_id, %{cart: 3}, [async: true] ->
        :ok
      end)

      state = state(cart_type: 1, learned_skills: pushcart(5))

      assert {:noreply, updated} = CartHandler.change_type(state, 3)

      assert updated.game_state.cart_type == 3
      assert StatusStorage.get_status(:player, @char_id, :sc_push_cart).val2 == 3
      assert updated.game_state.stats.generation == state.game_state.stats.generation + 1
    end

    test "change_type/2 changes nothing without Pushcart learned" do
      reject(&CharacterPersistence.update_character/3)
      state = state(cart_type: 1)

      assert {:noreply, ^state} = CartHandler.change_type(state, 3)
    end

    test "a lower tier replaces a higher one" do
      expect(CharacterPersistence, :update_character, fn @char_id, %{cart: 1}, [async: true] ->
        :ok
      end)

      game_state =
        state(cart_type: 3, base_level: 70, learned_skills: pushcart(@pushcart_level)).game_state

      assert {:ok, %{cart_type: 1}} = CartHandler.change_cart_tier(game_state, 1)
    end

    test "tiers 4 and 5 show their own sprites" do
      stub(CharacterPersistence, :update_character, fn @char_id, _attrs, [async: true] -> :ok end)

      game_state =
        state(cart_type: 3, base_level: 91, learned_skills: pushcart(@pushcart_level)).game_state

      assert {:ok, %{cart_type: 4} = tier4} = CartHandler.change_cart_tier(game_state, 4)
      assert_received {:cart_sprite, %UnitStateChange{effect_state: tier4_state}}
      assert (tier4_state &&& @cart4_bit) == @cart4_bit

      assert {:ok, %{cart_type: 5}} = CartHandler.change_cart_tier(tier4, 5)
      assert_received {:cart_sprite, %UnitStateChange{effect_state: tier5_state}}
      assert (tier5_state &&& @cart5_bit) == @cart5_bit
    end

    test "refuses an unpermitted or unknown tier, no mounted cart and no Pushcart" do
      reject(&CharacterPersistence.update_character/3)

      mounted = state(cart_type: 1, learned_skills: pushcart(@pushcart_level)).game_state

      assert {:error, :tier_not_permitted} = CartHandler.change_cart_tier(mounted, 3)
      assert {:error, :tier_not_permitted} = CartHandler.change_cart_tier(mounted, 0)
      assert {:error, :tier_not_permitted} = CartHandler.change_cart_tier(mounted, 6)

      assert {:error, :no_cart} = CartHandler.change_cart_tier(%{mounted | cart_type: 0}, 2)

      assert {:error, :pushcart_not_learned} =
               CartHandler.change_cart_tier(state(cart_type: 1).game_state, 2)

      assert StatusStorage.get_status(:player, @char_id, :sc_push_cart).val2 == 1
      refute_received {:cart_sprite, _}
    end
  end

  describe "packet dispatch" do
    test "CartMountRequest{mount: true} dispatches to CartHandler.mount/1" do
      base = %{game_state: %PlayerState{character_id: @char_id}}

      expect(CartHandler, :mount, fn st -> {:noreply, st} end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%Aesir.Net.CartMountRequest{mount: true}, base)
    end

    test "MoveToCartRequest dispatches move_to_cart with the client index/amount" do
      base = %{game_state: %PlayerState{character_id: @char_id}}

      expect(CartHandler, :move_to_cart, fn 5, 2, st -> {:noreply, st} end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %Aesir.Net.MoveToCartRequest{inventory_index: 5, amount: 2},
                 base
               )
    end

    test "MoveFromCartRequest dispatches move_to_inventory with the client index/amount" do
      base = %{game_state: %PlayerState{character_id: @char_id}}

      expect(CartHandler, :move_to_inventory, fn 3, 4, st -> {:noreply, st} end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %Aesir.Net.MoveFromCartRequest{cart_index: 3, amount: 4},
                 base
               )
    end
  end

  defp catalog_pushcart_id do
    {:ok, definition} = Catalog.by_name(:mc_pushcart)
    definition.id
  end
end
