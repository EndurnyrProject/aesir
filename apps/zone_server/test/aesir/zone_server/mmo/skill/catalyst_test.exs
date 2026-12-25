defmodule Aesir.ZoneServer.Mmo.Skill.CatalystTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlWarp
  alias Aesir.ZoneServer.Mmo.Skills.HighWizard.HwGanbantein
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmProvoke
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @gem_id 716

  defp game_state(sp, learned, inventory) do
    %{
      character_id: 1000,
      x: 10,
      y: 10,
      map_name: "prontera",
      skill_cooldowns: %{},
      act_delay_until: 0,
      inventory: inventory,
      pending_inventory_persist: [],
      stats: %{
        base_stats: %{dex: 1, int: 1},
        current_state: %{sp: sp, hp: 100},
        derived_stats: %{max_sp: 200, max_hp: 100},
        progression: %{learned_skills: learned}
      }
    }
    |> Aesir.ZoneServer.PlayerStateFixture.build()
  end

  defp gem(amount), do: %InventoryItem{nameid: @gem_id, amount: amount, equip: 0}

  defp catalyst_definition do
    %Definition{
      id: 6,
      name: :sm_provoke,
      display_name: "Catalyst Test",
      max_level: 10,
      target_type: :target_ally,
      damage_type: :no_damage,
      element: :neutral,
      range: 9,
      sp_cost: List.duplicate(9, 10),
      cast_time: [0],
      item_cost: [%{id: @gem_id, amount: 1}]
    }
  end

  test "missing catalyst fails the cast, spends no SP, and never runs the behavior" do
    stub(Catalog, :by_id, fn 6 -> {:ok, catalyst_definition()} end)
    reject(&SmProvoke.cast/4)

    gs = game_state(100, %{6 => 1}, %{})

    assert {:error, :missing_catalyst} = Interpreter.complete_cast(gs, 6, 1, :self)
  end

  test "successful cast consumes the catalyst and records the inventory delta to persist" do
    stub(Catalog, :by_id, fn 6 -> {:ok, catalyst_definition()} end)
    stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

    signed = %{gem(3) | craft: %{"kind" => "signed", "creator_char_id" => 7}}
    gs = game_state(100, %{6 => 1}, %{0 => signed})

    assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
    assert updated.stats.current_state.sp == 100 - 9
    assert %{0 => %InventoryItem{amount: 2, craft: craft}} = updated.inventory
    assert craft == signed.craft

    assert [{%{}, %{0 => %InventoryItem{amount: 2}}, {:reduced, 0, 2}}] =
             updated.pending_inventory_persist
  end

  test "the first matching stack must hold the whole skill cost" do
    stub(Catalog, :by_id, fn 6 ->
      {:ok, %{catalyst_definition() | item_cost: [%{id: @gem_id, amount: 4}]}}
    end)

    reject(&SmProvoke.cast/4)

    gs = game_state(100, %{6 => 1}, %{0 => gem(2), 1 => gem(4)})

    assert {:error, :missing_catalyst} = Interpreter.complete_cast(gs, 6, 1, :self)
  end

  test ":no_consume result completes the cast but leaves the inventory untouched" do
    stub(Catalog, :by_id, fn 6 -> {:ok, catalyst_definition()} end)
    stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster, :no_consume} end)

    gs = game_state(100, %{6 => 1}, %{0 => gem(3)})

    assert {:ok, updated} = Interpreter.complete_cast(gs, 6, 1, :self)
    assert updated.stats.current_state.sp == 100 - 9
    assert %{0 => %InventoryItem{amount: 3}} = updated.inventory
    assert updated.pending_inventory_persist == []
  end

  describe "Wizard link" do
    setup :setup_ets_tables

    test "requires a Blue Gemstone but spends only the non-gemstone catalyst" do
      stub(Catalog, :by_id, fn 6 ->
        {:ok,
         %{catalyst_definition() | item_cost: [%{id: 717, amount: 1}, %{id: 523, amount: 1}]}}
      end)

      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      water = %InventoryItem{nameid: 523, amount: 1}
      blue = %InventoryItem{nameid: 717, amount: 1}
      caster = game_state(100, %{6 => 1}, %{0 => water})
      link_wizard(caster)

      assert {:error, :missing_catalyst} = Interpreter.complete_cast(caster, 6, 1, :self)

      stocked = put_in(caster.inventory[1], blue)
      assert {:ok, updated} = Interpreter.complete_cast(stocked, 6, 1, :self)
      assert updated.inventory == %{1 => blue}
      assert [{_, %{1 => ^blue}, {:removed, 0}}] = updated.pending_inventory_persist
    end

    test "Ganbantein still spends one Yellow Gemstone and one Blue Gemstone on success" do
      stub(MapCache, :get, fn _ -> {:ok, MapData.new("prontera", 200, 200)} end)
      stub(Manager, :clear_area, fn _, _ -> :ok end)

      stub(HwGanbantein, :cast, fn caster, target, level, definition ->
        HwGanbantein.cast(caster, target, level, definition, rng: fn 100 -> 80 end)
      end)

      caster =
        game_state(100, %{483 => 1}, %{
          0 => %InventoryItem{nameid: 715, amount: 1},
          1 => %InventoryItem{nameid: 717, amount: 1}
        })

      link_wizard(caster)

      assert {:ok, updated} = Interpreter.complete_cast(caster, 483, 1, {:ground, 11, 11})
      assert updated.stats.current_state.sp == 60
      assert updated.inventory == %{}
    end

    test "equipment and Into the Abyss still waive ordinary gemstone requirements" do
      stub(Catalog, :by_id, fn 6 -> {:ok, catalyst_definition()} end)
      stub(SmProvoke, :cast, fn caster, :self, 1, _definition -> {:ok, caster} end)

      caster = game_state(100, %{6 => 1}, %{})
      link_wizard(caster)

      equipped = put_in(caster.stats.modifiers.equipment, %{no_gemstone: 1})

      assert {:ok, %{inventory: %{}, pending_inventory_persist: []}} =
               Interpreter.complete_cast(equipped, 6, 1, :self)

      :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_intoabyss)

      assert {:ok, %{inventory: %{}, pending_inventory_persist: []}} =
               Interpreter.complete_cast(caster, 6, 1, :self)
    end

    test "Warp Portal checks the gemstone and reads the link at destination selection" do
      stub(MapCache, :get, fn map -> {:ok, MapData.new(map, 200, 200)} end)
      stub(SkillUnit, :place, fn _, :al_warp, 1, {11, 11}, _ -> {:error, :no_walkable_cells} end)

      caster = %{game_state(100, %{27 => 1}, %{}) | save_map: "izlude", save_x: 40, save_y: 50}
      assert {:ok, offered} = Interpreter.complete_cast(caster, 27, 1, {:ground, 11, 11})
      assert offered.stats.current_state.sp == 65
      context = %{menu: offered.pending_menu_offer}
      reply = %{id: 0, extras: []}
      link_wizard(offered)

      assert {:failed, _, :missing_catalyst} = AlWarp.on_menu_reply(offered, reply, 1, context)

      inventory = %{0 => %InventoryItem{nameid: 717, amount: 1}}
      stocked = %{offered | inventory: inventory}

      assert {:silent, %{inventory: ^inventory, pending_inventory_persist: []}} =
               AlWarp.on_menu_reply(stocked, reply, 1, context)

      StatusStorage.remove_status(:player, caster.character_id, :sc_spirit)
      assert {:silent, %{inventory: empty}} = AlWarp.on_menu_reply(stocked, reply, 1, context)
      assert empty == %{}
    end
  end

  defp link_wizard(caster) do
    registered = put_in(caster.stats.combat_stats, %CombatStats{})

    :ok =
      UnitRegistry.register_unit(:player, caster.character_id, PlayerState, registered, self())

    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spirit,
        val2: SoulLink.skill_id(:wizard)
      )
  end
end
