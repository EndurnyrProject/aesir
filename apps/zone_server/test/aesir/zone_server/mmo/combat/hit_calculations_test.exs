defmodule Aesir.ZoneServer.Mmo.Combat.HitCalculationsTest do
  @moduledoc """
  Tests for hit/miss calculations in combat.
  """

  use ExUnit.Case, async: true
  doctest Aesir.ZoneServer.Mmo.Combat.HitCalculations

  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations

  describe "calculate_hit_result/2" do
    test "returns hit when perfect dodge is 0 and hit rate is high" do
      attacker = %{hit: 180, char_id: 1}
      target = %{flee: 80, perfect_dodge: 0, unit_id: 2}

      # Renewal uses the full combat HIT/FLEE values with no additional base rate.
      # With hit 180 and flee 80, the clamped hit rate is 100%.
      result = HitCalculations.calculate_hit_result(attacker, target)
      assert result == :hit
    end

    test "a hopeless hit rate still lands at the 5% floor" do
      attacker = %{hit: 50, char_id: 1}
      target = %{flee: 200, perfect_dodge: 0, unit_id: 2}

      # 50 - 200 is far below zero in both modes, so the rate sits on the floor.
      assert floor_hits(attacker, target) in 5..40
    end

    test "returns perfect_dodge when perfect dodge triggers" do
      attacker = %{hit: 120, char_id: 1}
      target = %{flee: 80, perfect_dodge: 1000, unit_id: 2}

      # With perfect_dodge 1000, should always trigger (rand(1000) < 1000 is always true)
      result = HitCalculations.calculate_hit_result(attacker, target)
      assert result == :perfect_dodge
    end

    test "perfect dodge takes priority over hit calculations" do
      # Even with impossible hit conditions, perfect dodge should trigger first
      attacker = %{hit: 999, char_id: 1}
      target = %{flee: 0, perfect_dodge: 1000, unit_id: 2}

      result = HitCalculations.calculate_hit_result(attacker, target)
      assert result == :perfect_dodge
    end

    test "perfect hit lands through a flee that would otherwise always miss" do
      attacker = %{hit: 0, char_id: 1, perfect_hit: 100}
      target = %{flee: 999, perfect_dodge: 0, unit_id: 2}

      assert HitCalculations.calculate_hit_result(attacker, target) == :hit
    end

    test "perfect dodge wins over perfect hit" do
      attacker = %{hit: 999, char_id: 1, perfect_hit: 100}
      target = %{flee: 0, perfect_dodge: 1000, unit_id: 2}

      assert HitCalculations.calculate_hit_result(attacker, target) == :perfect_dodge
    end

    test "an attacker without the perfect hit key still rolls at the floor against high flee" do
      attacker = %{hit: 0, char_id: 1}
      target = %{flee: 999, perfect_dodge: 0, unit_id: 2}

      assert floor_hits(attacker, target) in 5..40
    end

    test "a zero perfect hit chance never bypasses the accuracy roll" do
      attacker = %{hit: 0, char_id: 1, perfect_hit: 0}
      target = %{flee: 999, perfect_dodge: 0, unit_id: 2}

      assert floor_hits(attacker, target) in 5..40
    end

    test "a target held in a body state is always hit" do
      attacker = %{hit: 0, char_id: 1}

      # Petrified, frozen, stunned, asleep, imprisoned.
      for body_state <- [1, 2, 3, 4, 8] do
        target = %{flee: 999, perfect_dodge: 0, unit_id: 2, body_state: body_state}
        results = for _ <- 1..50, do: HitCalculations.calculate_hit_result(attacker, target)

        assert Enum.uniq(results) == [:hit]
      end
    end

    test "a petrifying or burning target still rolls its accuracy" do
      attacker = %{hit: 0, char_id: 1}

      for body_state <- [6, 7] do
        target = %{flee: 999, perfect_dodge: 0, unit_id: 2, body_state: body_state}

        assert floor_hits(attacker, target) in 5..40
      end
    end

    test "a body state does not stop a perfect dodge" do
      attacker = %{hit: 0, char_id: 1}
      target = %{flee: 999, perfect_dodge: 1000, unit_id: 2, body_state: 3}

      assert HitCalculations.calculate_hit_result(attacker, target) == :perfect_dodge
    end

    @tag game_mode: :renewal
    test "handles balanced Renewal hit/flee scenarios" do
      assert_balanced_hit_rate(180)
    end

    @tag game_mode: :pre_renewal
    test "handles balanced classic hit/flee scenarios" do
      assert_balanced_hit_rate(100)
    end
  end

  defp assert_balanced_hit_rate(hit) do
    :rand.seed(:exsss, {13, 17, 19})
    attacker = %{hit: hit, char_id: 1}
    target = %{flee: 100, perfect_dodge: 0, unit_id: 2}

    # Both fixtures have an 80% hit rate under their booted ruleset.
    # Run multiple times to get statistical distribution
    results =
      for _ <- 1..100 do
        HitCalculations.calculate_hit_result(attacker, target)
      end

    # Should have both hits and misses in a large sample
    unique_results = results |> Enum.uniq() |> Enum.sort()
    assert :hit in unique_results
    assert :miss in unique_results
    refute :perfect_dodge in unique_results

    # Roughly 80% should be hits (allowing for random variance)
    hit_count = Enum.count(results, &(&1 == :hit))
    # Allow reasonable variance
    assert hit_count >= 60
    assert hit_count <= 95
  end

  # Hits out of 400 seeded rolls; a 5% rate expects 20.
  defp floor_hits(attacker, target) do
    :rand.seed(:exsss, {13, 17, 19})

    1..400
    |> Enum.map(fn _ -> HitCalculations.calculate_hit_result(attacker, target) end)
    |> Enum.count(&(&1 == :hit))
  end

  describe "calculate_hit_rate/2" do
    test "hit_rate_taken_flat is subtracted from the raw rate before the clamp" do
      # 200 - 50 - 50 is 100 in Renewal and 180 in classic: both clamp to 100,
      # where subtracting after the clamp would give 50.
      assert HitCalculations.calculate_hit_rate(%{hit: 200}, %{flee: 50, hit_rate_taken_flat: 50}) ==
               100

      assert HitCalculations.calculate_hit_rate(%{hit: 100}, %{flee: 50, hit_rate_taken_flat: 500}) ==
               5
    end

    test "calculates basic hit rate formula" do
      attacker = %{hit: 200}
      target = %{flee: 100}

      # 200 - 100 = 100
      assert HitCalculations.calculate_hit_rate(attacker, target) == 100
    end

    test "clamps hit rate to maximum 100" do
      attacker = %{hit: 200}
      target = %{flee: 50}

      # 200 - 50 = 150, clamped to 100
      assert HitCalculations.calculate_hit_rate(attacker, target) == 100
    end

    test "clamps hit rate to the 5% minimum" do
      attacker = %{hit: 50}
      target = %{flee: 200}

      assert HitCalculations.calculate_hit_rate(attacker, target) == 5
    end

    test "hit_rate_bonus_flat adds after the clamp and re-clamps" do
      # A rate clamped to the 5% floor still gains the flat bonus (Rapid Smiting's +20)...
      assert HitCalculations.calculate_hit_rate(%{hit: 0, hit_rate_bonus_flat: 20}, %{flee: 1000}) ==
               25

      # ...and a rate already at 100 stays at 100.
      assert HitCalculations.calculate_hit_rate(%{hit: 200, hit_rate_bonus_flat: 20}, %{flee: 50}) ==
               100
    end

    test "hit_rate_bonus_pct scales a negative raw rate further below the floor" do
      attacker = %{hit: 0, hit_rate_bonus_pct: 2000}
      target = %{flee: 1000}

      assert HitCalculations.calculate_hit_rate(attacker, target) == 5
    end

    test "hit_rate_bonus_pct is clamped back to 100 when it overshoots" do
      attacker = %{hit: 180, hit_rate_bonus_pct: 400}
      target = %{flee: 160}

      # 180 - 160 = 20. The 400% bonus scales that to 100.
      assert HitCalculations.calculate_hit_rate(attacker, target) == 100
    end

    test "a negative relative bonus is clamped back to the floor" do
      assert HitCalculations.calculate_hit_rate(%{hit: 200, hit_rate_bonus_pct: -200}, %{flee: 0}) ==
               5
    end

    @tag game_mode: :renewal
    test "raw_hit_rate_bonus joins the raw rate before the clamp and the relative bonuses" do
      # 100 - 105 + 10 = 5: added after the clamp it would give 5 + 10 = 15.
      assert HitCalculations.calculate_hit_rate(%{hit: 100, raw_hit_rate_bonus: 10}, %{flee: 105}) ==
               5

      # (100 - 90 + 10) + 50% = 30: added after the relative bonus it would give 25.
      attacker = %{hit: 100, raw_hit_rate_bonus: 10, hit_rate_bonus_pct: 50}
      assert HitCalculations.calculate_hit_rate(attacker, %{flee: 90}) == 30
    end
  end

  describe "perfect_hit_triggered?/1" do
    test "never triggers without the key, at 0, or with a negative chance" do
      for attacker <- [%{hit: 10}, %{perfect_hit: 0}, %{perfect_hit: -10}] do
        results = for _ <- 1..100, do: HitCalculations.perfect_hit_triggered?(attacker)

        assert Enum.uniq(results) == [false]
      end
    end

    test "always triggers at the full percent chance" do
      results = for _ <- 1..50, do: HitCalculations.perfect_hit_triggered?(%{perfect_hit: 100})

      assert Enum.uniq(results) == [true]
    end

    test "rolls against a percent scale" do
      results = for _ <- 1..2000, do: HitCalculations.perfect_hit_triggered?(%{perfect_hit: 50})

      triggered = Enum.count(results, & &1)

      assert triggered > 800
      assert triggered < 1200
    end
  end

  describe "perfect_dodge_triggered?/1" do
    test "never triggers with perfect_dodge 0" do
      target = %{perfect_dodge: 0}

      # Run multiple times to ensure it never triggers
      results =
        for _ <- 1..100 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      assert Enum.all?(results, &(&1 == false))
    end

    test "always triggers with perfect_dodge 1000" do
      target = %{perfect_dodge: 1000}

      # Should always trigger since rand(1000) < 1000 is always true
      results =
        for _ <- 1..20 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      assert Enum.all?(results, &(&1 == true))
    end

    test "never triggers with negative perfect_dodge" do
      target = %{perfect_dodge: -10}

      # Should never trigger with negative values
      results =
        for _ <- 1..50 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      assert Enum.all?(results, &(&1 == false))
    end

    test "triggers probabilistically with medium perfect_dodge" do
      # 50% chance
      target = %{perfect_dodge: 500}

      # Run many times to get statistical distribution
      results =
        for _ <- 1..200 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      # Should have both true and false results
      unique_results = results |> Enum.uniq() |> Enum.sort()
      assert true in unique_results
      assert false in unique_results

      # Roughly 50% should be true (allowing for random variance)
      true_count = Enum.count(results, &(&1 == true))
      # Allow reasonable variance around 100
      assert true_count >= 75
      assert true_count <= 125
    end

    test "handles low perfect_dodge values" do
      # 1% chance
      target = %{perfect_dodge: 10}

      # Run many times - should mostly be false with occasional true
      results =
        for _ <- 1..1000 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      # Should have both results but mostly false
      assert true in results
      assert false in results

      true_count = Enum.count(results, &(&1 == true))
      # Should be roughly 1% (10 out of 1000), but allow variance
      # Allow generous variance for randomness
      assert true_count <= 30
    end

    test "handles edge case perfect_dodge values" do
      # Test value 1 (very low chance)
      target = %{perfect_dodge: 1}

      results =
        for _ <- 1..1000 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      # Should have at least some false results
      assert false in results

      # Test value 999 (very high chance)
      target = %{perfect_dodge: 999}

      results =
        for _ <- 1..100 do
          HitCalculations.perfect_dodge_triggered?(target)
        end

      # Should have at least some true results
      assert true in results
    end
  end

  describe "integration scenarios" do
    test "realistic combat scenarios" do
      # Novice vs Novice
      novice_attacker = %{hit: 195, char_id: 1}
      novice_target = %{flee: 110, perfect_dodge: 5, unit_id: 2}

      # Should mostly hit with occasional misses and very rare perfect dodges
      results =
        for _ <- 1..100 do
          HitCalculations.calculate_hit_result(novice_attacker, novice_target)
        end

      assert :hit in results
      # hit rate = 195 - 110 = 85%, should be mostly hits

      # High level vs High level
      expert_attacker = %{hit: 250, char_id: 3}
      expert_target = %{flee: 160, perfect_dodge: 20, unit_id: 4}

      results =
        for _ <- 1..100 do
          HitCalculations.calculate_hit_result(expert_attacker, expert_target)
        end

      # hit rate = 250 - 160 = 90%, should be mostly hits
      assert :hit in results

      # Tank vs DPS (high flee vs high hit)
      dps_attacker = %{hit: 280, char_id: 5}
      tank_target = %{flee: 180, perfect_dodge: 30, unit_id: 6}

      results =
        for _ <- 1..100 do
          HitCalculations.calculate_hit_result(dps_attacker, tank_target)
        end

      # hit rate = 280 - 180 = 100%, so only perfect dodges avoid hits
      unique_results = results |> Enum.uniq() |> Enum.sort()
      assert :hit in unique_results
      # May have some perfect dodges due to 3% chance
    end

    test "extreme scenarios" do
      :rand.seed(:exsss, {13, 17, 19})
      # Impossible to hit (except perfect dodge doesn't apply to attacker)
      weak_attacker = %{hit: 185, char_id: 1}
      dodge_master = %{flee: 400, perfect_dodge: 200, unit_id: 2}

      results =
        for _ <- 1..50 do
          HitCalculations.calculate_hit_result(weak_attacker, dodge_master)
        end

      # Should be mostly perfect dodges and misses, with hits only at the floor.
      # hit rate = 185 - 400 = -215 -> 5%
      assert Enum.count(results, &(&1 == :hit)) <= 10
      assert :perfect_dodge in results

      # Guaranteed hit scenario (ignoring perfect dodge)
      master_attacker = %{hit: 400, char_id: 3}
      sitting_duck = %{flee: 110, perfect_dodge: 0, unit_id: 4}

      results =
        for _ <- 1..50 do
          HitCalculations.calculate_hit_result(master_attacker, sitting_duck)
        end

      # hit rate = 400 - 110 = 290 -> 100%, so every attack hits.
      assert Enum.all?(results, &(&1 == :hit))
    end
  end
