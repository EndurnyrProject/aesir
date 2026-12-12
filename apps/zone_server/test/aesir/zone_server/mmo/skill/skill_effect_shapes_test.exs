defmodule Aesir.ZoneServer.Mmo.Skill.SkillEffectShapesTest do
  @moduledoc """
  Pins each skill's declared no-damage effect shape to the checked-in rows
  under `test/support/fixtures/skill_effect_shapes/`, one file per skill batch.
  A row is `id, name, renewal source, renewal level, pre-renewal source,
  pre-renewal level`, written from the skill's reference: the source is
  `caster`, `target` or `none`, the level `level`, `unleveled` or `-`, which
  matches any declared level (a skill showing no effect of its own). Every
  active skill has a row.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.TestSupport.EnsembleSkill

  @fixtures Path.expand("../../../../support/fixtures/skill_effect_shapes", __DIR__)

  @sources %{"caster" => :caster, "target" => :target, "none" => :none}
  @levels %{"level" => :level, "unleveled" => :unleveled, "-" => :any}

  defp rows do
    for file <- Path.wildcard(Path.join(@fixtures, "*.tsv")),
        line <- file |> File.read!() |> String.split("\n", trim: true),
        not String.starts_with?(line, "#") do
      [id, name, re_source, re_level, pre_source, pre_level] = String.split(line, "\t")

      %{
        file: Path.basename(file),
        id: String.to_integer(id),
        name: name,
        renewal: {Map.fetch!(@sources, re_source), Map.fetch!(@levels, re_level)},
        pre_renewal: {Map.fetch!(@sources, pre_source), Map.fetch!(@levels, pre_level)}
      }
    end
  end

  defp active_module(id) do
    with {:ok, %{name: name}} <- Catalog.by_id(id), do: Catalog.active_module_for(name)
  end

  test "every row names an active catalog skill, and no skill has two rows" do
    rows = rows()

    unknown = for row <- rows, active_module(row.id) == :error, do: {row.file, row.id, row.name}

    repeated =
      rows
      |> Enum.group_by(& &1.id, &{&1.file, &1.name})
      |> Enum.filter(fn {_id, entries} -> length(entries) > 1 end)

    assert unknown == []
    assert repeated == []
  end

  test "every row matches the skill's declared effect shape in both modes" do
    mismatches =
      for row <- rows(),
          {:ok, module} <- [active_module(row.id)],
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          declared = {Definition.effect_source(definition), definition.effect_level},
          not shape_matches?(declared, Map.fetch!(row, mode)) do
        {row.file, row.name, mode, expected: Map.fetch!(row, mode), declared: declared}
      end

    assert mismatches == []
  end

  test "every active catalog skill has a row" do
    ids = MapSet.new(rows(), & &1.id)

    missing =
      for definition <- Catalog.all(),
          {:ok, module} <- [Catalog.active_module_for(definition.name)],
          module != EnsembleSkill,
          not MapSet.member?(ids, definition.id),
          do: {definition.id, definition.name}

    assert missing == []
  end

  defp shape_matches?({source, _declared_level}, {source, :any}), do: true
  defp shape_matches?(declared, expected), do: declared == expected
end
