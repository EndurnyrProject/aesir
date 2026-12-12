defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaCreateconTest do
  use ExUnit.Case, async: true
  use Mimic

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaCreatecon
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.ItemContainer
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  # Only the DB write-through is stubbed out; the pure inventory core still runs,
  # so stacking, slot allocation and the change descriptor are the real thing.
  setup do
    stub(InventoryOps, :add, fn _char_id, inventory, _stats, item_def, amount ->
      {:ok, new_inventory, change} = Inventory.add(inventory, item_def, amount)
      {:ok, new_inventory, change}
    end)

    :ok
  end

  @blank_scroll 7433
  @red_blood 990
  @crystal_blue 991
  @wind_of_verdure 992
  @green_live 993

  @fire_converter 12_114
  @water_converter 12_115
  @earth_converter 12_116
  @wind_converter 12_117

  defp stack(nameid, amount), do: %InventoryItem{nameid: nameid, amount: amount, equip: 0}

  defp caster(stacks) do
    inventory =
      stacks
      |> Enum.with_index()
      |> Map.new(fn {{nameid, amount}, index} -> {index, stack(nameid, amount)} end)

    %PlayerState{
      character_id: 1,
      inventory: inventory,
      stats: %{},
      pending_inventory_persist: [],
      pending_inventory_notify: []
    }
  end

  defp cast(stacks) do
    {:ok, definition} = Catalog.by_id(1007)
    SaCreatecon.cast(caster(stacks), :self, 1, definition)
  end

  defp full_caster_cast do
    cast([
      {@blank_scroll, 4},
      {@red_blood, 1},
      {@crystal_blue, 1},
      {@green_live, 1},
      {@wind_of_verdure, 1}
    ])
  end

  describe "cast/4" do
    test "offers only the converters whose materials the caster holds" do
      assert {:ok, staged} = cast([{@blank_scroll, 2}, {@red_blood, 1}, {@wind_of_verdure, 1}])

      assert staged.pending_menu_offer == %{
               skill_id: 1007,
               kind: :ITEMS,
               entry_ids: [@fire_converter, @wind_converter],
               level: 1
             }
    end

    test "offers every converter to a caster holding all four materials" do
      assert {:ok, staged} = full_caster_cast()

      assert staged.pending_menu_offer.entry_ids == [
               @fire_converter,
               @water_converter,
               @earth_converter,
               @wind_converter
             ]
    end

    # A converter needs both halves of its recipe: the scroll alone brews nothing,
    # and neither does the elemental material alone.
    test "does not offer a converter when only one half of the recipe is held" do
      assert {:ok, %{pending_menu_offer: %{entry_ids: []}}} = cast([{@blank_scroll, 10}])

      assert {:ok, %{pending_menu_offer: %{entry_ids: []}}} =
               cast([{@red_blood, 10}, {@crystal_blue, 10}])
    end

    # The converter list is sent after the requirement is paid, empty or not; an
    # empty one opens no menu, so any earlier menu stays answerable.
    test "sends an empty list without opening a menu when the caster holds no complete recipe" do
      assert {:ok, %{pending_menu_offer: offer}} = cast([])

      assert offer == %{
               skill_id: 1007,
               kind: :ITEMS,
               entry_ids: [],
               level: 1,
               preserve_pending_on_empty: true
             }
    end
  end

  describe "on_menu_reply/3" do
    test "consumes both materials and grants 1 converter" do
      state = caster([{@blank_scroll, 1}, {@red_blood, 1}])

      assert {:ok, brewed} = reply(state, @fire_converter, 1)

      assert held(brewed, @blank_scroll) == 0
      assert held(brewed, @red_blood) == 0
      assert held(brewed, @fire_converter) == 1
    end

    # The whole point of re-validating: the client answers at its leisure, and the
    # materials may be gone by then (traded, dropped, used).
    test "brews nothing when the materials were spent between offer and reply" do
      assert {:ok, staged} = full_caster_cast()
      assert @fire_converter in staged.pending_menu_offer.entry_ids

      drained = %{staged | inventory: %{}}

      assert {:error, :no_materials} = reply(drained, @fire_converter, 1)
    end

    test "brews nothing when only one half of the recipe survives" do
      state = caster([{@blank_scroll, 1}])

      assert {:error, :no_materials} = reply(state, @fire_converter, 1)
      assert held(state, @fire_converter) == 0
    end

    # A partial consume would destroy the scroll and hand back nothing.
    test "consumes no material when the recipe cannot be completed" do
      state = caster([{@blank_scroll, 1}])

      assert {:error, :no_materials} = reply(state, @fire_converter, 1)
      assert held(state, @blank_scroll) == 1
    end

    test "consumes only the chosen converter's material, leaving the others" do
      state =
        caster([
          {@blank_scroll, 1},
          {@red_blood, 1},
          {@crystal_blue, 1},
          {@green_live, 1},
          {@wind_of_verdure, 1}
        ])

      assert {:ok, brewed} = reply(state, @earth_converter, 1)

      assert held(brewed, @green_live) == 0
      assert held(brewed, @earth_converter) == 1
      assert held(brewed, @red_blood) == 1
      assert held(brewed, @crystal_blue) == 1
      assert held(brewed, @wind_of_verdure) == 1
    end

    test "brews the converter the reply names, across all four recipes" do
      for {converter, material} <- [
            {@fire_converter, @red_blood},
            {@water_converter, @crystal_blue},
            {@earth_converter, @green_live},
            {@wind_converter, @wind_of_verdure}
          ] do
        state = caster([{@blank_scroll, 1}, {material, 1}])

        assert {:ok, brewed} = reply(state, converter, 1)
        assert held(brewed, converter) == 1
        assert held(brewed, material) == 0
      end
    end

    # Only the surplus is spared: 1 scroll per brew, never the whole stack.
    test "consumes exactly one of each material, leaving the rest of the stack" do
      state = caster([{@blank_scroll, 5}, {@red_blood, 3}])

      assert {:ok, brewed} = reply(state, @fire_converter, 1)

      assert held(brewed, @blank_scroll) == 4
      assert held(brewed, @red_blood) == 2
    end
  end

  defp reply(state, selected_id, level) do
    SaCreatecon.on_menu_reply(state, %{id: selected_id, extras: []}, level)
  end

  defp held(state, nameid), do: ItemContainer.held_amount(state.inventory, nameid)
end