end

defmodule Aesir.ZoneServer.Mmo.Combat.HitRateExamplesTest do
  use ExUnit.Case,
    async: true,
    parameterize: [
      %{attacker: %{hit: 170}, flee: 110, renewal: 60, classic: 100},
      %{attacker: %{hit: 230}, flee: 80, renewal: 100, classic: 100},
      %{attacker: %{hit: 140}, flee: 150, renewal: 5, classic: 70},
      %{attacker: %{hit: 200}, flee: 120, renewal: 80, classic: 100},
      %{attacker: %{hit: 280}, flee: 200, renewal: 80, classic: 100},
      %{attacker: %{hit: 180}, flee: 100, renewal: 80, classic: 100},
      %{attacker: %{hit: 81}, flee: 1, renewal: 80, classic: 100},
      %{attacker: %{hit: 80}, flee: 0, renewal: 80, classic: 100},
      %{attacker: %{hit: 100}, flee: 100, renewal: 5, classic: 80},
      %{attacker: %{hit: 180, hit_rate_bonus_pct: 50}, flee: 150, renewal: 45, classic: 100},
      %{attacker: %{hit: 100, hit_rate_bonus_pct: 50}, flee: 150, renewal: 5, classic: 45},
      # The relative bonus scales the raw rate before the clamp: 150 / 2 = 75 in
      # Renewal and 230 / 2 = 115 -> 100 in classic.
      %{attacker: %{hit: 200, hit_rate_bonus_pct: -50}, flee: 50, renewal: 75, classic: 100},
      # Bash 10 (+50% skill) stacked with Weaponry Research 10 (+20% passive)
      # compounds to 1.8x, not the 1.7x the two would give if summed: in
      # Renewal 30 * 1.5 * 1.2 = 54, never 30 * 1.7 = 51.
      %{
        attacker: %{hit: 70, skill_hit_rate_bonus_pct: 50, hit_rate_bonus_pct: 20},
        flee: 40,
        renewal: 54,
        classic: 100
      },
      # Either bonus alone is a single relative step, so both spellings agree.
      %{attacker: %{hit: 70, skill_hit_rate_bonus_pct: 50}, flee: 40, renewal: 45, classic: 100},
      %{attacker: %{hit: 70, hit_rate_bonus_pct: 50}, flee: 40, renewal: 45, classic: 100}
    ]

  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations

  @tag game_mode: :renewal
  test "Renewal base and relative bonuses", %{attacker: attacker, flee: flee, renewal: expected} do
    assert HitCalculations.calculate_hit_rate(attacker, %{flee: flee}) == expected
  end

  @tag game_mode: :pre_renewal
  test "classic base and relative bonuses", %{attacker: attacker, flee: flee, classic: expected} do
    assert HitCalculations.calculate_hit_rate(attacker, %{flee: flee}) == expected
  end
end
