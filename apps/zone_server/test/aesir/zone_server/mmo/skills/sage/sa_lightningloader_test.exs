defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaLightningloaderTest do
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
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaLightningloader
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
  @catalyst_id 6362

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

  describe "metadata" do
    @tag game_mode: :renewal
    test "matches the rAthena renewal table (skill_db.yml:7845-7878)" do
      {:ok, definition} = Catalog.by_name(:sa_lightningloader)

      assert definition.max_level == 5
      assert definition.target_type == :target_ally
      assert definition.damage_type == :no_damage
      assert definition.element == :wind
      assert definition.range == 9
      assert definition.cast_time == List.duplicate(1000, 5)
      assert definition.fixed_cast_time == List.duplicate(1000, 5)
      assert definition.sp_cost == List.duplicate(40, 5)
      assert definition.item_cost == [%{id: @catalyst_id, amount: 1}]
      assert definition.duration == [600_000, 900_000, 1_200_000, 1_500_000, 1_800_000]
    end

    @tag game_mode: :pre_renewal
    test "classic casts in 3 seconds, burns a raw ore, and lasts 20 minutes below level 5" do
      {:ok, definition} = Catalog.by_id(282)

      assert definition.cast_time == List.duplicate(3000, 5)
      assert definition.fixed_cast_time == []
      assert definition.item_cost == [%{id: 992, amount: 1}]
      assert definition.duration == [1_200_000, 1_200_000, 1_200_000, 1_200_000, 1_800_000]
    end
  end

  describe "cast/4" do
    @tag game_mode: :renewal
    test "applies sc_windweapon with val1=level and the tabulated duration" do
      {:ok, definition} = Catalog.by_name(:sa_lightningloader)
      caster = caster(%Equipment{right_hand: 1201})

      expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_windweapon, params ->
        assert params[:val1] == 5
        assert params[:caster_id] == @caster_id
        assert params[:duration] == 1_800_000
        :ok
      end)

      assert {:ok, ^caster} = SaLightningloader.cast(caster, :self, 5, definition)
    end
  end

  describe "validate/4" do
    test "a bare-handed self-cast passes validation and fails inside the implementation" do
      assert :ok = SaLightningloader.validate(caster(), :self, 1, %{})

      assert {:failed, _caster, :bare_handed} =
               SaLightningloader.cast(caster(), :self, 1, SaLightningloader.definition())
    end

    test "allows a self-cast target with a weapon equipped" do
      assert :ok = SaLightningloader.validate(caster(%Equipment{right_hand: 1201}), :self, 1, %{})
    end
  end

  describe "the validate-then-charge contract" do
    test "a bare-handed target pays the requirement and reports the failure" do
      reject(&StatusInterpreter.apply_status/4)

      {:ok, definition} = Catalog.by_id(282)
      [%{id: catalyst_id, amount: 1}] = definition.item_cost

      gs =
        game_state(%{282 => 1}, %Equipment{}, %{
          0 => %InventoryItem{nameid: catalyst_id, amount: 1, equip: 0}
        })

      assert {:failed, failed, :bare_handed} = SkillInterpreter.cast(gs, 282, 1, :self)
      assert failed.stats.current_state.sp == 60
      assert failed.inventory == %{}
    end
  end

  describe "endow exclusivity" do
    @tag game_mode: :renewal
    test "casting displaces sc_aspersio" do
      stub(UnitRegistry, :get_unit_info, fn _, _ -> {:ok, %{stats: %{}}} end)
      StatusStorage.apply_status(:player, @caster_id, :sc_aspersio, duration: 30_000, val1: 3)

      {:ok, definition} = Catalog.by_name(:sa_lightningloader)

      assert {:ok, _} =
               SaLightningloader.cast(caster(%Equipment{right_hand: 1201}), :self, 1, definition)

      refute StatusStorage.has_status?(:player, @caster_id, :sc_aspersio)
      assert StatusStorage.has_status?(:player, @caster_id, :sc_windweapon)
    end

    @tag game_mode: :pre_renewal
    test "a classic level 5 cast always lands and displaces sc_aspersio" do
      stub(UnitRegistry, :get_unit_info, fn _, _ -> {:ok, %{stats: %{}}} end)
      StatusStorage.apply_status(:player, @caster_id, :sc_aspersio, duration: 30_000, val1: 3)

      {:ok, definition} = Catalog.by_name(:sa_lightningloader)

      assert {:ok, _} =
               SaLightningloader.cast(caster(%Equipment{right_hand: 1201}), :self, 5, definition)

      refute StatusStorage.has_status?(:player, @caster_id, :sc_aspersio)
      assert StatusStorage.has_status?(:player, @caster_id, :sc_windweapon)
    end
  end
end
