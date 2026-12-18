defmodule Aesir.ZoneServer.Mmo.Combat.PacketFactoryTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Net.DamageDealt
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.PacketFactory
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context

  describe "endure_type/2" do
    test "every damaging kind shows its endure form" do
      assert PacketFactory.endure_type(0, 1) == 4
      assert PacketFactory.endure_type(10, 1) == 4
      assert PacketFactory.endure_type(13, 2) == 4
      assert PacketFactory.endure_type(5, 1) == 14
      assert PacketFactory.endure_type(4, 1) == 4
      assert PacketFactory.endure_type(9, 3) == 9
      assert PacketFactory.endure_type(14, 1) == 14
    end

    test "the division count decides between single and multi-hit first" do
      assert PacketFactory.endure_type(6, 1) == 4
      assert PacketFactory.endure_type(6, 3) == 9
      assert PacketFactory.endure_type(8, 2) == 9
      assert PacketFactory.endure_type(8, 1) == 4
    end

    test "any other kind becomes single or multi-hit endure by its divisions" do
      assert PacketFactory.endure_type(7, 1) == 4
      assert PacketFactory.endure_type(7, 2) == 9
    end
  end

  test "a mob hitting a skill unit shows the mob's swing and the cell's damage motion" do
    data = TestMob.definition(attack_delay: 900, attack_motion: 320)
    attacker = MobState.to_combatant(build(:mob_state, instance_id: 44, mob_data: data))
    defender = Cell.to_combatant(build(:skill_unit_cell))

    assert %DamageDealt{src_speed: 320, dmg_speed: 2000} =
             PacketFactory.build_attack_packet(attacker, defender, %{
               damage: 1,
               is_critical: false
             })
  end

  describe "build_miss_packet/2 and build_perfect_dodge_packet/2" do
    test "a miss is a zero-damage normal hit and a perfect dodge a lucky dodge" do
      attacker = build(:mob_combatant, unit_id: 44)
      defender = build(:player_combatant)

      assert %DamageDealt{damage: 0, type: 0} =
               PacketFactory.build_miss_packet(attacker, defender)

      assert %DamageDealt{damage: 0, type: 11} =
               PacketFactory.build_perfect_dodge_packet(attacker, defender)
    end
  end

  describe "build_guard_packet/2" do
    test "publishes a zero-damage normal hit so the blocked swing still lands" do
      attacker = build(:mob_combatant, unit_id: 44)
      defender = build(:player_combatant, attack_delay_ms: 500)

      assert %DamageDealt{src_id: 44, damage: 0, damage2: 0, div: 1, type: 0} =
               PacketFactory.build_guard_packet(attacker, defender)
    end
  end

  describe "build_weapon_swing_packet/3" do
    test "publishes one settled primary component" do
      attacker = build(:player_combatant, attack_delay_ms: 500)
      defender = build(:mob_combatant)

      assert %DamageDealt{damage: 100, damage2: 0, div: 1, type: 0} =
               PacketFactory.build_weapon_swing_packet(attacker, defender, swing(100))
    end

    test "publishes dual-dagger components without turning them into divisions" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert %DamageDealt{damage: 100, damage2: 40, div: 1, type: 0} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(100, secondary: 40)
               )
    end

    test "publishes the derived Katar secondary in damage2" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert %DamageDealt{damage: 100, damage2: 21, div: 1, type: 0} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(100, secondary: 21)
               )
    end

    test "uses div only for Double Attack presentation" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert %DamageDealt{damage: 100, damage2: 0, div: 2, type: 8} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(100, divisions: 2)
               )
    end

    test "retains the critical attack type for a critical swing" do
      attacker = build(:player_combatant)
      defender = build(:mob_combatant)

      assert %DamageDealt{damage: 200, damage2: 20, div: 1, type: 10} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(200, secondary: 20, outcome: :critical)
               )
    end

    test "marks a Vellum replacement as SP damage" do
      attacker = build(:player_combatant)
      defender = build(:player_combatant)

      assert %DamageDealt{damage: 100, is_sp_damage: true} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(100),
                 is_sp_damage: true
               )
    end
  end

  describe "normal attacks show motion independently of attack cadence" do
    setup do
      attacker = build(:player_combatant, attack_delay_ms: 500, amotion: 250)
      data = TestMob.definition(damage_motion: 280)
      defender = MobState.to_combatant(build(:mob_state, instance_id: 44, mob_data: data))
      {:ok, attacker: attacker, defender: defender}
    end

    test "a single hit uses the target's calculated damage motion", %{
      attacker: attacker,
      defender: defender
    } do
      packet =
        PacketFactory.build_attack_packet(attacker, defender, %{damage: 100, is_critical: false})

      assert %DamageDealt{src_speed: 250, dmg_speed: 280} = packet
    end

    test "a critical hit uses both motions", %{
      attacker: attacker,
      defender: defender
    } do
      packet =
        PacketFactory.build_attack_packet(attacker, defender, %{damage: 200, is_critical: true})

      assert %DamageDealt{src_speed: 250, dmg_speed: 280} = packet
    end

    test "a multi-hit attack does not multiply either motion", %{
      attacker: attacker,
      defender: defender
    } do
      packet =
        PacketFactory.build_attack_packet(
          attacker,
          defender,
          %{damage: 50, is_critical: false},
          2
        )

      assert %DamageDealt{src_speed: 250, dmg_speed: 280, div: 2} = packet
    end

    test "skill damage uses attack_delay_ms as src_delay", %{
      attacker: attacker,
      defender: defender
    } do
      packet =
        PacketFactory.build_skill_damage_packet(attacker, defender, 5, 10, %{
          damage: 300,
          is_critical: false
        })

      assert %SkillDamage{src_delay: 500} = packet
    end

    test "a miss shows only the swing", %{attacker: attacker, defender: defender} do
      assert %DamageDealt{src_speed: 250, dmg_speed: 0} =
               PacketFactory.build_miss_packet(attacker, defender)
    end

    test "a perfect dodge shows only the swing", %{
      attacker: attacker,
      defender: defender
    } do
      assert %DamageDealt{src_speed: 250, dmg_speed: 0} =
               PacketFactory.build_perfect_dodge_packet(attacker, defender)
    end

    test "only positive combined damage causes flinching", %{
      attacker: attacker,
      defender: defender
    } do
      assert %DamageDealt{src_speed: 250, dmg_speed: 280} =
               PacketFactory.build_weapon_swing_packet(
                 attacker,
                 defender,
                 swing(0, secondary: 15)
               )

      assert %DamageDealt{src_speed: 250, dmg_speed: 0} =
               PacketFactory.build_weapon_swing_packet(attacker, defender, swing(0))
    end

    test "players use effective AGI and the player rate; homunculi use capped AGI motion", %{
      attacker: attacker
    } do
      stub(Config, :player_damage_delay_rate, fn -> 75 end)

      player =
        build(:player_state,
          stats: %{
            base_stats: %{agi: 30},
            modifiers: %{equipment: %{agi: 10}},
            derived_stats: %{aspd: 180}
          }
        )

      homunculus = build(:homunculus_state, world_gid: 42, agi: 120)
      hit = %{damage: 1, is_critical: false}

      assert %DamageDealt{dmg_speed: 480} =
               PacketFactory.build_attack_packet(attacker, PlayerState.to_combatant(player), hit)

      assert %DamageDealt{dmg_speed: 400} =
               PacketFactory.build_attack_packet(
                 attacker,
                 HomunculusState.to_combatant(homunculus),
                 hit
               )
    end
  end

  defp swing(primary_damage, opts \\ []) do
    secondary_damage = Keyword.get(opts, :secondary)
    outcome = Keyword.get(opts, :outcome, :hit)

    %HandedAttack{
      primary: %{damage: primary_damage, is_critical: outcome == :critical},
      secondary:
        if(secondary_damage,
          do: %{damage: secondary_damage, is_critical: outcome == :critical}
        ),
      raw_total: primary_damage + secondary_damage(secondary_damage),
      display_divisions: Keyword.get(opts, :divisions, 1),
      outcome: outcome,
      primary_element: :neutral
    }
  end

  defp secondary_damage(nil), do: 0
  defp secondary_damage(damage), do: damage

  describe "attack speed is no longer inverted" do
    test "a higher-ASPD attacker emits a smaller src_speed than a lower-ASPD one" do
      fast = PlayerState.to_combatant(build(:player_state, stats: %{derived_stats: %{aspd: 193}}))
      slow = PlayerState.to_combatant(build(:player_state, stats: %{derived_stats: %{aspd: 150}}))

      defender = build(:mob_combatant)

      result = %{damage: 100, is_critical: false}

      %DamageDealt{src_speed: fast_speed} =
        PacketFactory.build_attack_packet(fast, defender, result)

      %DamageDealt{src_speed: slow_speed} =
        PacketFactory.build_attack_packet(slow, defender, result)

      assert fast_speed < slow_speed
    end
  end
end
