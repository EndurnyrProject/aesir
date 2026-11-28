defmodule Aesir.ZoneServer.Mmo.Skill.AuditTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Audit
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.HighWizard.HwGravitation
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoTripleattack
  alias Aesir.ZoneServer.Mmo.Skills.Paladin.PaPressure

  describe "expand_levels/3" do
    test "a scalar value applies to every level" do
      assert Audit.expand_levels(8, "Amount", 5) == [8, 8, 8, 8, 8]
    end

    test "an explicit full list is returned unchanged" do
      entries = [
        %{"Level" => 1, "Amount" => 8},
        %{"Level" => 2, "Amount" => 15},
        %{"Level" => 3, "Amount" => 20}
      ]

      assert Audit.expand_levels(entries, "Amount", 3) == [8, 15, 20]
    end

    test "a sparse list with a linear step-1 trend extrapolates the diff" do
      entries = [
        %{"Level" => 1, "Amount" => 10},
        %{"Level" => 2, "Amount" => 20},
        %{"Level" => 3, "Amount" => 30}
      ]

      assert Audit.expand_levels(entries, "Amount", 5) == [10, 20, 30, 40, 50]
    end

    test "a sparse list with a step-2 trend extrapolates every other level" do
      entries = [
        %{"Level" => 1, "Amount" => 10},
        %{"Level" => 2, "Amount" => 10},
        %{"Level" => 3, "Amount" => 20},
        %{"Level" => 4, "Amount" => 20}
      ]

      assert Audit.expand_levels(entries, "Amount", 6) == [10, 10, 20, 20, 30, 30]
    end

    test "a sparse list with no matching trend fills with the last listed value" do
      entries = [
        %{"Level" => 1, "Amount" => 10},
        %{"Level" => 2, "Amount" => 25},
        %{"Level" => 3, "Amount" => 27}
      ]

      assert Audit.expand_levels(entries, "Amount", 5) == [10, 25, 27, 27, 27]
    end

    test "a decreasing trend that would cross below 1 caps at 1 and stops decreasing" do
      entries = [
        %{"Level" => 1, "Amount" => 5},
        %{"Level" => 2, "Amount" => 3},
        %{"Level" => 3, "Amount" => 1}
      ]

      assert Audit.expand_levels(entries, "Amount", 5) == [5, 3, 1, 1, 1]
    end

    test "a single-entry list has no step to try and fills with the last (only) value" do
      entries = [%{"Level" => 1, "Amount" => 8}]

      assert Audit.expand_levels(entries, "Amount", 5) == [8, 8, 8, 8, 8]
    end
  end

  describe "compare/3" do
    @definition %Definition{
      id: 5,
      name: :sm_bash,
      display_name: "Bash",
      max_level: 10,
      target_type: :target_enemy,
      range: 1,
      sp_cost: [8, 8, 8, 8, 8, 15, 15, 15, 15, 15]
    }

    @matching_row %{
      "MaxLevel" => 10,
      "Range" => -1,
      "HitCount" => 1,
      "Requires" => %{
        "SpCost" => [
          %{"Level" => 1, "Amount" => 8},
          %{"Level" => 2, "Amount" => 8},
          %{"Level" => 3, "Amount" => 8},
          %{"Level" => 4, "Amount" => 8},
          %{"Level" => 5, "Amount" => 8},
          %{"Level" => 6, "Amount" => 15},
          %{"Level" => 7, "Amount" => 15},
          %{"Level" => 8, "Amount" => 15},
          %{"Level" => 9, "Amount" => 15},
          %{"Level" => 10, "Amount" => 15}
        ]
      }
    }

    test "returns an empty list for a fixture row equal to the definition" do
      assert Audit.compare(@definition, @matching_row, :renewal) == []
    end

    test "returns one finding per differing field" do
      row = put_in(@matching_row["Range"], 9)

      assert [%{field: :range, aesir: 1, source: source}] =
               Audit.compare(@definition, row, :renewal)

      assert source == List.duplicate(9, 10)
    end

    test "skips fixed_cast_time when mode is pre_renewal" do
      definition = %{
        @definition
        | fixed_cast_time: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]
      }

      row = Map.put(@matching_row, "FixedCastTime", 300)

      refute Enum.any?(
               Audit.compare(definition, row, :pre_renewal),
               &(&1.field == :fixed_cast_time)
             )

      assert Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :fixed_cast_time))
    end

    test "a negative source Range compares by its magnitude" do
      definition = %{@definition | range: 9}
      row = put_in(@matching_row["Range"], -9)

      refute Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :range))
    end

    test "an Aesir weapon-range sentinel against a negative source Range is a finding" do
      definition = %{@definition | range: -1}
      row = put_in(@matching_row["Range"], -9)

      assert [%{field: :range, aesir: -1, source: source}] =
               Enum.filter(Audit.compare(definition, row, :renewal), &(&1.field == :range))

      assert source == List.duplicate(9, 10)
    end

    test "a self-cast skill's range is not compared against the source row" do
      definition = %{@definition | target_type: :self, range: 0}
      row = put_in(@matching_row["Range"], 9)

      refute Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :range))
    end

    test "a passive skill's range is not compared against the source row" do
      definition = %{@definition | target_type: :passive, range: 0}
      row = put_in(@matching_row["Range"], 9)

      refute Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :range))
    end

    test "a ground-targeted skill's range is still compared" do
      definition = %{@definition | target_type: :ground, range: 0}
      row = put_in(@matching_row["Range"], 9)

      assert Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :range))
    end

    test "a source Vulture range flag must be declared as vulture_range" do
      row = put_in(@matching_row["Flags"], %{"AlterRangeVulture" => true})

      assert [%{field: :vulture_range, aesir: false, source: true}] =
               Enum.filter(
                 Audit.compare(@definition, row, :renewal),
                 &(&1.field == :vulture_range)
               )
    end

    test "a declared vulture_range matching the source flag is not a finding" do
      definition = %{@definition | vulture_range: true}
      row = put_in(@matching_row["Flags"], %{"AlterRangeVulture" => true})

      assert Audit.compare(definition, row, :renewal) == []

      refute Enum.any?(
               Audit.compare(@definition, @matching_row, :renewal),
               &(&1.field == :vulture_range)
             )
    end

    test "a siege reduction flag that disagrees with the source row is a finding" do
      row = put_in(@matching_row["Flags"], %{"IgnoreGvgReduction" => true})

      assert [%{field: :ignore_gvg_reduction, aesir: false, source: true}] =
               Audit.compare(@definition, row, :pre_renewal)

      definition = %{@definition | ignore_gvg_reduction: true, ignore_bg_reduction: true}

      assert [%{field: :ignore_bg_reduction, aesir: true, source: false}] =
               Audit.compare(definition, row, :pre_renewal)
    end

    test "a source HitCount of 0 normalizes to 1 and matches Aesir's default hit_count" do
      row = Map.delete(@matching_row, "HitCount")

      refute Enum.any?(Audit.compare(@definition, row, :renewal), &(&1.field == :hit_count))
    end

    test "a negative source HitCount matches only an equally signed Aesir value" do
      row = Map.put(@matching_row, "HitCount", -3)

      refute Enum.any?(
               Audit.compare(%{@definition | hit_count: -3}, row, :renewal),
               &(&1.field == :hit_count)
             )

      assert [%{field: :hit_count, aesir: 3}] =
               Enum.filter(
                 Audit.compare(%{@definition | hit_count: 3}, row, :renewal),
                 &(&1.field == :hit_count)
               )
    end

    test "a source HitCount that differs in magnitude from Aesir is a finding" do
      row = Map.put(@matching_row, "HitCount", 2)

      assert [%{field: :hit_count, aesir: 1, source: source}] =
               Enum.filter(Audit.compare(@definition, row, :renewal), &(&1.field == :hit_count))

      assert source == List.duplicate(2, 10)
    end

    test "a weapon-kind skill's source Weapon element matches Aesir's neutral default" do
      definition = %{@definition | damage_kind: :weapon}
      row = Map.put(@matching_row, "Element", "Weapon")

      refute Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :element))
    end

    test "a magic-kind skill's source Weapon element still mismatches Aesir's neutral default" do
      definition = %{@definition | damage_kind: :magic}
      row = Map.put(@matching_row, "Element", "Weapon")

      assert Enum.any?(Audit.compare(definition, row, :renewal), &(&1.field == :element))
    end

    test "a matching ammunition type and per-level amount is not a finding" do
      definition = %{@definition | require_ammo: [:arrow], ammo_qty: List.duplicate(1, 10)}
      row = with_ammo(@matching_row, ["Arrow"], 1)

      assert Audit.compare(definition, row, :renewal) == []
    end

    test "a declared ammunition type the source does not name is a finding" do
      definition = %{@definition | require_ammo: [:dagger], ammo_qty: List.duplicate(1, 10)}
      row = with_ammo(@matching_row, ["Arrow"], 1)

      assert [%{field: :require_ammo, aesir: [:dagger], source: [:arrow]}] =
               Enum.filter(
                 Audit.compare(definition, row, :renewal),
                 &(&1.field == :require_ammo)
               )
    end

    test "a per-level ammunition amount must match the source row" do
      definition = %{@definition | require_ammo: [:arrow], ammo_qty: List.duplicate(2, 10)}
      row = with_ammo(@matching_row, ["Arrow"], 1)

      assert [%{field: :ammo_qty, source: source}] =
               Enum.filter(Audit.compare(definition, row, :renewal), &(&1.field == :ammo_qty))

      assert source == List.duplicate(1, 10)
    end

    test "an ammunition type declared without an amount requires nothing" do
      definition = %{@definition | require_ammo: [:arrow], ammo_qty: List.duplicate(1, 10)}
      row = with_ammo(@matching_row, ["Arrow"], nil)

      assert Audit.compare(@definition, row, :renewal) == []

      assert [%{field: :require_ammo, source: []}, %{field: :ammo_qty, source: amounts}] =
               Audit.compare(definition, row, :renewal)

      assert amounts == List.duplicate(0, 10)
    end
  end

  defp with_ammo(row, types, amount) do
    ammo = Map.new(types, &{&1, true})
    requires = row |> Map.fetch!("Requires") |> Map.put("Ammo", ammo)
    requires = if amount, do: Map.put(requires, "AmmoAmount", amount), else: requires
    Map.put(row, "Requires", requires)
  end

  describe "compare/3 boolean flags against the reference rows" do
    @flag_fields [:ignore_gvg_reduction, :ignore_bg_reduction, :target_emperium]

    @reference_flags [
      {PaPressure, :renewal, %{}},
      {PaPressure, :pre_renewal, %{"IgnoreBgReduction" => true, "IgnoreGvgReduction" => true}},
      {HwGravitation, :renewal, %{"TargetEmperium" => true}},
      {HwGravitation, :pre_renewal,
       %{
         "IgnoreBgReduction" => true,
         "IgnoreGvgReduction" => true,
         "TargetEmperium" => true
       }},
      {MoTripleattack, :renewal, %{"TargetTrap" => true}},
      {MoTripleattack, :pre_renewal, %{"TargetTrap" => true, "TargetEmperium" => true}}
    ]

    test "Pressure, Gravitation Field and Triple Attack match their siege flags in both modes" do
      for {module, mode, flags} <- @reference_flags do
        definition = module.definition(mode)
        row = %{"MaxLevel" => definition.max_level, "Flags" => flags}

        assert [] ==
                 definition
                 |> Audit.compare(row, mode)
                 |> Enum.filter(&(&1.field in @flag_fields)),
               "#{inspect(module)} #{mode}"
      end
    end

    test "a target_emperium flag that disagrees with the source row is a finding" do
      row = put_in(@matching_row["Flags"], %{"TargetEmperium" => true})

      assert [%{field: :target_emperium, aesir: false, source: true}] =
               Audit.compare(@definition, row, :renewal)
    end

    @target_trap_ids [7, 11, 17, 47, 58, 62, 81, 123, 124, 129, 137, 153, 173, 214] ++
                       [253, 263, 266, 267, 271, 273, 382, 397, 400, 406, 520, 653, 1006]

    test "every TargetTrap skill declares target_trap in both modes" do
      for id <- @target_trap_ids, mode <- [:renewal, :pre_renewal] do
        {:ok, %{name: name}} = Catalog.by_id(id)
        {:ok, module} = Catalog.module_for(name)
        definition = module.definition(mode)
        row = %{"MaxLevel" => definition.max_level, "Flags" => %{"TargetTrap" => true}}

        assert [] ==
                 definition
                 |> Audit.compare(row, mode)
                 |> Enum.filter(&(&1.field == :target_trap)),
               "#{id} #{mode}"
      end
    end

    test "a target_trap flag that disagrees with the source row is a finding" do
      row = put_in(@matching_row["Flags"], %{"TargetTrap" => true})

      assert [%{field: :target_trap, aesir: false, source: true}] =
               Audit.compare(@definition, row, :renewal)
    end
  end

  describe "negative_hit_count_levels/2" do
    test "returns the negative raw values, unnormalized" do
      row = %{"HitCount" => -3}

      assert Audit.negative_hit_count_levels(row, 5) == [-3, -3, -3, -3, -3]
    end

    test "returns an empty list when HitCount is absent or non-negative" do
      assert Audit.negative_hit_count_levels(%{}, 5) == []
      assert Audit.negative_hit_count_levels(%{"HitCount" => 2}, 5) == []
    end
  end

  describe "suggest/3" do
    test "renders a plain option when only the current mode differs" do
      definition = %Definition{
        id: 5,
        name: :sm_bash,
        display_name: "Bash",
        max_level: 10,
        range: -1
      }

      findings = [%{field: :range, aesir: -1, source: 9}]

      suggestion = Audit.suggest(definition, findings, :renewal)

      assert suggestion == "```elixir\nrange: 9\n```"
    end

    test "renders a per-level integer sequence as a list, never as a charlist" do
      definition = %Definition{
        id: 5,
        name: :sm_bash,
        display_name: "Bash",
        max_level: 10,
        after_cast_delay: []
      }

      findings = [%{field: :after_cast_delay, aesir: [], source: List.duplicate(100, 10)}]

      suggestion = Audit.suggest(definition, findings, :renewal)

      assert suggestion =~ "after_cast_delay: [100, 100, 100, 100, 100, 100, 100, 100, 100, 100]"
    end

    test "renders a mode-keyed option's other-mode value as a list too" do
      definition = %Definition{
        id: 5,
        name: :sm_bash,
        display_name: "Bash",
        max_level: 10,
        after_cast_delay: [renewal: [], pre_renewal: List.duplicate(100, 3)]
      }

      findings = [%{field: :after_cast_delay, aesir: [], source: List.duplicate(50, 3)}]

      suggestion = Audit.suggest(definition, findings, :renewal)

      assert suggestion =~
               "after_cast_delay: [renewal: [50, 50, 50], pre_renewal: [100, 100, 100]]"
    end

    test "renders a mode-keyed option when the other mode's value differs from the source" do
      definition = %Definition{
        id: 5,
        name: :sm_bash,
        display_name: "Bash",
        max_level: 10,
        range: [renewal: -1, pre_renewal: 5]
      }

      findings = [%{field: :range, aesir: -1, source: 9}]

      suggestion = Audit.suggest(definition, findings, :renewal)

      assert suggestion == "```elixir\nrange: [renewal: 9, pre_renewal: 5]\n```"
    end
  end

  test "expand_levels/3 keeps a sparse-start row at its declared levels" do
    entries = [%{"Level" => 2, "Time" => 1_000}, %{"Level" => 4, "Time" => 3_000}]
    assert Audit.expand_levels(entries, "Time", 4) == [0, 1_000, 0, 3_000]
  end

  test "Duration2 compares through level 13, past MaxLevel, as the runtime reads it" do
    listed = for level <- 1..10, do: %{"Level" => level, "Time" => 3_000 * level}
    row = %{"MaxLevel" => 10, "Duration2" => listed ++ [%{"Level" => 11, "Time" => 30_000}]}
    declared = Enum.map(1..10, &(3_000 * &1))

    assert [%{field: :duration2}] =
             Enum.filter(
               Audit.compare(%Definition{@definition | duration2: declared}, row, :renewal),
               &(&1.field == :duration2)
             )

    assert [] =
             Enum.filter(
               Audit.compare(
                 %Definition{@definition | duration2: declared ++ [30_000]},
                 row,
                 :renewal
               ),
               &(&1.field == :duration2)
             )
  end
end
