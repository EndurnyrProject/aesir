defmodule Aesir.ZoneServer.Mmo.Combat.RaceModifiersTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.StatusStorage

  describe "demon_bane_atk/2" do
    test "adds level * (base_level/20 + 3) ATK vs an undead element and vs demon" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 40}}
      # 5 * (40/20 + 3) = 5 * 5 = 25
      assert RaceModifiers.demon_bane_atk(attacker, %{race: :undead, element: {:undead, 1}}) == 25
      assert RaceModifiers.demon_bane_atk(attacker, %{race: :demon, element: {:dark, 1}}) == 25
    end

    test "an undead race without an undead element does not count" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 40}}

      assert RaceModifiers.demon_bane_atk(attacker, %{race: :undead, element: {:ghost, 1}}) == 0
    end

    test "never applies to a player defender" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 40}}

      player = %{race: :demon, element: {:undead, 1}, unit_type: :player}

      assert RaceModifiers.demon_bane_atk(attacker, player) == 0
    end

    test "counts a target whose defense element is undead, whatever its race" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 40}}

      assert RaceModifiers.demon_bane_atk(attacker, %{race: :demi_human, element: {:undead, 1}}) ==
               25
    end

    test "is zero vs non-undead/demon races" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 40}}
      assert RaceModifiers.demon_bane_atk(attacker, %{race: :brute}) == 0

      assert RaceModifiers.demon_bane_atk(attacker, %{race: :demi_human, element: {:fire, 1}}) ==
               0
    end

    test "is zero when the attacker has no Demon Bane level" do
      attacker = %{demon_bane_level: 0, progression: %{base_level: 40}}
      assert RaceModifiers.demon_bane_atk(attacker, %{element: {:undead, 1}}) == 0
    end

    test "truncates the float product (level 10, base 60 -> 60)" do
      attacker = %{demon_bane_level: 10, progression: %{base_level: 60}}
      # 10 * (60/20 + 3) = 10 * 6 = 60
      assert RaceModifiers.demon_bane_atk(attacker, %{race: :demon}) == 60
    end

    test "uses float division across the whole expression, not a floored base_level/20" do
      attacker = %{demon_bane_level: 5, progression: %{base_level: 45}}
      # trunc(5 * (45/20.0 + 3.0)) = trunc(5 * 5.25) = trunc(26.25) = 26
      # a floored base_level/20 would give 5 * (2 + 3) = 25
      assert RaceModifiers.demon_bane_atk(attacker, %{element: :undead}) == 26
    end
  end

  describe "beast_bane_atk/2" do
    test "adds four ATK per level against Brute and Insect targets" do
      attacker = %{beast_bane_level: 5}

      assert RaceModifiers.beast_bane_atk(attacker, :brute) == 20
      assert RaceModifiers.beast_bane_atk(attacker, :insect) == 20
    end

    test "also strikes Doram" do
      assert RaceModifiers.beast_bane_atk(%{beast_bane_level: 5}, :player_doram) == 20
    end

    test "is zero against every other supported race and when unlearned" do
      attacker = %{beast_bane_level: 5}

      for race <- [
            :formless,
            :undead,
            :plant,
            :fish,
            :demon,
            :demi_human,
            :player_human,
            :angel,
            :dragon,
            :boss
          ] do
        assert RaceModifiers.beast_bane_atk(attacker, race) == 0
      end

      assert RaceModifiers.beast_bane_atk(%{beast_bane_level: 0}, :brute) == 0
    end
  end

  describe "beast_bane_atk/2 under a soul link" do
    setup :setup_ets_tables

    test "the Hunter link adds the player's allocated STR, without gear or statuses" do
      hunter = hunter(beast_bane_level: 10)
      assert RaceModifiers.beast_bane_atk(hunter, :brute) == 40

      # 4 * 10 + 70 allocated STR; the 5 STR from equipment stay out.
      :ok = link(hunter, 460)
      assert RaceModifiers.beast_bane_atk(hunter, :brute) == 110
      assert RaceModifiers.beast_bane_atk(hunter, :insect) == 110
      assert RaceModifiers.beast_bane_atk(hunter, :plant) == 0
    end

    test "adds nothing without Beast Bane or under another link" do
      untrained = hunter(beast_bane_level: 0)
      :ok = link(untrained, 460)
      assert RaceModifiers.beast_bane_atk(untrained, :brute) == 0

      knight = hunter(beast_bane_level: 10)
      :ok = link(knight, 452)
      assert RaceModifiers.beast_bane_atk(knight, :brute) == 40
    end

    defp hunter(attrs) do
      build(
        :player_combatant,
        [unit_id: System.unique_integer([:positive]), str: 70, equip_modifiers: %{str: 5}] ++
          attrs
      )
    end

    defp link(hunter, link_skill_id),
      do: StatusStorage.apply_status(:player, hunter.unit_id, :sc_spirit, val2: link_skill_id)
  end

  describe "divine_protection_def/2" do
    test "adds (base_level/25 + 3) * level + 0.5 soft-DEF vs undead and demon attackers" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 50)
      # (50/25 + 3) * 5 + 0.5 = 5 * 5 + 0.5 = 25.5 -> 25
      assert RaceModifiers.divine_protection_def(
               defender,
               build(:mob_combatant, element: {:undead, 1})
             ) == 25

      assert RaceModifiers.divine_protection_def(defender, build(:mob_combatant, race: :demon)) ==
               25
    end

    test "an undead race without an undead element does not count" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 50)
      attacker = build(:mob_combatant, race: :undead, element: {:ghost, 1})

      assert RaceModifiers.divine_protection_def(defender, attacker) == 0
    end

    test "never applies against a player attacker" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 50)
      attacker = build(:player_combatant, race: :demon, element: {:undead, 1})

      assert RaceModifiers.divine_protection_def(defender, attacker) == 0
    end

    test "counts an attacker whose defense element is undead, whatever its race" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 50)

      assert RaceModifiers.divine_protection_def(
               defender,
               build(:mob_combatant,
                 race: :demi_human,
                 element: {:undead, 1}
               )
             ) == 25
    end

    test "is zero vs non-undead/demon attackers" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 50)

      assert RaceModifiers.divine_protection_def(defender, build(:mob_combatant, race: :brute)) ==
               0

      assert RaceModifiers.divine_protection_def(
               defender,
               build(:mob_combatant,
                 race: :demi_human,
                 element: {:fire, 1}
               )
             ) == 0
    end

    test "is zero when the defender has no Divine Protection level" do
      defender = build(:player_combatant, divine_protection_level: 0, base_level: 50)

      assert RaceModifiers.divine_protection_def(
               defender,
               build(:mob_combatant, element: {:undead, 1})
             ) == 0
    end

    test "truncates with the +0.5 round (level 10, base 75 -> 60)" do
      defender = build(:player_combatant, divine_protection_level: 10, base_level: 75)
      # (75/25 + 3) * 10 + 0.5 = 6 * 10 + 0.5 = 60.5 -> 60
      assert RaceModifiers.divine_protection_def(defender, build(:mob_combatant, race: :demon)) ==
               60
    end

    test "uses float division across the whole expression, not a floored base_level/25" do
      defender = build(:player_combatant, divine_protection_level: 5, base_level: 60)
      # trunc((60/25.0 + 3.0) * 5 + 0.5) = trunc(5.4 * 5 + 0.5) = trunc(27.5) = 27
      # a floored base_level/25 would give (2 + 3) * 5 + 0.5 = 25.5 -> 25
      assert RaceModifiers.divine_protection_def(
               defender,
               build(:mob_combatant, element: :undead)
             ) == 27
    end
  end

  describe "undead_target?/1" do
    test "is true for an undead defense element, whatever the race" do
      assert RaceModifiers.undead_target?(%{race: :demon, element: {:undead, 1}})
      assert RaceModifiers.undead_target?(%{race: :demi_human, element: :undead})
    end

    test "the undead race alone does not count, matching the default detection mode" do
      refute RaceModifiers.undead_target?(%{race: :undead, element: {:ghost, 1}})
    end

    test "is false for a unit with neither" do
      refute RaceModifiers.undead_target?(%{race: :demon, element: {:dark, 1}})
      refute RaceModifiers.undead_target?(%{race: :player_human})
    end
  end

  describe "dragonology_atk_rate/2" do
    test "is level * 4 vs Dragon race" do
      attacker = %{dragonology_level: 5}
      assert RaceModifiers.dragonology_atk_rate(attacker, :dragon) == 20
      assert RaceModifiers.dragonology_atk_rate(%{dragonology_level: 1}, :dragon) == 4
    end

    test "is zero vs non-Dragon races" do
      attacker = %{dragonology_level: 5}
      assert RaceModifiers.dragonology_atk_rate(attacker, :brute) == 0
      assert RaceModifiers.dragonology_atk_rate(attacker, :demi_human) == 0
    end

    test "is zero when the attacker has no Dragonology level" do
      assert RaceModifiers.dragonology_atk_rate(%{dragonology_level: 0}, :dragon) == 0
    end
  end

  describe "dragonology_matk_rate/2" do
    test "is level * 2 vs Dragon race" do
      assert RaceModifiers.dragonology_matk_rate(%{dragonology_level: 5}, :dragon) == 10
      assert RaceModifiers.dragonology_matk_rate(%{dragonology_level: 1}, :dragon) == 2
    end

    test "is zero vs non-Dragon races" do
      assert RaceModifiers.dragonology_matk_rate(%{dragonology_level: 5}, :brute) == 0
    end

    test "is zero when the attacker has no Dragonology level" do
      assert RaceModifiers.dragonology_matk_rate(%{dragonology_level: 0}, :dragon) == 0
    end
  end

  describe "player_race/0" do
    @tag game_mode: :renewal
    test "returns player-human without changing the renewal boot mode" do
      assert RaceModifiers.player_race() == :player_human
      assert GameMode.mode() == :renewal
    end

    @tag game_mode: :pre_renewal
    test "returns demi-human without changing the pre-renewal boot mode" do
      assert RaceModifiers.player_race() == :demi_human
      assert GameMode.mode() == :pre_renewal
    end
  end

  describe "dragonology_resist_rate/2" do
    test "is level * 4 vs a Dragon-race attacker" do
      assert RaceModifiers.dragonology_resist_rate(%{dragonology_level: 5}, :dragon) == 20
      assert RaceModifiers.dragonology_resist_rate(%{dragonology_level: 1}, :dragon) == 4
    end

    test "is zero vs a non-Dragon attacker" do
      assert RaceModifiers.dragonology_resist_rate(%{dragonology_level: 5}, :brute) == 0
    end

    test "is zero when the defender has no Dragonology level" do
      assert RaceModifiers.dragonology_resist_rate(%{dragonology_level: 0}, :dragon) == 0
    end
  end
end
