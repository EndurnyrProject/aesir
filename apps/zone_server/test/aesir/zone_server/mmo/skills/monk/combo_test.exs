defmodule Aesir.ZoneServer.Mmo.Skills.Monk.ComboTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  setup :setup_ets_tables

  test "opens a generation-tagged window that names no required target" do
    combo = Combo.open(Combo.new(), :quadruple, 1_500)

    assert combo.stage == :quadruple
    assert combo.deadline == 1_500
    assert combo.generation == 1
    assert Combo.open?(combo, :quadruple, 1_499)
    refute Combo.open?(combo, :thrust, 1_499)
    refute Combo.open?(combo, :quadruple, 1_500)
  end

  test "matching expiry and explicit cancellation invalidate stale generations" do
    combo = Combo.open(Combo.new(), :quadruple, 1_500)

    assert Combo.expire(combo, combo.generation + 1, 2_000) == combo
    assert Combo.expire(combo, combo.generation, 1_499) == combo

    expired = Combo.expire(combo, combo.generation, 1_500)
    assert expired.stage == :idle
    assert expired.deadline == nil
    assert expired.generation == 2

    reopened = Combo.open(expired, :quadruple, 3_000)
    cancelled = Combo.cancel(reopened)
    assert cancelled.stage == :idle
    assert cancelled.generation == reopened.generation + 1
    assert Combo.cancel(cancelled) == cancelled
  end

  describe "open_after_trifecta/3" do
    test "lasts until skills are usable again, at least the attack motion, plus 300 ms" do
      caster = trifecta_caster(%{272 => 1}, 1_600)

      opened = Combo.open_after_trifecta(caster, 1_000, 400)
      assert %{stage: :quadruple, deadline: 1_900} = opened.combo
      assert %{deadline: 2_100} = Combo.open_after_trifecta(caster, 1_000, 800).combo
    end

    test "holds the caster's attacks and walking until the window ends" do
      opened = Combo.open_after_trifecta(trifecta_caster(%{272 => 1}, 1_600), 1_000, 400)

      assert opened.attack_lock_until == 1_900
      assert opened.walk_delay_until == 1_900
    end

    test "without Raging Quadruple Blow it opens nothing, holds nothing and ends an open window" do
      caster = %{trifecta_caster(%{}, 1_600) | combo: Combo.open(Combo.new(), :thrust, 5_000)}

      closed = Combo.open_after_trifecta(caster, 1_000, 400)
      assert closed.combo.stage == :idle
      assert closed.attack_lock_until == 0
      refute_receive {:combo_timeout, _generation}, 50
    end
  end

  describe "open_follow_up/4" do
    test "a delay shorter than the attack motion still opens the window for the motion plus 300 ms" do
      # ASPD 150 is a 500 ms attack motion, longer than the 200 ms delay.
      {spheres, _entry} = SpiritSpheres.summon(SpiritSpheres.new(), 9_999_999, 5)

      caster = %PlayerState{
        character_id: System.unique_integer([:positive]),
        stats: %{progression: %{learned_skills: %{273 => 1}}, derived_stats: %{aspd: 150}},
        spirit_spheres: spheres,
        combo: Combo.new()
      }

      assert {:ok, opened} = Combo.open_follow_up(caster, :quadruple, 1_000, 200)
      assert %{stage: :thrust, deadline: 1_800} = opened.combo
      assert opened.attack_lock_until == 1_800
    end
  end

  describe "open_beast_strafing/2" do
    test "lasts 2000 ms, or the attack motion when that is longer, and locks nothing" do
      # ASPD 150 is a 500 ms attack motion and ASPD -50 a 2500 ms one.
      opened = Combo.open_beast_strafing(strafing_caster(150), 1_000)

      assert %{stage: :beast_strafing, deadline: 3_000} = opened.combo
      assert opened.attack_lock_until == 0
      assert opened.walk_delay_until == strafing_caster(150).walk_delay_until

      assert %{deadline: 3_500} = Combo.open_beast_strafing(strafing_caster(-50), 1_000).combo
    end

    test "opens nothing without Beast Strafing" do
      caster = put_in(strafing_caster(150).stats.link_skills, %{})

      assert Combo.open_beast_strafing(caster, 1_000) == caster
    end
  end

  defp strafing_caster(aspd) do
    %PlayerState{
      stats: %{
        progression: %{learned_skills: %{}},
        link_skills: %{499 => 1},
        derived_stats: %{aspd: aspd}
      },
      combo: Combo.new()
    }
  end

  defp trifecta_caster(learned, act_delay_until) do
    %PlayerState{
      stats: %{progression: %{learned_skills: learned}},
      act_delay_until: act_delay_until,
      combo: Combo.new()
    }
  end

  describe "end_on_attack/2" do
    test "ends the window the skill effect left untouched" do
      before = Combo.open(Combo.new(), :quadruple, 1_500)

      ended = Combo.end_on_attack(before, before)

      assert ended.stage == :idle
      refute Combo.open?(ended, 1_000)
      assert ended.generation == before.generation + 1
    end

    test "keeps a window the effect opened or closed itself" do
      before = Combo.open(Combo.new(), :quadruple, 1_500)
      opened = Combo.open(before, :thrust, 3_000)
      closed = Combo.cancel(before)

      assert Combo.end_on_attack(before, opened) == opened
      assert Combo.end_on_attack(before, closed) == closed
    end

    test "keeps a window when none was open and the effect opened one" do
      opened = Combo.open(Combo.new(), :quadruple, 1_500)

      assert Combo.end_on_attack(Combo.new(), opened) == opened
      assert Combo.end_on_attack(Combo.new(), Combo.new()).stage == :idle
    end
  end

  test "check refuses silently outside the listed stages or after the deadline" do
    now = 1_000
    combo = Combo.open(Combo.new(), :chain_crush, now + 500)

    assert :ok = Combo.check(combo, [:extremity, :chain_crush], now)
    assert {:error, :invalid_combo} = Combo.check(combo, [:extremity, :tiger_fist], now)
    assert {:error, :invalid_combo} = Combo.check(combo, :chain_crush, now + 500)
    assert {:error, :invalid_combo} = Combo.check(Combo.new(), :chain_crush, now)
  end

  describe "use_target/5" do
    setup do
      now = System.monotonic_time(:millisecond)
      open = Combo.open(Combo.new(), :quadruple, now + 60_000)
      %{caster: %{character_id: 1, combo: open}}
    end

    test "aims a follow-up at the attack target while its window opens and its conditions pass",
         %{caster: caster} do
      assert Combo.use_target(caster, 272, {:unit, 7}, 9, fn -> true end) == {:unit, 9}
      assert Combo.use_target(caster, 271, {:unit, 7}, 9, fn -> true end) == {:unit, 9}
    end

    test "without an attack target a self-aimed use has no target and a named unit stays",
         %{caster: caster} do
      assert Combo.use_target(caster, 272, :self, nil, fn -> true end) == {:unit, 0}
      assert Combo.use_target(caster, 272, {:unit, 7}, nil, fn -> true end) == {:unit, 7}
    end

    test "outside a passing window only a self-aimed follow-up takes the attack target",
         %{caster: caster} do
      assert Combo.use_target(caster, 273, :self, 9, fn -> false end) == {:unit, 9}
      assert Combo.use_target(caster, 273, {:unit, 7}, 9, fn -> false end) == {:unit, 7}
      assert Combo.use_target(caster, 271, :self, 9, fn -> false end) == :self
    end

    test "marks a use aimed by its window or as a self-aimed follow-up as a combo",
         %{caster: caster} do
      assert {{:unit, 9}, true} = Combo.aim(caster, 272, :self, 9, fn -> true end)
      assert {{:unit, 9}, true} = Combo.aim(caster, 273, :self, 9, fn -> false end)
      assert {{:unit, 7}, false} = Combo.aim(caster, 271, {:unit, 7}, 9, fn -> false end)
    end

    test "aims Beast Strafing at the attack target only while its window passes" do
      now = System.monotonic_time(:millisecond)
      caster = %{character_id: 1, combo: Combo.open(Combo.new(), :beast_strafing, now + 60_000)}

      assert {{:unit, 9}, true} = Combo.aim(caster, 499, {:unit, 7}, 9, fn -> true end)
      assert {{:unit, 7}, true} = Combo.aim(caster, 499, {:unit, 7}, nil, fn -> true end)
      assert {:self, false} = Combo.aim(caster, 499, :self, 9, fn -> false end)
    end

    test "leaves other skills alone", %{caster: caster} do
      assert Combo.use_target(caster, 5, :self, 9, fn -> true end) == :self
    end
  end

  describe "follow_up_stage/2" do
    test "Raging Thrust opens the extremity window for each Champion follow-up" do
      assert Combo.follow_up_stage(:thrust, ctx([371], 1)) == :extremity
      assert Combo.follow_up_stage(:thrust, ctx([371], 0)) == :idle
      assert Combo.follow_up_stage(:thrust, ctx([372], 2)) == :extremity
      assert Combo.follow_up_stage(:thrust, ctx([372], 1)) == :idle
      assert Combo.follow_up_stage(:thrust, ctx([271], 4, true)) == :extremity
      assert Combo.follow_up_stage(:thrust, ctx([271], 4, false)) == :idle
      assert Combo.follow_up_stage(:thrust, ctx([271], 3, true)) == :idle
      assert Combo.follow_up_stage(:thrust, ctx([], 5, true)) == :idle
    end

    test "Raging Quadruple Blow opens Thrust's window with a sphere and Thrust known" do
      assert Combo.follow_up_stage(:quadruple, ctx([273], 1)) == :thrust
      assert Combo.follow_up_stage(:quadruple, ctx([273], 0)) == :idle
      assert Combo.follow_up_stage(:quadruple, ctx([], 5)) == :idle
    end

    test "Glacier Fist opens its window only toward Chain Crush" do
      assert Combo.follow_up_stage(:tiger_fist, ctx([372], 2)) == :tiger_fist
      assert Combo.follow_up_stage(:tiger_fist, ctx([372], 1)) == :idle
      assert Combo.follow_up_stage(:tiger_fist, ctx([271, 371], 5, true)) == :idle
    end

    test "Chain Crush opens its window toward Asura in every mode" do
      assert Combo.follow_up_stage(:chain_crush, ctx([271], 1, true)) == :chain_crush
      assert Combo.follow_up_stage(:chain_crush, ctx([271], 0, true)) == :idle
      assert Combo.follow_up_stage(:chain_crush, ctx([271], 1, false)) == :idle
    end

    @tag game_mode: :renewal
    test "renewal Chain Crush never opens toward Glacier Fist" do
      assert Combo.follow_up_stage(:chain_crush, ctx([371], 5)) == :idle
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Chain Crush loops back into Glacier Fist" do
      assert Combo.follow_up_stage(:chain_crush, ctx([371], 1)) == :chain_crush
      assert Combo.follow_up_stage(:chain_crush, ctx([371], 0)) == :idle
    end
  end

  defp ctx(known, spheres, fury? \\ false) do
    %{learned: Map.new(known, &{&1, 5}), spheres: spheres, fury?: fury?}
  end
end
