defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaFlamelauncherTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFlamelauncher
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok
  end

  setup :verify_on_exit!

  @caster_id 1000
  @catalyst_id 6360
  @sword_id 1201

  defp caster(equipment \\ %Equipment{}),
    do: %PlayerState{character_id: @caster_id, stats: %{equipment: equipment}}

  defp game_state(learned, equipment, inventory) do
    %{
      character_id: @caster_id,
      x: 10,
      y: 10,
      map_name: "prontera",
      zeny: 0,
      skill_cooldowns: %{},
      act_delay_until: 0,
      inventory: inventory,
      pending_inventory_persist: [],
      stats: %{
        base_stats: %{dex: 1, int: 1},
        current_state: %{sp: 100, hp: 100},
        derived_stats: %{max_sp: 200, max_hp: 100},
        progression: %{learned_skills: learned},
        equipment: equipment
      }
    }
    |> Aesir.ZoneServer.PlayerStateFixture.build()
  end

  defp catalyst(amount), do: %InventoryItem{nameid: @catalyst_id, amount: amount, equip: 0}

  defp armed_caster, do: caster(%Equipment{right_hand: @sword_id})

  defp stub_sword do
    stub(ItemManagement, :get_item_by_id, fn
      @sword_id ->
        {:ok, %ItemDefinition{id: @sword_id, aegis_name: "sword", name: "Sword", subtype: :sword}}

      item_id ->
        Mimic.call_original(ItemManagement, :get_item_by_id, [item_id])
    end)
  end

  # `StatusEffect.Interpreter` resolves the carrier through the real registry
  # before applying a status; these tests never spin up a player process, so
  # the lookup is stubbed to answer for whichever caster id is under test.
  defp stub_entity_info do
    stub(UnitRegistry, :get_unit_info, fn _unit_type, _unit_id -> {:ok, %{stats: %{}}} end)
  end

  describe "metadata" do
    @tag game_mode: :renewal
    test "matches the rAthena renewal table (skill_db.yml:7777-7810)" do
      {:ok, definition} = Catalog.by_name(:sa_flamelauncher)

      assert definition.max_level == 5
      assert definition.target_type == :target_ally
      assert definition.damage_type == :no_damage
      assert definition.element == :fire
      assert definition.range == 9
      assert definition.cast_time == List.duplicate(1000, 5)
      assert definition.fixed_cast_time == List.duplicate(1000, 5)
      assert definition.sp_cost == List.duplicate(40, 5)
      assert definition.item_cost == [%{id: @catalyst_id, amount: 1}]

      # 300*(lv+1)s in ms - not the "600*lv" the doc trusted (that would give
      # lv2 == 1_200_000, but skill_db.yml:7796-7797 says 900_000).
      assert definition.duration == [600_000, 900_000, 1_200_000, 1_500_000, 1_800_000]
    end

    @tag game_mode: :pre_renewal
    test "classic casts in 3 seconds, burns a raw ore, and lasts 20 minutes below level 5" do
      {:ok, definition} = Catalog.by_id(280)

      assert definition.cast_time == List.duplicate(3000, 5)
      assert definition.fixed_cast_time == []
      assert definition.item_cost == [%{id: 990, amount: 1}]
      assert definition.duration == [1_200_000, 1_200_000, 1_200_000, 1_200_000, 1_800_000]
    end
  end

  describe "cast/4" do
    @tag game_mode: :renewal
    test "applies sc_fireweapon with val1=level and the tabulated duration" do
      stub_sword()
      {:ok, definition} = Catalog.by_name(:sa_flamelauncher)
      caster = armed_caster()

      expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_fireweapon, params ->
        assert params[:val1] == 3
        assert params[:caster_id] == @caster_id
        assert params[:duration] == 1_200_000
        :ok
      end)

      assert {:ok, ^caster} = SaFlamelauncher.cast(caster, :self, 3, definition)
    end

    @tag game_mode: :renewal
    test "targets an ally by unit id" do
      stub_sword()
      {:ok, definition} = Catalog.by_name(:sa_flamelauncher)
      caster = armed_caster()

      expect(StatusInterpreter, :apply_status, fn :player, 2000, :sc_fireweapon, _params ->
        :ok
      end)

      assert {:ok, ^caster} = SaFlamelauncher.cast(caster, {:unit, 2000}, 1, definition)
    end

    @tag game_mode: :renewal
    test "keeps the cast when the status is refused" do
      stub_sword()
      {:ok, definition} = Catalog.by_name(:sa_flamelauncher)
      caster = armed_caster()

      expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_fireweapon, _params ->
        {:error, :some_reason}
      end)

      assert {:ok, ^caster} = SaFlamelauncher.cast(caster, :self, 1, definition)
    end
  end

  describe "the bare-hand refusal (inside the implementation)" do
    test "allows a self-cast target with a weapon equipped" do
      stub_sword()

      assert :ok =
               SaFlamelauncher.validate(caster(%Equipment{right_hand: @sword_id}), :self, 1, %{})
    end

    test "a bare-handed self-cast passes validation and fails as a prior attempt" do
      assert :ok = SaFlamelauncher.validate(caster(), :self, 1, %{})

      assert {:failed, _caster, :bare_handed} =
               SaFlamelauncher.cast(caster(), :self, 1, SaFlamelauncher.definition())
    end

    test "a bare-handed self-cast targeted by unit id fails the same way" do
      assert :ok = SaFlamelauncher.validate(caster(), {:unit, @caster_id}, 1, %{})

      assert {:failed, _caster, :bare_handed} =
               SaFlamelauncher.cast(
                 caster(),
                 {:unit, @caster_id},
                 1,
                 SaFlamelauncher.definition()
               )
    end

    test "a bare-handed ally target fails the cast through the unit registry" do
      stub_sword()
      target = caster(%Equipment{})

      stub(UnitRegistry, :get_unit, fn :player, 2000 -> {:ok, {nil, target, self()}} end)

      assert :ok =
               SaFlamelauncher.validate(
                 caster(%Equipment{right_hand: @sword_id}),
                 {:unit, 2000},
                 1,
                 %{}
               )

      assert {:failed, _caster, :bare_handed} =
               SaFlamelauncher.cast(
                 caster(%Equipment{right_hand: @sword_id}),
                 {:unit, 2000},
                 1,
                 SaFlamelauncher.definition()
               )
    end

    test "allows an armed ally target resolved through the unit registry" do
      target = caster(%Equipment{right_hand: @sword_id})
      stub_sword()
      stub(UnitRegistry, :get_unit, fn :player, 2000 -> {:ok, {nil, target, self()}} end)

      assert :ok = SaFlamelauncher.validate(armed_caster(), {:unit, 2000}, 1, %{})
    end

    test "skips the check for a target that does not resolve to a player (no dstsd)" do
      stub(UnitRegistry, :get_unit, fn :player, 3000 -> {:error, :not_found} end)

      assert :ok = SaFlamelauncher.validate(armed_caster(), {:unit, 3000}, 1, %{})
    end
  end

  describe "the validate-then-charge contract" do
    test "a bare-handed target pays the requirement and reports the failure" do
      reject(&StatusInterpreter.apply_status/4)

      {:ok, definition} = Catalog.by_id(280)
      [%{id: catalyst_id, amount: 1}] = definition.item_cost

      gs =
        game_state(%{280 => 1}, %Equipment{}, %{
          0 => %InventoryItem{nameid: catalyst_id, amount: 1, equip: 0}
        })

      assert {:failed, failed, :bare_handed} = SkillInterpreter.cast(gs, 280, 1, :self)
      assert failed.stats.current_state.sp == 60
      assert failed.inventory == %{}
    end

    @tag game_mode: :renewal
    test "an armed target succeeds, charging SP and consuming the catalyst" do
      stub_sword()
      stub_entity_info()

      equipment = %Equipment{right_hand: @sword_id}
      gs = game_state(%{280 => 1}, equipment, %{0 => catalyst(1)})

      assert {:ok, updated} = SkillInterpreter.cast(gs, 280, 1, :self)
      assert updated.stats.current_state.sp == 60
      assert updated.inventory == %{}

      assert StatusStorage.has_status?(:player, @caster_id, :sc_fireweapon)
      assert %{val1: 1} = StatusStorage.get_status(:player, @caster_id, :sc_fireweapon)
    end
  end

  describe "endow exclusivity" do
    for other <- [:sc_waterweapon, :sc_windweapon, :sc_earthweapon, :sc_aspersio] do
      @tag game_mode: :renewal
      test "casting displaces #{other}" do
        stub_entity_info()
        StatusStorage.apply_status(:player, @caster_id, unquote(other), duration: 30_000, val1: 3)

        stub_sword()
        {:ok, definition} = Catalog.by_name(:sa_flamelauncher)
        assert {:ok, _} = SaFlamelauncher.cast(armed_caster(), :self, 1, definition)

        refute StatusStorage.has_status?(:player, @caster_id, unquote(other))
        assert StatusStorage.has_status?(:player, @caster_id, :sc_fireweapon)
      end
    end
  end

  # status.cpp:2265-2266 via unit.cpp:2217: a support skill on a Homunculus whose
  # master is not the caster is refused silently before the cast begins.
  describe "the Homunculus support gate" do
    test "refuses a Homunculus the caster does not own and passes any other target" do
      assert {:error, :target_restricted} =
               SaFlamelauncher.skilluse_check(caster(), {:unit, {:homunculus, 9_999}}, 1, %{})

      assert :ok = SaFlamelauncher.skilluse_check(caster(), :self, 1, %{})
      assert :ok = SaFlamelauncher.skilluse_check(caster(), {:unit, 2000}, 1, %{})
    end
  end
end
