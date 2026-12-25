defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.OneHandQuickenTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skills.Knight.KnOnehand
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    player = build(:player_state, stats: %{combat_stats: %CombatStats{}})
    id = player.character_id
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    %{id: id, player: player}
  end

  @tag game_mode: :renewal
  test "grants seven in the fixed attack speed group and no accuracy or critical bonus", %{id: id} do
    assert :ok = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)
    assert ModifierCalculator.get_all_modifiers(:player, id) == %{aspd_fixed_max: 7}
  end

  @tag game_mode: :pre_renewal
  test "grants a 30 percent attack speed rate and no accuracy or critical bonus", %{id: id} do
    assert :ok = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)
    assert ModifierCalculator.get_all_modifiers(:player, id) == %{aspd_rate_max: 30}
  end

  test "Decrease AGI prevents a fresh start and ends an existing Quicken", %{id: id} do
    assert :ok = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)
    assert :ok = Interpreter.apply_status(:player, id, :sc_decreaseagi, bypass_resistance: true)
    refute StatusStorage.has_status?(:player, id, :sc_onehand)
    assert {:error, :conflict} = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)
  end

  test "the cast clears every attack speed potion tier and lasts five minutes", %{
    id: id,
    player: player
  } do
    for potion <- [:sc_aspdpotion0, :sc_aspdpotion1, :sc_aspdpotion2, :sc_aspdpotion3] do
      assert :ok = Interpreter.apply_status(:player, id, potion, duration: 1_000)
      assert {:ok, ^player} = KnOnehand.cast(player, :self, 1, KnOnehand.definition())
      refute StatusStorage.has_status?(:player, id, potion)

      assert %{started_at: started_at, expires_at: expires_at} =
               StatusStorage.get_status(:player, id, :sc_onehand)

      assert expires_at - started_at == 300_000
    end
  end

  test "Quagmire and Don't Forget Me each end Quicken", %{id: id} do
    for debuff <- [:sc_quagmire, :sc_dontforgetme] do
      assert :ok = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)
      assert :ok = Interpreter.apply_status(:player, id, debuff, bypass_resistance: true)
      refute StatusStorage.has_status?(:player, id, :sc_onehand)
    end
  end

  test "either hand qualifies until the last sword is removed", %{id: id, player: player} do
    sword = 1_101
    dagger = 1_201
    definition = KnOnehand.definition()
    assert :ok = Interpreter.apply_status(:player, id, :sc_onehand, val1: 1)

    for equipment <- [
          %Equipment{right_hand: sword, left_hand: dagger},
          %Equipment{right_hand: dagger, left_hand: sword},
          %Equipment{left_hand: sword}
        ] do
      assert :ok =
               Caster.Player.check_weapon(put_in(player.stats.equipment, equipment), definition)

      Interpreter.enforce_weapon_requirements(:player, id, Stats.wielded_weapon_types(equipment))
      assert StatusStorage.has_status?(:player, id, :sc_onehand)
    end

    equipment = %Equipment{right_hand: dagger}

    assert {:error, :wrong_weapon} =
             Caster.Player.check_weapon(put_in(player.stats.equipment, equipment), definition)

    Interpreter.enforce_weapon_requirements(:player, id, Stats.wielded_weapon_types(equipment))
    refute StatusStorage.has_status?(:player, id, :sc_onehand)
  end
end
