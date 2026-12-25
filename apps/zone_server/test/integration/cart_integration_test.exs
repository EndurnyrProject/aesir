defmodule Aesir.ZoneServer.Integration.CartIntegrationTest do
  @moduledoc """
  End-to-end coverage that the Merchant cart subsystem is playable on the real
  stack, mirroring the Archer integration coverage. Every step drives the live
  session/handler/status/combat/persistence subsystems (no re-stubbing of units
  already unit-tested):

    1. Learn Pushcart through the live learning flow, then mount: `cart_type`
       becomes 1, `character.cart` persists, `SC_PUSHCART` is active, the cart1
       sprite bit shows in the broadcast and the spawn aggregate, and the
       walk-speed penalty is applied.
    2. Move items inventory<->cart through the client-intent packets: both
       container maps, both DB tables, and the paired client deltas reflect the
       move in each direction.
    3. Change Cart's cast spends its SP and offers the tiers the base level
       permits; a choice, a lower tier included, sets `cart_type`, persists it,
       updates the live `SC_PUSHCART` tier and re-broadcasts the sprite, while a
       choice outside the offer or after cancelling changes nothing.
    4. Cart Revolution's skill ratio scales with cart weight (heavier -> higher),
       a mounted cast splashes and knocks targets back, and an unmounted cast
       cannot begin (`{:error, :cart}`).
    5. Relog with `character.cart > 0` restores the cart contents, tier, and the
       `SC_PUSHCART` status from the database.
    6. Unmount is blocked while the cart holds items and succeeds once empty.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Bitwise, only: [band: 2]

  @moduletag :capture_log

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.CartItem
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.CartInfo
  alias Aesir.Net.CartItemAdded
  alias Aesir.Net.CartItemRemoved
  alias Aesir.Net.CartMountRequest
  alias Aesir.Net.ItemAdded
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.Knockback
  alias Aesir.Net.LearnSkill
  alias Aesir.Net.MoveFromCartRequest
  alias Aesir.Net.MoveToCartRequest
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillDamage
  alias Aesir.Net.SkillInfo
  alias Aesir.Net.SkillList
  alias Aesir.Net.SkillMenu
  alias Aesir.Net.SkillMenuReply
  alias Aesir.Net.UnitStateChange
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Merchant.McCartrevolution
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Cart.Persistence, as: CartPersistence
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  # rAthena class id for the 1st-class Merchant; PlayerState derives job_id from it.
  @merchant_class 5
  # Red Potion (item db, weight 70) — a plain stackable used for the moves.
  @potion 501
  @status_id :sc_push_cart
  @change_cart 154
  @base_walk_speed 150
  # rAthena's movement speed recalculation: the cart slows movement by (50 - 5*MC_PUSHCART)%.
  @pushcart_speed_penalty 50

  describe "mount" do
    test "learning Pushcart then mounting sets the tier, sprite, status and speed" do
      %{pid: pid, character: char} = start_merchant(pushcart_level: 1)

      char_id = char.id
      cart_bit = Option.id(:cart1)

      simulate_incoming_message(pid, %CartMountRequest{mount: true})

      assert_receive {:packet_sent, %CartInfo{}, _}, 1_000

      assert_receive {:packet_sent, %UnitStateChange{unit_id: ^char_id, effect_state: effect}, _}
                     when band(effect, cart_bit) != 0,
                     1_000

      state = get_player_state(pid)

      assert state.cart_type == 1

      assert %StatusEntry{val1: 1, val2: 1} =
               StatusStorage.get_status(:player, char.id, @status_id)

      assert band(StatusDisplay.spawn_state(:player, char.id).effect_state, cart_bit) != 0

      # Pushcart lv1 -> +45% speed rate -> walk_speed 217 (slower than the base 150).
      expected_speed = div(@base_walk_speed * (100 + @pushcart_speed_penalty - 5), 100)
      assert state.walk_speed == expected_speed
      assert state.walk_speed > @base_walk_speed

      assert Repo.get(Character, char.id).cart == 1
    end
  end

  describe "moving items between inventory and cart" do
    test "MoveToCart then MoveFromCart update both containers, both tables and the client" do
      %{pid: pid, character: char} =
        start_merchant(pushcart_level: 1, inventory: [{@potion, 10}])

      mount!(pid)

      inv_index = client_index_of(get_player_state(pid).inventory, @potion)

      simulate_incoming_message(pid, %MoveToCartRequest{inventory_index: inv_index, amount: 4})

      assert_receive {:packet_sent, %ItemRemoved{amount: 4}, _}, 1_000
      assert_receive {:packet_sent, %CartItemAdded{nameid: @potion, amount: 4}, _}, 1_000

      moved_in = get_player_state(pid)
      assert %{0 => %InventoryItem{nameid: @potion, amount: 4}} = moved_in.cart
      assert held(moved_in.inventory, @potion) == 6

      assert [%InventoryItem{amount: 6}] = InventoryPersistence.load_inventory(char.id)
      assert [%CartItem{nameid: @potion, amount: 4}] = CartPersistence.load_cart(char.id)

      cart_index = client_index_of(moved_in.cart, @potion)

      simulate_incoming_message(pid, %MoveFromCartRequest{cart_index: cart_index, amount: 4})

      assert_receive {:packet_sent, %CartItemRemoved{amount: 4}, _}, 1_000
      # The 4 stack back onto the 6 left behind, so the ItemAdded reports the
      # resulting slot total (10), not the delta.
      assert_receive {:packet_sent, %ItemAdded{nameid: @potion, amount: 10}, _}, 1_000

      moved_out = get_player_state(pid)
      assert moved_out.cart == %{}
      assert held(moved_out.inventory, @potion) == 10

      assert [%InventoryItem{amount: 10}] = InventoryPersistence.load_inventory(char.id)
      assert [] = CartPersistence.load_cart(char.id)
    end
  end

  describe "Change Cart" do
    test "the cast offers the permitted tiers and each choice, a lower one included, sets the tier" do
      %{pid: pid, character: char} = start_merchant(pushcart_level: 1, base_level: 70)

      mount!(pid)
      flush_packets()

      char_id = char.id
      sp = get_player_state(pid).stats.current_state.sp

      cast_change_cart!(pid, char_id, [1, 2, 3])
      assert get_player_state(pid).stats.current_state.sp == sp - 40

      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, selected_id: 3})
      assert_cart_sprite(char_id, :cart3)
      assert %StatusEntry{val2: 3} = StatusStorage.get_status(:player, char_id, @status_id)
      assert Repo.get(Character, char_id).cart == 3

      cast_change_cart!(pid, char_id, [1, 2, 3])
      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, selected_id: 1})
      assert_cart_sprite(char_id, :cart1)
      assert get_player_state(pid).cart_type == 1
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:player, char_id, @status_id)
      assert Repo.get(Character, char_id).cart == 1
    end

    test "an eligible choice remounts the selected tier after unmounting during selection" do
      %{pid: pid, character: char} = start_merchant(pushcart_level: 1, base_level: 50)
      mount!(pid)
      flush_packets()
      cast_change_cart!(pid, char.id, [1, 2])
      paid = get_player_state(pid).stats.current_state.sp
      simulate_incoming_message(pid, %CartMountRequest{mount: false})
      assert get_player_state(pid).cart_type == 0

      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, selected_id: 2})
      assert_cart_sprite(char.id, :cart2)
      assert %{cart_type: 2, stats: %{current_state: %{sp: ^paid}}} = get_player_state(pid)
      assert Repo.get(Character, char.id).cart == 2
    end

    test "a choice outside the offer or after cancelling changes nothing and keeps the spent SP" do
      %{pid: pid, character: char} = start_merchant(pushcart_level: 1, base_level: 50)

      mount!(pid)
      flush_packets()

      char_id = char.id
      sp = get_player_state(pid).stats.current_state.sp

      cast_change_cart!(pid, char_id, [1, 2])

      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, selected_id: 3})
      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, cancel: true})
      simulate_incoming_message(pid, %SkillMenuReply{src_skill_id: @change_cart, selected_id: 2})

      settled = await_state(pid)
      assert settled.cart_type == 1
      assert settled.stats.current_state.sp == sp - 40
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:player, char_id, @status_id)
      assert Repo.get(Character, char_id).cart == 1
      refute_received {:packet_sent, %UnitStateChange{unit_id: ^char_id}, _}
    end
  end

  describe "Cart Revolution" do
    test "skill ratio scales with cart weight and is 150% for an empty cart" do
      assert McCartrevolution.skill_ratio(%{}) == 150

      light = %{0 => %InventoryItem{nameid: @potion, amount: 200}}
      heavy = %{0 => %InventoryItem{nameid: @potion, amount: 800}}

      light_ratio = McCartrevolution.skill_ratio(light)
      heavy_ratio = McCartrevolution.skill_ratio(heavy)

      assert light_ratio > 150
      assert heavy_ratio > light_ratio
    end

    test "a mounted cast splashes the target's cell and knocks the edge target back" do
      %{pid: pid} = start_merchant(pushcart_level: 1)
      mount!(pid)
      flush_packets()

      center =
        start_mob_session(
          unit_id: 95_510,
          map_name: "prontera",
          position: {150, 151},
          hp: 5000,
          agi: 0
        )

      edge =
        start_mob_session(
          unit_id: 95_511,
          map_name: "prontera",
          position: {150, 152},
          hp: 5000,
          agi: 0
        )

      center_id = center.unit_id
      edge_id = edge.unit_id

      caster = get_player_state(pid)

      assert {:ok, ^caster} =
               McCartrevolution.cast(caster, {:unit, center_id}, 1, skill_def(:mc_cartrevolution))

      assert_receive {:packet_sent, %SkillDamage{skill_id: 153, target_id: ^center_id}, _}, 1_000
      assert_receive {:packet_sent, %SkillDamage{skill_id: 153, target_id: ^edge_id}, _}, 1_000
      assert_receive {:packet_sent, %Knockback{unit_id: ^edge_id}, _}, 1_000
    end

    test "an unmounted cast cannot begin and deals no damage" do
      %{pid: pid} = start_merchant(pushcart_level: 1)
      caster = get_player_state(pid)

      mob =
        start_mob_session(unit_id: 95_520, map_name: "prontera", position: {150, 151}, hp: 5000)

      assert {:error, :cart} =
               McCartrevolution.begin_attempt(
                 caster,
                 {:unit, mob.unit_id},
                 1,
                 skill_def(:mc_cartrevolution)
               )

      refute_receive {:packet_sent, %SkillDamage{skill_id: 153}, _}, 200
    end
  end

  describe "relog" do
    test "a skill reset unmounts the cart and its contents return on remount after relog" do
      session = start_merchant(pushcart_level: 1, inventory: [{@potion, 4}])
      %{pid: pid, character: char} = session
      mount!(pid)

      index = client_index_of(get_player_state(pid).inventory, @potion)
      simulate_incoming_message(pid, %MoveToCartRequest{inventory_index: index, amount: 4})
      assert_receive {:packet_sent, %CartItemAdded{}, _}, 1_000

      send(pid, {:progression, {:reset_skills}})
      reset = get_player_state(pid)
      assert reset.cart_type == 0
      assert reset.walk_speed == @base_walk_speed
      refute StatusStorage.has_status?(:player, char.id, @status_id)
      end_player_session(session)

      reloaded = Repo.get!(Character, char.id)
      assert reloaded.cart == 0

      relog =
        start_player_session(character: reloaded, map_name: "prontera", position: {150, 150})

      on_exit(fn -> end_player_session(relog) end)

      flush_packets()
      learn_levels(relog.pid, :mc_inccarry, 5)
      learn_levels(relog.pid, :mc_pushcart, 1)
      mount!(relog.pid)
      assert held(get_player_state(relog.pid).cart, @potion) == 4
    end

    test "re-spawning with character.cart > 0 restores cart contents, tier and status" do
      session = start_merchant(pushcart_level: 1, inventory: [{@potion, 10}])
      %{pid: pid, character: char} = session

      mount!(pid)

      inv_index = client_index_of(get_player_state(pid).inventory, @potion)
      simulate_incoming_message(pid, %MoveToCartRequest{inventory_index: inv_index, amount: 4})
      assert_receive {:packet_sent, %CartItemAdded{}, _}, 1_000

      assert [%CartItem{nameid: @potion, amount: 4}] = CartPersistence.load_cart(char.id)
      assert Repo.get(Character, char.id).cart == 1

      # Disconnect: stop the session and wipe the in-memory status so the relog
      # assertions prove a genuine restore from the database, not leftover state.
      end_player_session(session)
      StatusStorage.remove_status(:player, char.id, @status_id)
      refute StatusStorage.has_status?(:player, char.id, @status_id)

      reloaded = Repo.get(Character, char.id)
      assert reloaded.cart == 1

      relog =
        start_player_session(character: reloaded, map_name: "prontera", position: {150, 150})

      on_exit(fn -> end_player_session(relog) end)

      restored = get_player_state(relog.pid)

      assert restored.cart_type == 1
      assert %{0 => %InventoryItem{nameid: @potion, amount: 4}} = restored.cart
      assert StatusStorage.has_status?(:player, char.id, @status_id)

      assert band(StatusDisplay.spawn_state(:player, char.id).effect_state, Option.id(:cart1)) !=
               0
    end
  end

  describe "unmount" do
    test "is blocked while the cart holds items and succeeds once empty" do
      %{pid: pid, character: char} =
        start_merchant(pushcart_level: 1, inventory: [{@potion, 10}])

      char_id = char.id

      mount!(pid)

      inv_index = client_index_of(get_player_state(pid).inventory, @potion)
      simulate_incoming_message(pid, %MoveToCartRequest{inventory_index: inv_index, amount: 4})
      assert_receive {:packet_sent, %CartItemAdded{}, _}, 1_000

      # Unmount rejected: cart still holds items, so nothing changes.
      simulate_incoming_message(pid, %CartMountRequest{mount: false})
      still_mounted = await_state(pid)
      assert still_mounted.cart_type == 1
      assert map_size(still_mounted.cart) == 1
      assert StatusStorage.has_status?(:player, char.id, @status_id)
      assert Repo.get(Character, char.id).cart == 1

      # Empty the cart, then unmount succeeds and clears the sprite. Flush first
      # so the cleared-sprite assertion can't match the cart1 UnitStateChange the
      # mount left in the mailbox.
      cart_index = client_index_of(still_mounted.cart, @potion)
      simulate_incoming_message(pid, %MoveFromCartRequest{cart_index: cart_index, amount: 4})
      assert_receive {:packet_sent, %ItemAdded{}, _}, 1_000
      flush_packets()

      simulate_incoming_message(pid, %CartMountRequest{mount: false})
      unmounted = await_state(pid)

      assert unmounted.cart_type == 0
      assert unmounted.walk_speed == @base_walk_speed
      refute StatusStorage.has_status?(:player, char.id, @status_id)
      assert Repo.get(Character, char.id).cart == 0

      # do_unmount re-broadcasts the cleared sprite (no cart option bit).
      assert_receive {:packet_sent, %UnitStateChange{unit_id: ^char_id, effect_state: 0}, _},
                     1_000
    end
  end

  defp start_merchant(opts) do
    pushcart_level = Keyword.get(opts, :pushcart_level, 1)
    base_level = Keyword.get(opts, :base_level, 50)
    inventory = Keyword.get(opts, :inventory, [])

    character = insert_merchant(base_level: base_level)
    Enum.each(inventory, fn {nameid, amount} -> seed_inventory(character.id, nameid, amount) end)

    session =
      start_player_session(character: character, map_name: "prontera", position: {150, 150})

    on_exit(fn -> StatusStorage.remove_status(:player, character.id, @status_id) end)

    flush_packets()
    learn_levels(session.pid, :mc_inccarry, 5)
    learn_levels(session.pid, :mc_pushcart, pushcart_level)
    flush_packets()

    Map.put(session, :character, character)
  end

  defp insert_merchant(attrs) do
    uniq = System.unique_integer([:positive])

    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: "merchant#{uniq}",
        userid: "merchant#{uniq}",
        user_pass: "password",
        email: "merchant#{uniq}@aesir.test"
      })
      |> Repo.insert()

    {:ok, character} =
      %Character{}
      |> Character.changeset(
        Map.merge(
          %{
            account_id: account.id,
            char_num: 0,
            name: "Carter#{uniq}",
            class: @merchant_class,
            base_level: 50,
            job_level: 50,
            str: 10,
            agi: 10,
            vit: 10,
            int: 10,
            dex: 10,
            luk: 10,
            skill_point: 20,
            learned_skills: %{"1" => 9, "154" => 1},
            sp: 100,
            last_map: "prontera",
            last_x: 150,
            last_y: 150,
            save_map: "prontera",
            save_x: 150,
            save_y: 150
          },
          Map.new(attrs)
        )
      )
      |> Repo.insert()

    character
  end

  defp seed_inventory(char_id, nameid, amount) do
    {:ok, item} =
      InventoryPersistence.insert_item(char_id, %{nameid: nameid, amount: amount, identify: 1})

    item
  end

  defp learn_levels(pid, skill_name, levels) when levels > 0 do
    skill_id = catalog_id(skill_name)
    Enum.each(1..levels, &learn(pid, skill_id, &1))
  end

  defp learn(pid, skill_id, expected_level) do
    simulate_incoming_message(pid, %LearnSkill{skill_id: skill_id})
    assert_receive {:packet_sent, %SkillList{skills: skills}, _}, 1_000

    assert %SkillInfo{skill_id: ^skill_id, level: ^expected_level} =
             Enum.find(skills, &(&1.skill_id == skill_id))
  end

  defp mount!(pid) do
    simulate_incoming_message(pid, %CartMountRequest{mount: true})
    assert_receive {:packet_sent, %CartInfo{}, _}, 1_000
  end

  defp cast_change_cart!(pid, char_id, tiers) do
    cast = %SkillCast{skill_id: @change_cart, level: 1, target_id: char_id}
    simulate_incoming_message(pid, cast)

    assert_receive {:packet_sent, %SkillMenu{src_skill_id: @change_cart, entry_ids: ^tiers}, _},
                   1_000
  end

  defp assert_cart_sprite(char_id, option) do
    bit = Option.id(option)

    assert_receive {:packet_sent, %UnitStateChange{unit_id: ^char_id, effect_state: effect}, _}
                   when band(effect, bit) != 0,
                   1_000
  end

  # `simulate_incoming_message` routes through `handle_info`, which enqueues the
  # handler cast *behind* an immediate `get_state`; a second `get_state` is
  # therefore guaranteed to observe a handler that emits no packet to sync on
  # (e.g. a rejected unmount).
  defp await_state(pid) do
    _ = get_player_state(pid)
    get_player_state(pid)
  end

  defp catalog_id(name) do
    {:ok, definition} = Catalog.by_name(name)
    definition.id
  end

  defp skill_def(name) do
    {:ok, definition} = Catalog.by_id(catalog_id(name))
    definition
  end

  defp client_index_of(map, nameid) do
    {server_index, _item} = Enum.find(map, fn {_index, item} -> item.nameid == nameid end)
    PlayerState.client_index(server_index)
  end

  defp held(map, nameid) do
    Enum.reduce(map, 0, fn
      {_index, %InventoryItem{nameid: ^nameid, amount: amount}}, acc -> acc + amount
      _entry, acc -> acc
    end)
  end
end
