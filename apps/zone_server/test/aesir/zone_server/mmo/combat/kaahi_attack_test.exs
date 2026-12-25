defmodule Aesir.ZoneServer.Mmo.Combat.KaahiAttackTest do
  @moduledoc """
  Which attacks make a Kaahi holder pay and heal, and that its session is told
  before the damage of the same swing.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.StatusEffect.Helpers
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @attacker 9_701
  @holder 9_702
  @homunculus 9_703
  @mob 9_704

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    stub(MapFlags, :get, fn _map, flag -> flag == :pvp end)
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    for arity <- [2, 3] do
      deals = if arity == 2, do: fn _, _ -> damage(20) end, else: fn _, _, _ -> damage(20) end
      stub(DamageCalculator, :calculate_damage, deals)
    end

    stub(DamageCalculator, :calculate_fled_damage, fn _, _, _ -> damage(0) end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)

    player(@holder, 101)
    :ok = Interpreter.apply_status(:player, @holder, :sc_kaahi, val1: 7, duration: 350_000)
    delivered()
    %{attacker: player(@attacker, 100)}
  end

  test "the holder is told before the damage of the same swing, whoever swings", context do
    for swing <- swings(context) do
      assert :ok = swing.()
      assert delivered() == [:kaahi, :hit]
    end
  end

  test "a delayed swing tells the holder when it starts, not when it lands", %{attacker: player} do
    stub(Config, :delay_battle_damage?, fn -> true end)

    launch = {:launch, &Function.identity/1}

    assert {%{land: land}, _player} =
             AutoAttack.execute_attack(player.stats, player, {:player, @holder}, launch)

    assert delivered() == [:kaahi]

    {:ok, {_module, holder, _pid}} = UnitRegistry.get_unit(:player, @holder)
    land.(player, holder)
    assert delivered() == [:hit]
  end

  test "a swing that misses still counts", context do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)

    for swing <- swings(context) do
      assert :ok = swing.()
      assert delivered() == [:kaahi]
    end
  end

  test "a swing with both hands counts once", %{attacker: player} do
    stub(PlayerState, :to_combatant, fn player ->
      combatant = call_original(PlayerState, :to_combatant, [player])

      if player.character_id == @attacker do
        %{
          combatant
          | right_hand: build(:weapon_hand),
            left_hand: build(:weapon_hand, slot: :left_hand)
        }
      else
        combatant
      end
    end)

    expect(DamageCalculator, :calculate_secondary_hand_damage, fn _, _, _ -> damage(20) end)

    assert :ok = player_swing(player)
    assert delivered() == [:kaahi, :hit]
    verify!()
  end

  test "a skill does not count", %{attacker: player} do
    assert {:ok, %{hit?: true}} =
             SkillAttack.execute_skill_attack(player, {:player, @holder},
               skill_id: 5,
               skill_level: 1,
               skill_ratio: 130,
               report_hit: true
             )

    assert delivered() == [:hit]
  end

  test "a swing Triple Attack or Sacrifice replaces does not count", %{attacker: player} do
    triple_attack = [skill_id: 263, skill_level: 5, skill_ratio: 200, skip_crit: true]
    stub(Passives, :attack_replacement, fn _ -> {:skill_attack, triple_attack, :quadruple} end)
    assert {:ok, {:combo, :quadruple, _delay}} = player_swing(player)
    assert delivered() == [:hit]

    stub(Passives, :attack_replacement, fn _ -> :normal end)
    stub(Helpers, :deal_damage, fn _attacker, _amount -> :ok end)
    stub(DamageCalculator, :calculate_damage_ignoring_defense, fn _, _, _ -> damage(20) end)
    :ok = Interpreter.apply_status(:player, @attacker, :sc_sacrifice, val1: 5, duration: 90_000)
    assert :ok = player_swing(player)
    assert delivered() == [:hit]
  end

  test "a swing the holder intercepts does not count", context do
    for swing <- swings(context) do
      :ok =
        Interpreter.apply_status(:player, @holder, :sc_bladestop_wait,
          val1: 5,
          duration: 10_000
        )

      delivered()
      assert :intercepted = swing.()
      assert delivered() == []
      :ok = Interpreter.remove_status(:player, @holder, :sc_bladestop)
    end
  end

  defp swings(%{attacker: player}),
    do: [fn -> player_swing(player) end, &mob_swing/0, &homunculus_swing/0]

  defp player_swing(player),
    do: AutoAttack.execute_attack(player.stats, player, {:player, @holder})

  defp mob_swing do
    mob = build(:mob_state, instance_id: @mob, x: 100, y: 100)
    :ok = UnitRegistry.register_unit(:mob, @mob, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @mob, mob.x, mob.y, mob.map_name)
    AutoAttack.execute_mob_attack(mob, {:player, @holder})
  end

  defp homunculus_swing do
    homunculus =
      build(:homunculus_state,
        world_gid: @homunculus,
        owner_character_id: @attacker,
        lifecycle: :active,
        map_name: "prontera",
        x: 100,
        y: 100
      )

    :ok =
      UnitRegistry.register_unit(:homunculus, @homunculus, HomunculusState, homunculus, self())

    AutoAttack.execute_homunculus_attack(homunculus, {:player, @holder})
  end

  defp player(id, x) do
    player =
      build(:player_state,
        character_id: id,
        x: x,
        y: 100,
        stats: %{
          combat_stats: %CombatStats{hit: 200, flee: 0, perfect_dodge: 0},
          derived_stats: %{aspd: 150}
        }
      )

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
    player
  end

  defp damage(amount), do: {:ok, %{damage: amount, is_critical: false}}

  # What the holder's session was sent since the last call, oldest first.
  defp delivered do
    receive do
      {:"$gen_cast", {:unit, {:kaahi, _generation, _reserved}}} -> [:kaahi | delivered()]
      {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}} -> [:hit | delivered()]
      _other -> delivered()
    after
      0 -> []
    end
  end
end
