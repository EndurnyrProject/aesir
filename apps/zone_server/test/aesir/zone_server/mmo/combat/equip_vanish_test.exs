defmodule Aesir.ZoneServer.Mmo.Combat.EquipVanishTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.EquipVanish

  defp with_modifiers(combatant, modifiers), do: %{combatant | equip_modifiers: modifiers}

  describe "after_hit/5" do
    test "rolls matching category entries and delivers summed percentages" do
      weapon_flag = BattleFlags.build(:weapon, :short, false)
      magic_flag = BattleFlags.build(:magic, :long, true)

      attacker =
        build(:player_combatant, unit_id: 1001)
        |> with_modifiers(%{
          {:hp_vanish_rate, weapon_flag} => 500,
          {:hp_vanish_percent, weapon_flag} => 4,
          {:sp_vanish_rate, weapon_flag} => 1_000,
          {:sp_vanish_percent, weapon_flag} => 7,
          {:sp_vanish_rate, magic_flag} => 1_000,
          {:sp_vanish_percent, magic_flag} => 99
        })

      target = build(:player_combatant, unit_id: 2001)
      roll = fn rate -> rate == 500 end

      assert :ok = EquipVanish.after_hit(attacker, target, self(), weapon_flag, roll: roll)

      assert_receive {:"$gen_cast", {:unit, {:apply_vanish, 4, 7, {:player, 1001}}}}
    end

    test "a mismatched or failed entry delivers nothing" do
      weapon_flag = BattleFlags.build(:weapon, :short, false)
      magic_flag = BattleFlags.build(:magic, :long, true)

      attacker =
        build(:player_combatant)
        |> with_modifiers(%{
          {:sp_vanish_rate, magic_flag} => 1_000,
          {:sp_vanish_percent, magic_flag} => 10,
          {:hp_vanish_rate, weapon_flag} => 500,
          {:hp_vanish_percent, weapon_flag} => 5
        })

      target = build(:player_combatant)

      assert :ok =
               EquipVanish.after_hit(attacker, target, self(), weapon_flag,
                 roll: fn _ -> false end
               )

      refute_receive {:"$gen_cast", _message}
    end
  end

  test "amount/2 takes at least 1 for any percentage, and nothing for none" do
    assert EquipVanish.amount(1_000, 5) == 50
    assert EquipVanish.amount(40, 2) == 1
    assert EquipVanish.amount(1_000, 0) == 0
  end

  test "a hit rolls only when more than 1 damage was left of it" do
    flag = BattleFlags.build(:weapon, :short, false)

    attacker =
      build(:player_combatant, unit_id: 1001)
      |> with_modifiers(%{{:hp_vanish_rate, flag} => 1_000, {:hp_vanish_percent, flag} => 4})

    roll = DamageApplication.roll_vanish(attacker, build(:player_combatant), self(), flag)

    assert :ok = roll.(1)
    refute_received {:"$gen_cast", _message}

    assert :ok = roll.(2)
    assert_received {:"$gen_cast", {:unit, {:apply_vanish, 4, 0, {:player, 1001}}}}
  end

  describe "normal_attack_override/3" do
    test "combines the exact and all-race HP values before SP" do
      attacker =
        build(:player_combatant)
        |> with_modifiers(%{
          {:hp_vanish_race_rate, :player_human} => 600,
          {:hp_vanish_race_rate, :all} => 400,
          {:hp_vanish_race_percent, :player_human} => 8,
          {:hp_vanish_race_percent, :all} => 2,
          {:sp_vanish_race_rate, :player_human} => 1_000,
          {:sp_vanish_race_percent, :player_human} => 50
        })

      target = build(:player_combatant, race: :player_human, max_hp: 2_000, max_sp: 500)

      assert EquipVanish.normal_attack_override(attacker, target) == {:hp, 200}
    end

    test "tries SP when the HP chance fails" do
      attacker =
        build(:player_combatant)
        |> with_modifiers(%{
          {:hp_vanish_race_rate, :player_human} => 500,
          {:hp_vanish_race_percent, :player_human} => 10,
          {:sp_vanish_race_rate, :player_human} => 1_000,
          {:sp_vanish_race_percent, :player_human} => 20
        })

      target = build(:player_combatant, race: :player_human, max_hp: 2_000, max_sp: 500)

      assert EquipVanish.normal_attack_override(attacker, target, roll: fn _ -> false end) ==
               {:sp, 100}
    end

    test "takes the percentage of whole hundreds above 100,000" do
      attacker =
        build(:player_combatant)
        |> with_modifiers(%{
          {:hp_vanish_race_rate, :player_human} => 1_000,
          {:hp_vanish_race_percent, :player_human} => 8
        })

      at_limit = build(:player_combatant, race: :player_human, max_hp: 100_000)
      above = build(:player_combatant, race: :player_human, max_hp: 100_099)

      assert EquipVanish.normal_attack_override(attacker, at_limit) == {:hp, 8_000}
      assert EquipVanish.normal_attack_override(attacker, above) == {:hp, 8_000}
    end

    test "returns none without a matching race entry" do
      attacker = build(:player_combatant)
      target = build(:mob_combatant, race: :demon, max_hp: 1_000, max_sp: 100)

      assert EquipVanish.normal_attack_override(attacker, target) == :none
    end
  end
end
