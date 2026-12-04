defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnergyCoatTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.EnergyCoat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  @id 1_000
  @target {:player, @id}

  setup do
    player = build(:player_state, character_id: @id, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, self())
    :ok = StatusStorage.apply_status(:player, @id, :sc_energycoat)
    :ok
  end

  defp entry, do: StatusStorage.get_status(:player, @id, :sc_energycoat)

  # per = (100 * sp / max_sp - 1) / 20, truncated toward zero.
  defp context(sp, max_sp, debits \\ nil),
    do: %{target: %{sp: sp, max_sp: max_sp, coat_debits: debits}}

  describe "metadata" do
    test "is a 5-minute buff mapped to client status id 49" do
      assert :sc_energycoat = EnergyCoat.id()
      assert %{properties: [:buff], duration: 300_000} = EnergyCoat.metadata()
    end
  end

  describe "absorb_damage/4 - damage reduction" do
    test "at full SP reduces a physical hit by 30% and spends 6 SP" do
      expect(PlayerSession, :debit_energy_coat, fn _pid, _generation, 6 -> :ok end)
      hit = %{damage: 1_000, is_short: true, dmg_type: :physical, element: :neutral}

      assert {:ok, 700, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(200, 200))
    end

    @tag game_mode: :renewal
    test "at half SP (per = 2) reduces a magic hit by 18%" do
      stub(PlayerSession, :debit_energy_coat, fn _pid, _generation, _amount -> :ok end)
      hit = %{damage: 1_000, is_short: false, dmg_type: :magic, element: :fire}

      assert {:ok, 820, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(100, 200))
    end

    @tag game_mode: :pre_renewal
    test "classic lets a magic hit through untouched and spends no SP" do
      reject(&PlayerSession.debit_energy_coat/3)
      hit = %{damage: 1_000, is_short: false, dmg_type: :magic, element: :fire}

      assert {:ok, 1_000, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(100, 200))
    end

    # Untagged: the SP interval is mode-shared, so this runs in both suites.
    test "at exactly 40% SP the interval below the boundary applies, not the one at it" do
      test_pid = self()

      stub(PlayerSession, :debit_energy_coat, fn _pid, _generation, amount ->
        send(test_pid, {:drain, amount})
      end)

      hit = %{damage: 1_000, is_short: true, dmg_type: :physical, element: :neutral}

      assert {:ok, 880, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(80, 200))

      assert_received {:drain, 3}
    end

    test "just above 40% SP moves up to the next interval" do
      stub(PlayerSession, :debit_energy_coat, fn _pid, _generation, _amount -> :ok end)
      hit = %{damage: 1_000, is_short: true, dmg_type: :physical, element: :neutral}

      assert {:ok, 820, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(82, 200))
    end

    test "at no SP (per = 0) still reduces by the base 6%" do
      stub(PlayerSession, :debit_energy_coat, fn _pid, _generation, _amount -> :ok end)
      hit = %{damage: 1_000, is_short: true, dmg_type: :physical, element: :neutral}

      assert {:ok, 940, %StatusEntry{}} =
               EnergyCoat.absorb_damage(@target, entry(), hit, context(20, 200))
    end
  end

  describe "absorb_damage/4 - removal" do
    test "removes when current SP cannot pay the drain" do
      reject(&PlayerSession.debit_energy_coat/3)
      hit = %{damage: 1_000, is_short: true, dmg_type: :physical, element: :neutral}

      assert {:remove, 940} = EnergyCoat.absorb_damage(@target, entry(), hit, context(1, 200))
    end
  end

  describe "charges the holder's session has not debited yet" do
    @hit %{damage: 50, is_short: true, dmg_type: :physical, element: :neutral}

    test "three hits at 1/100 SP before the debit lands deal 47, 47 and 50" do
      player =
        build(:player_state,
          character_id: @id,
          stats: %{combat_stats: %CombatStats{}, current_state: %{hp: 100, sp: 1}}
        )

      :ok = UnitRegistry.update_unit_state(:player, @id, player)
      %StatusEntry{generation: generation} = entry()
      expect(PlayerSession, :debit_energy_coat, fn _pid, ^generation, 1 -> :ok end)

      assert Interpreter.absorb_damage(:player, @id, 50, @hit) == 47
      assert Interpreter.absorb_damage(:player, @id, 50, @hit) == 47
      refute StatusStorage.has_status?(:player, @id, :sc_energycoat)
      assert Interpreter.absorb_damage(:player, @id, 50, @hit) == 50
    end

    test "a charge the published SP already includes is not counted again" do
      %StatusEntry{generation: generation} = held = entry()
      charged = %{held | state: Map.put(held.state, :charged, 6)}
      true = StatusStorage.replace_status_if_current(:player, @id, :sc_energycoat, held, charged)
      expect(PlayerSession, :debit_energy_coat, fn _pid, ^generation, 6 -> :ok end)

      # 162 of 200 SP is the 80-99 band; counting the 6 again would drop it to
      # 156, the band below (a 5 SP charge keeping 38).
      assert {:ok, 35, %StatusEntry{}} =
               EnergyCoat.absorb_damage(
                 @target,
                 entry(),
                 @hit,
                 context(162, 200, {generation, 6})
               )

      assert %{state: %{charged: 12}} = entry()
    end
  end

  describe "absorb_damage/4 - pass-through" do
    test "non weapon/magic hits pass through unmodified and do not drain" do
      reject(&PlayerSession.debit_energy_coat/3)
      e = entry()
      hit = %{damage: 500, is_short: true, dmg_type: :misc, element: :neutral}

      assert {:ok, 500, ^e} = EnergyCoat.absorb_damage(@target, e, hit, context(200, 200))
    end
  end
end
