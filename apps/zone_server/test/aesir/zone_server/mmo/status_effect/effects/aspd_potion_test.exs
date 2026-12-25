defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.AspdPotionTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.Factory, as: RowFactory
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats, as: HomunculusStats
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  describe "a player with 100 AGI, 0 DEX and a weapon speed of 1000 in classic, 100 in renewal" do
    setup do
      stub(JobManagement, :get_base_aspd, fn :swordman, :fist ->
        {:ok, mode_value(100, 1_000)}
      end)

      id = System.unique_integer([:positive])

      character =
        RowFactory.build(:character,
          id: id,
          account_id: id,
          class: 1,
          job_level: 1,
          agi: 100,
          dex: 0
        )

      player = PlayerState.new(character)
      :ok = UnitRegistry.register_player(player, self())
      %{id: id, stats: Calculator.calculate_stats(player.stats, id)}
    end

    @tag game_mode: :pre_renewal
    test "classic tiers cut the attack delay by 10, 15, 20 and 25 percent whatever the item passes",
         %{id: id, stats: stats} do
      # Motion 1000 - 1000 * 4 * 100 / 1000 = 600, delay twice that.
      assert attack_delay(stats) == 1_200

      for {potion, delay} <- [
            sc_aspdpotion0: 1_080,
            sc_aspdpotion1: 1_020,
            sc_aspdpotion2: 960,
            sc_aspdpotion3: 900
          ] do
        assert stats |> drink(id, potion, 0) |> attack_delay() == delay
        :ok = Interpreter.remove_status(:player, id, potion)
      end
    end

    @tag game_mode: :pre_renewal
    test "the classic cut adds to the strongest quicken and Berserk before the penalties",
         %{id: id, stats: stats} do
      for {status, opts} <- [
            sc_twohandquicken: [val1: 1, val2: 300],
            sc_onehand: [val1: 1, val2: 300],
            sc_berserk: [val1: 1],
            sc_steelbody: [val1: 1]
          ] do
        :ok = StatusStorage.apply_status(:player, id, status, opts)
      end

      # 1000 - 300 - 300 - 250 + 250 = 400 thousandths of a 600 ms motion.
      assert stats |> drink(id, :sc_aspdpotion3, 0) |> attack_delay() == 480
    end

    @tag game_mode: :renewal
    test "renewal adds the value the item passes to the flat attack speed",
         %{id: id, stats: stats} do
      # sqrt(100 * 100 / 2) / 4 + 196 = 213.67, then value * 100 / 200, minus 100.
      assert stats.derived_stats.aspd == 113
      assert drink(stats, id, :sc_aspdpotion2, 9).derived_stats.aspd == 118
    end

    test "only the highest tier held counts, and the next one counts when it ends",
         %{id: id, stats: stats} do
      # The weaker tier passes the higher renewal value, and still yields.
      low = drink(stats, id, :sc_aspdpotion0, 20)
      assert low.derived_stats.aspd == mode_value(123, 146)

      high = drink(low, id, :sc_aspdpotion1, 4)
      assert high.derived_stats.aspd == mode_value(115, 149)

      again = drink(high, id, :sc_aspdpotion0, 20)
      assert again.derived_stats.aspd == mode_value(115, 149)

      :ok = Interpreter.remove_status(:player, id, :sc_aspdpotion1)
      ended = Calculator.calculate_status_change(again, id, :sc_aspdpotion1, :removed)
      assert ended.derived_stats.aspd == mode_value(123, 146)
    end
  end

  describe "a Homunculus with 20 AGI, 40 DEX and a 700 ms base delay" do
    setup do
      homunculus =
        :homunculus_state
        |> build(
          lifecycle: :active,
          world_gid: System.unique_integer([:positive]),
          level: 40,
          agi: 20,
          dex: 40,
          hp: 100,
          max_hp: 100,
          sp: 10,
          max_sp: 10,
          attack_delay_ms: 700,
          map_name: "aspd_potion_test",
          x: 10,
          y: 10
        )
        |> HomunculusStats.recompute()

      :ok =
        UnitRegistry.register_unit(
          :homunculus,
          homunculus.world_gid,
          HomunculusState,
          homunculus,
          self()
        )

      %{homunculus: homunculus}
    end

    @tag game_mode: :renewal
    test "renewal takes the value the item passes as a percentage of the attack delay",
         %{homunculus: homunculus} do
      # 700 - 700 * 44 / 1000 - 24 * 700 / 250 = 603, then 603 - 603 * 9 / 100.
      assert homunculus.attack_delay_ms == 603
      assert drink(homunculus, :sc_aspdpotion2, 9).attack_delay_ms == 549
    end

    @tag game_mode: :pre_renewal
    test "classic tiers take 100, 150, 200 and 250 ms off the attack delay",
         %{homunculus: homunculus} do
      # (1000 - 4 * 20 - 40) * 700 / 1000 = 616.
      assert homunculus.attack_delay_ms == 616

      for {potion, delay} <- [
            sc_aspdpotion0: 516,
            sc_aspdpotion1: 466,
            sc_aspdpotion2: 416,
            sc_aspdpotion3: 366
          ] do
        assert drink(homunculus, potion, 0).attack_delay_ms == delay
        :ok = Interpreter.remove_status(:homunculus, homunculus.world_gid, potion)
      end
    end

    test "only the highest tier held counts", %{homunculus: homunculus} do
      drink(homunculus, :sc_aspdpotion1, 4)
      # Renewal 603 - 603 * 4 / 100, classic 616 - 150.
      assert drink(homunculus, :sc_aspdpotion0, 20).attack_delay_ms == mode_value(579, 466)
    end

    test "Fleet and a potion come off the attack delay as one sum",
         %{homunculus: %{world_gid: gid} = homunculus} do
      :ok = Interpreter.apply_status(:homunculus, gid, :sc_fleet, val1: 5, val2: 150, val3: 30)

      # Renewal 603 - 603 * (5 + 9) / 100, classic 616 - 30 * 5 - 200.
      assert drink(homunculus, :sc_aspdpotion2, 9).attack_delay_ms == mode_value(519, 266)
    end

    @tag game_mode: :renewal
    test "Quagmire takes Fleet out of the sum and leaves the potion",
         %{homunculus: %{world_gid: gid} = homunculus} do
      :ok = StatusStorage.apply_status(:homunculus, gid, :sc_fleet, val1: 5, val2: 150, val3: 30)
      :ok = StatusStorage.apply_status(:homunculus, gid, :sc_quagmire, val1: 1, val2: 10)

      # AGI 10 and DEX 30: 700 - 700 * 34 / 1000 - 14 * 700 / 250 = 638, then 638 * 9 / 100 off.
      assert drink(homunculus, :sc_aspdpotion2, 9).attack_delay_ms == 581
    end
  end

  defp drink(stats, id, potion, value) do
    :ok = Interpreter.apply_status(:player, id, potion, val1: value, duration: 60_000)
    Calculator.calculate_status_change(stats, id, potion, :apply)
  end

  defp drink(%HomunculusState{world_gid: gid} = homunculus, potion, value) do
    :ok = Interpreter.apply_status(:homunculus, gid, potion, val1: value, duration: 60_000)
    modifiers = ModifierCalculator.get_all_modifiers(:homunculus, gid)
    statuses = StatusStorage.get_unit_statuses(:homunculus, gid)
    HomunculusStats.recompute(homunculus, modifiers, statuses)
  end

  defp attack_delay(stats), do: AttackSpeed.calculate_delay_from_stats(stats)

  defp mode_value(renewal, pre_renewal) do
    %{renewal: renewal, pre_renewal: pre_renewal}[GameMode.mode()]
  end
end
