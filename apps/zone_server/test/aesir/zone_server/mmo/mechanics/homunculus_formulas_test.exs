defmodule Aesir.ZoneServer.Mmo.Mechanics.HomunculusFormulasTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Mechanics.HomunculusFormulas.PreRenewal
  alias Aesir.ZoneServer.Mmo.Mechanics.HomunculusFormulas.Renewal

  test "derives independent baseline combat snapshots for both modes" do
    common = %{critical: 4, critical_rate: 0, perfect_dodge: 0}

    # Renewal adds the level stat weight (40 / 10 = 4) to every hom stat read.
    for {module, expected, delay} <- [
          {Renewal,
           %{
             atk: 115,
             atk_min: 15,
             atk_max: 31,
             hit: 230,
             flee: 64,
             def: 42,
             def_vit_share: 0,
             soft_def: 34,
             mdef: 30,
             soft_mdef: 25,
             matk: 98,
             matk_min: 98,
             matk_max: 98
           }, 603},
          {PreRenewal,
           %{
             atk: 40,
             atk_min: 40,
             atk_max: 71,
             hit: 80,
             flee: 60,
             def: 7,
             def_vit_share: 0,
             soft_def: 18,
             mdef: 9,
             soft_mdef: 34,
             matk: 50,
             matk_min: 50,
             matk_max: 50
           }, 616}
        ] do
      assert module.derive(input()) == %{
               combat_stats: Map.merge(common, expected),
               attack_delay_ms: delay
             }
    end
  end

  test "classic hard MDEF precedes Instruction Change while transient quotients stay incremental" do
    raw = %{stats() | int: 31}
    base = %{raw | int: 36, str: 35}
    effective = %{base | int: 41, vit: 47}

    inputs = %{
      input()
      | raw: raw,
        base: base,
        effective: effective,
        skin_rank: 4,
        modifiers: %{def: 15, mdef: 7}
    }

    assert %{combat_stats: %{def: 79, mdef: 43, soft_def: 48, soft_mdef: 41}} =
             Renewal.derive(inputs)

    assert %{combat_stats: %{def: 44, mdef: 18, soft_def: 47, soft_mdef: 64}} =
             PreRenewal.derive(inputs)
  end

  test "soft defenses preserve baseline and combined transient rounding stages" do
    base = %{stats() | vit: 19, agi: 21}
    inputs = %{input() | raw: base, base: base, effective: %{base | vit: 20, agi: 22, dex: 41}}

    assert %{combat_stats: %{soft_def: 35, soft_mdef: 26}} = Renewal.derive(inputs)
    assert %{combat_stats: %{soft_def: 20, soft_mdef: 34}} = PreRenewal.derive(inputs)

    inputs = %{inputs | effective: %{base | vit: 18, agi: 20, dex: 39}}
    assert %{combat_stats: %{soft_def: 35, soft_mdef: 26}} = Renewal.derive(inputs)
    assert %{combat_stats: %{soft_def: 18, soft_mdef: 34}} = PreRenewal.derive(inputs)
  end

  test "only Renewal transient LUK adds to accuracy, never natural critical or perfect dodge" do
    inputs = %{input() | effective: %{stats() | luk: 27}}

    assert %{
             combat_stats: %{hit: 236, flee: 67, critical: 10, critical_rate: 0, perfect_dodge: 0}
           } = Renewal.derive(inputs)

    assert %{combat_stats: %{hit: 80, flee: 60, critical: 10, critical_rate: 0, perfect_dodge: 0}} =
             PreRenewal.derive(inputs)
  end

  test "classic caps initial hard defenses before passive and flat additions" do
    base = %{stats() | vit: 1_000, int: 1_000}

    inputs = %{
      input()
      | raw: base,
        base: base,
        effective: base,
        skin_rank: 4,
        modifiers: %{def: 5, mdef: 2}
    }

    assert %{combat_stats: %{def: 120, mdef: 101}} = PreRenewal.derive(inputs)
  end

  test "status ATK joins the base in both modes; status weapon ATK moves only classic bounds" do
    inputs = %{input() | modifiers: %{batk: 9, watk: 20}}

    assert %{combat_stats: %{atk: 124, atk_min: 15, atk_max: 31}} = Renewal.derive(inputs)
    assert %{combat_stats: %{atk: 49, atk_min: 60, atk_max: 91}} = PreRenewal.derive(inputs)
  end

  test "weapon bounds come from base stats, so a transient STR or DEX leaves them" do
    inputs = %{input() | effective: %{stats() | str: 61, dex: 70, luk: 40}}

    assert %{combat_stats: %{atk_min: 15, atk_max: 31}} = Renewal.derive(inputs)
    assert %{combat_stats: %{atk_min: 40, atk_max: 71}} = PreRenewal.derive(inputs)
  end

  test "classic status weapon ATK holds each bound at zero" do
    inputs = %{input() | modifiers: %{watk: -60}}
    assert %{combat_stats: %{atk_min: 0, atk_max: 11}} = PreRenewal.derive(inputs)

    inputs = %{input() | modifiers: %{watk: -100}}
    assert %{combat_stats: %{atk_min: 0, atk_max: 0}} = PreRenewal.derive(inputs)
  end

  test "flat status MATK joins the fixed maximum in both modes" do
    inputs = %{input() | modifiers: %{matk: 30}}

    assert %{combat_stats: %{matk: 128, matk_min: 128, matk_max: 128}} = Renewal.derive(inputs)
    assert %{combat_stats: %{matk: 80, matk_min: 80, matk_max: 80}} = PreRenewal.derive(inputs)
  end

  test "the status ATK rate scales status ATK after the flat statuses in both modes" do
    inputs = %{input() | modifiers: %{batk: 9, batk_rate: 20}}

    # Renewal 124 + 124 * 20 / 100 = 148; classic 49 + 49 * 20 / 100 = 49 + 9.
    assert %{combat_stats: %{atk: 148}} = Renewal.derive(inputs)
    assert %{combat_stats: %{atk: 58}} = PreRenewal.derive(inputs)
  end

  test "classic excessive DEX collapses the weapon interval without inflating ATK" do
    dex = %{stats() | dex: 500}
    inputs = %{input() | base: dex, effective: dex}
    assert %{combat_stats: %{atk: 40, atk_min: 71, atk_max: 71}} = PreRenewal.derive(inputs)
  end

  test "attack delay distinguishes combined and separate truncation before haste" do
    inputs = %{input() | effective: %{stats() | agi: 11, dex: 11}}
    assert Renewal.derive(inputs).attack_delay_ms == 648
    assert PreRenewal.derive(inputs).attack_delay_ms == 661

    # Fleet level 5: renewal 648 - 648 * 5 / 100, classic 661 - 30 * 5.
    inputs = %{inputs | modifiers: %{aspd_fixed_max: 5, aspd_rate_max: 15}}
    assert Renewal.derive(inputs).attack_delay_ms == 616
    assert PreRenewal.derive(inputs).attack_delay_ms == 511
  end

  test "delay and haste limits remain bounded and accuracy floors at one" do
    zero = Map.new(stats(), fn {key, _value} -> {key, 0} end)
    inputs = %{input() | raw: zero, base: zero, effective: zero, base_attack_delay_ms: 20_000}

    for module <- [Renewal, PreRenewal] do
      assert module.derive(inputs).attack_delay_ms == 8_000
      assert module.derive(%{inputs | effective: %{zero | agi: 1_000}}).attack_delay_ms == 100

      assert %{combat_stats: %{hit: 1, flee: 1}} =
               module.derive(%{inputs | modifiers: %{hit: -1_000, flee: -1_000}})
    end

    # Only the final delay is bounded. Renewal takes the percentage of
    # 20_000 - 80 - 320 = 19_600 ms: 4_900, 20_580 and -9_800. Classic takes 10 ms
    # per point off 20_000 ms: 19_250, 20_050 and 18_500.
    for {haste, renewal, classic} <- [{75, 4_900, 8_000}, {-5, 8_000, 8_000}, {150, 100, 8_000}] do
      hasted = %{inputs | modifiers: %{aspd_fixed_max: haste, aspd_rate_max: haste}}
      assert Renewal.derive(hasted).attack_delay_ms == renewal
      assert PreRenewal.derive(hasted).attack_delay_ms == classic
    end

    # Renewal soft DEF keeps the level stat weight: 4 + 4 / 2.
    assert PreRenewal.derive(inputs).combat_stats.soft_def == 1
    assert Renewal.derive(inputs).combat_stats.soft_def == 6
  end

  defp input do
    %{
      level: 40,
      base_attack_delay_ms: 700,
      raw: stats(),
      base: stats(),
      effective: stats(),
      skin_rank: 0,
      modifiers: %{}
    }
  end

  defp stats, do: %{str: 31, agi: 20, vit: 18, int: 25, dex: 40, luk: 10}
end
