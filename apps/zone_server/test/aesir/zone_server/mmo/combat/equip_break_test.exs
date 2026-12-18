defmodule Aesir.ZoneServer.Mmo.Combat.EquipBreakTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  # Real equip.yml ids covering the weapon-type break rule.
  @sword 1101
  @mace 1340
  @two_handed_sword 1116

  # Deterministic rolls (rng returns the value; a slot breaks when roll <= rate).
  defp best_roll, do: fn _ -> 1 end
  defp worst_roll, do: fn n -> n end

  defp attacker(equipment_mods \\ %{}, right_hand \\ @sword) do
    %Stats{
      equipment: %Equipment{right_hand: right_hand},
      modifiers: %Modifiers{equipment: equipment_mods}
    }
  end

  defp victim(equipment_mods \\ %{}, right_hand \\ @sword) do
    %Stats{
      equipment: %Equipment{right_hand: right_hand},
      modifiers: %Modifiers{equipment: equipment_mods}
    }
  end

  defp player_target(stats \\ victim()) do
    {:player, System.unique_integer([:positive]), stats}
  end

  describe "shield and equipped locations" do
    test "a shield break never takes a weapon held in the left hand" do
      stats = %Stats{
        equipment: %Equipment{right_hand: @two_handed_sword, left_hand: @two_handed_sword},
        modifiers: %Modifiers{}
      }

      assert EquipBreak.resolve_slot(10_000, player_target(stats), :shield, rng: worst_roll()) ==
               []
    end

    test "only weapon breaks leave hand selection to the wearer" do
      assert EquipBreak.equipped_location(:weapon) == :weapon

      for slot <- [:shield, :armor, :helm],
          do: assert(EquipLocation.location_bit(EquipBreak.equipped_location(slot)) > 0)
    end
  end

  describe "slot resolution and Chemical Protection" do
    for {slot, matching_status, other_status} <- [
          {:weapon, :sc_cp_weapon, :sc_cp_armor},
          {:shield, :sc_cp_shield, :sc_cp_helm},
          {:armor, :sc_cp_armor, :sc_cp_weapon},
          {:helm, :sc_cp_helm, :sc_cp_shield}
        ] do
      test "#{slot} breaks without CP, matching CP vetoes, and another slot's CP does not" do
        slot = unquote(slot)
        matching_status = unquote(matching_status)
        other_status = unquote(other_status)
        {:player, victim_id, _stats} = target = player_target()

        assert EquipBreak.resolve_slot(10_000, target, slot, rng: worst_roll()) == [
                 {:target, slot}
               ]

        StatusStorage.apply_status(:player, victim_id, matching_status)
        assert EquipBreak.resolve_slot(10_000, target, slot, rng: best_roll()) == []

        {:player, other_victim_id, _stats} = other_target = player_target()
        StatusStorage.apply_status(:player, other_victim_id, other_status)

        assert EquipBreak.resolve_slot(10_000, other_target, slot, rng: worst_roll()) == [
                 {:target, slot}
               ]
      end
    end

    test "mob targets remain a no-op" do
      assert EquipBreak.resolve_slot(10_000, {:mob, 123}, :armor, rng: best_roll()) == []
    end
  end

  describe "garment and shoes prevention (no natural source, no Chemical Protection)" do
    for {slot, unbreakable_mod} <- [
          {:garment, :unbreakable_garment},
          {:shoes, :unbreakable_shoes}
        ] do
      test "#{slot} breaks via resolve_slot and its unbreakable flag vetoes it" do
        slot = unquote(slot)
        unbreakable_mod = unquote(unbreakable_mod)

        assert EquipBreak.resolve_slot(10_000, player_target(), slot, rng: worst_roll()) == [
                 {:target, slot}
               ]

        protected = player_target(victim(%{unbreakable_mod => 1}))
        assert EquipBreak.resolve_slot(10_000, protected, slot, rng: best_roll()) == []
      end
    end

    test "no natural weapon hit ever emits a garment or shoes break" do
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})

      decisions = EquipBreak.resolve(attacker, player_target(), rng: worst_roll())

      refute Enum.any?(decisions, fn {_side, slot} -> slot in [:garment, :shoes] end)
    end
  end

  describe "resolve_rates/4" do
    test "resolves the target rates alone and never the wearer's self break" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)

      assert EquipBreak.resolve_rates(10_000, 10_000, player_target(), rng: worst_roll()) == [
               {:target, :weapon},
               {:target, :armor}
             ]
    end

    test "a zero rate alone emits nothing" do
      assert EquipBreak.resolve_rates(0, 0, player_target(), rng: best_roll()) == []
    end
  end

  describe "combatant wearer" do
    defp wearer(equipment_mods, weapon_type \\ :one_handed_sword) do
      build(:player_combatant,
        unit_id: 1001,
        equip_modifiers: equipment_mods,
        weapon: %{type: weapon_type, element: :neutral, size: :medium}
      )
    end

    test "reads its equipment rates and keeps the natural self break" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)

      assert EquipBreak.resolve(
               wearer(%{break_weapon_rate: 10_000, break_armor_rate: 10_000}),
               player_target(),
               rng: worst_roll()
             ) == [{:self, :weapon}, {:target, :weapon}, {:target, :armor}]
    end

    test "pre-renewal Over Thrust adds 10 to the natural rate before prevention" do
      stub(GameMode, :mode, fn -> :pre_renewal end)
      stub(Config, :natural_break_rate, fn -> 0 end)
      StatusStorage.apply_status(:player, 1001, :sc_overthrust)

      assert EquipBreak.resolve(wearer(%{}), player_target(), rng: best_roll()) == [
               {:self, :weapon}
             ]
    end

    test "Over Thrust Max adds another 10 and both resolve one self break" do
      stub(GameMode, :mode, fn -> :pre_renewal end)
      stub(Config, :natural_break_rate, fn -> 0 end)
      StatusStorage.apply_status(:player, 1001, :sc_overthrust)
      StatusStorage.apply_status(:player, 1001, :sc_maxoverthrust)

      assert EquipBreak.resolve(wearer(%{}), player_target(), rng: best_roll()) == [
               {:self, :weapon}
             ]
    end

    test "renewal never adds the Over Thrust term" do
      stub(GameMode, :mode, fn -> :renewal end)
      stub(Config, :natural_break_rate, fn -> 0 end)
      StatusStorage.apply_status(:player, 1001, :sc_overthrust)

      assert EquipBreak.resolve(wearer(%{}), player_target(), rng: best_roll()) == []
    end

    test "the term comes from the attacking unit's statuses, not the wearer's" do
      stub(GameMode, :mode, fn -> :pre_renewal end)
      stub(Config, :natural_break_rate, fn -> 0 end)
      StatusStorage.apply_status(:player, 1001, :sc_overthrust)
      context = %{wearer: wearer(%{}), attacker: {:mob, 5001}}

      assert EquipBreak.resolve(context, player_target(), rng: best_roll()) == []

      StatusStorage.apply_status(:mob, 5001, :sc_overthrust)

      assert EquipBreak.resolve(context, player_target(), rng: best_roll()) == [
               {:self, :weapon}
             ]
    end

    test "Chemical Protection (Weapon) vetoes the self break before its roll" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)
      StatusStorage.apply_status(:player, 1001, :sc_cp_weapon)

      assert EquipBreak.resolve(wearer(%{}), player_target(), rng: worst_roll()) == []
    end

    test "an immune weapon type or unbreakable_weapon vetoes its self break" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)

      assert EquipBreak.resolve(wearer(%{}, :mace), player_target(), rng: best_roll()) == []

      assert EquipBreak.resolve(
               wearer(%{unbreakable_weapon: 1}),
               player_target(),
               rng: best_roll()
             ) == []
    end
  end

  describe "rate boundaries" do
    test "a zero rate never breaks (best possible roll)" do
      attacker = attacker(%{break_weapon_rate: 0, break_armor_rate: 0})

      assert EquipBreak.resolve(attacker, player_target(), rng: best_roll()) == []
    end

    test "a 10000 rate always breaks (worst possible roll)" do
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})

      assert EquipBreak.resolve(attacker, player_target(), rng: worst_roll()) == [
               {:target, :weapon},
               {:target, :armor}
             ]
    end
  end

  describe "break prevention" do
    test "a per-slot unbreakable_weapon masks the weapon slot without a roll" do
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})
      victim = victim(%{unbreakable_weapon: 1})

      assert EquipBreak.resolve(attacker, player_target(victim), rng: best_roll()) == [
               {:target, :armor}
             ]
    end

    test "a per-slot unbreakable_armor masks the armor slot without a roll" do
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})
      victim = victim(%{unbreakable_armor: 1})

      assert EquipBreak.resolve(attacker, player_target(victim), rng: best_roll()) == [
               {:target, :weapon}
             ]
    end

    test "percentage unbreakable reduces the effective rate" do
      attacker = attacker(%{break_armor_rate: 100})
      roll_75 = fn _ -> 75 end

      # Without prevention the effective rate is 100 and the roll of 75 breaks it.
      assert EquipBreak.resolve(attacker, player_target(), rng: roll_75) == [
               {:target, :armor}
             ]

      # A 50% unbreakable halves the rate to 50; the same roll of 75 no longer breaks.
      protected = victim(%{unbreakable: 50})
      assert EquipBreak.resolve(attacker, player_target(protected), rng: roll_75) == []
    end
  end

  describe "weapon-type immunity" do
    test "the target's own weapon type gates the target break, not the attacker's" do
      # An immune-type attacker (mace) still breaks a breakable-weapon target
      # (sword); armor break is unaffected by weapon type.
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000}, @mace)

      assert EquipBreak.resolve(attacker, player_target(victim(%{}, @sword)), rng: worst_roll()) ==
               [
                 {:target, :weapon},
                 {:target, :armor}
               ]
    end

    test "an immune-type target never suffers a weapon break from a breakable attacker" do
      # A breakable-weapon attacker (sword) cannot break an immune-type target
      # (mace); armor break is still allowed.
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000}, @sword)

      assert EquipBreak.resolve(attacker, player_target(victim(%{}, @mace)), rng: worst_roll()) ==
               [
                 {:target, :armor}
               ]
    end
  end

  describe "non-player victim" do
    test "emits no :target decisions against a mob" do
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})

      assert EquipBreak.resolve(attacker, {:mob, nil}, rng: best_roll()) == []
    end

    test "self decisions still apply against a mob" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)
      attacker = attacker(%{break_weapon_rate: 10_000, break_armor_rate: 10_000})

      assert EquipBreak.resolve(attacker, {:mob, nil}, rng: worst_roll()) == [{:self, :weapon}]
    end
  end

  describe "self weapon natural break" do
    test "derives from Config.natural_break_rate" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)

      assert EquipBreak.resolve(attacker(), {:mob, nil}, rng: worst_roll()) == [{:self, :weapon}]
    end

    test "a natural break rate of 0 never breaks the own weapon" do
      stub(Config, :natural_break_rate, fn -> 0 end)

      assert EquipBreak.resolve(attacker(), {:mob, nil}, rng: best_roll()) == []
    end

    test "a mace attacker never suffers a natural weapon break" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)

      assert EquipBreak.resolve(attacker(%{}, @mace), {:mob, nil}, rng: worst_roll()) == []
    end

    test "the attacker's own unbreakable_weapon prevents the natural break" do
      stub(Config, :natural_break_rate, fn -> 10_000 end)
      attacker = attacker(%{unbreakable_weapon: 1})

      assert EquipBreak.resolve(attacker, {:mob, nil}, rng: best_roll()) == []
    end
  end
end
