defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkPowerTest do
  @moduledoc """
  Kihop (TK_POWER): its rate in each mode, the party members classic counts,
  and the stage it joins in each mode's weapon base.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.Renewal
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkPower
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.SpatialIndex

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @map "test_map"

  describe "the rate" do
    test "renewal adds 20% per level, with or without a party" do
      assert TkPower.atk_rate(build(:player_combatant, kihop_level: 5), :renewal) == 100
      assert TkPower.atk_rate(build(:player_combatant, kihop_level: 0), :renewal) == 0
    end

    test "classic adds 2% per level for each other party member placed on the map" do
      kicker = build(:player_combatant, unit_id: 8_100, kihop_level: 5, party_id: 7)
      [near, far, elsewhere, between] = build_list(4, :party_member)
      offline = build(:party_member, online: false)

      for {member, map} <- [{near, @map}, {far, @map}, {elsewhere, "prontera"}, {offline, @map}],
          do: :ok = SpatialIndex.add_player(member.char_id, 50, 50, map)

      :ok = SpatialIndex.add_player(8_100, 100, 100, @map)
      own = build(:party_member, char_id: 8_100)
      members = [own, near, far, elsewhere, between, offline]

      stub(PartyManager, :get, fn 7 ->
        {:ok, build(:party_state, party_id: 7, members: members)}
      end)

      # The member between a warp and its landing is online but not placed.
      assert TkPower.atk_rate(kicker, :pre_renewal) == 20
    end

    test "classic adds nothing to a player with no party or alone on the map" do
      party = build(:party_state, party_id: 7, members: [build(:party_member, char_id: 8_100)])
      stub(PartyManager, :get, fn 7 -> {:ok, party} end)

      assert TkPower.atk_rate(build(:player_combatant, kihop_level: 5), :pre_renewal) == 0

      assert TkPower.atk_rate(
               build(:player_combatant, unit_id: 8_100, kihop_level: 5, party_id: 7),
               :pre_renewal
             ) == 0
    end
  end

  describe "the classic stage" do
    test "raises the weapon base after its equipment bonus, before the skill ratio, truncating there" do
      context = Map.merge(classic_context(), %{skill_id: 5, skill_ratio: 150})
      kihop = Map.put(context, :kihop_rate, 10)

      # 33 + 33 * 10 / 100 = 36, then 150% = 54 (not 49 + 10%).
      assert PreRenewal.before_defense(parts(33), context) == 49
      assert PreRenewal.before_defense(parts(33), kihop) == 54
    end

    test "raises a normal attack's base but not a shield skill's own base" do
      context = Map.put(classic_context(), :kihop_rate, 20)

      assert PreRenewal.normal_base(parts(100), context) == 120

      shield = %{parts(100) | source: :shield}

      assert PreRenewal.before_defense(shield, %{context | skill_id: 251}) ==
               PreRenewal.before_defense(shield, %{context | skill_id: 251, kihop_rate: 0})
    end
  end

  describe "the renewal stage" do
    test "raises each weapon component after the splash split, truncating each, but not the percentage part or Stave Crasher's MATK" do
      components = %{
        status_atk: 41,
        weapon_atk: 61,
        flat_atk: 21,
        mastery_atk: 11,
        percent_atk: 0,
        hand: :right_hand,
        source: :weapon
      }

      context = %{
        equipment_atk_rate: 10,
        splash_divisor: 2,
        stave_matk: 7,
        kihop_rate: 50
      }

      assert %{
               status_atk: 30,
               weapon_atk: 52,
               flat_atk: 15,
               mastery_atk: 7,
               percent_atk: 8
             } = Renewal.after_component_elements(components, context)

      shield = %{components | source: :shield}

      assert Renewal.after_component_elements(shield, context) ==
               Renewal.after_component_elements(shield, %{context | kihop_rate: 0})
    end
  end

  describe "the calculation" do
    @tag game_mode: :renewal
    test "renewal raises a normal attack but not Spiral Pierce's own base" do
      defender = build(:mob_combatant)

      for {opts, raised?} <- [{[], true}, {[skill_id: 397, skill_level: 5], false}] do
        assert damage(5, defender, opts) > damage(0, defender, opts) == raised?
      end
    end

    @tag game_mode: :pre_renewal
    test "classic leaves a solo player's attack as it is" do
      defender = build(:mob_combatant)

      assert damage(5, defender, []) == damage(0, defender, [])
    end
  end

  defp damage(level, defender, opts) do
    :rand.seed(:exsss, {7, 7, 7})
    attacker = build(:player_combatant, kihop_level: level)

    {:ok, %{damage: damage}} =
      DamageCalculator.calculate_damage(attacker, defender, opts ++ [skip_crit: true])

    damage
  end

  defp parts(weapon_atk) do
    %{
      status_atk: 0,
      flat_atk: 0,
      weapon_atk: weapon_atk,
      refine_atk: 0,
      overrefine_atk: 0,
      mastery_atk: 0,
      hand: :right_hand,
      source: :weapon
    }
  end

  defp classic_context do
    %{
      size_rate: 100,
      attacker_cards: [],
      skill_id: nil,
      defense: %{hard_def: 0, soft_def: 0, attacker_level: nil, ignore_soft_def?: false}
    }
  end
end
