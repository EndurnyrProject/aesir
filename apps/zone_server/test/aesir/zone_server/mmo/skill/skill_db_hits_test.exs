defmodule Aesir.ZoneServer.Mmo.Skill.SkillDbHitsTest do
  @moduledoc """
  Pins every catalog skill's `hit` to the skill DB's `Hit` in both modes, from
  the checked-in extract `test/support/fixtures/skill_db_hits.tsv`. A mode
  without a row for the skill reads the other mode's row.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.TestSupport.EnsembleSkill

  @extract Path.expand("../../../../support/fixtures/skill_db_hits.tsv", __DIR__)
  @external_resource @extract

  @hits %{"Normal" => :normal, "Single" => :single, "Multi_Hit" => :multi_hit, "-" => nil}

  defp extract do
    @extract
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Map.new(fn line ->
      [id, _name, re, pre] = String.split(line, "\t")
      re = Map.fetch!(@hits, re)
      pre = Map.fetch!(@hits, pre)
      {String.to_integer(id), %{renewal: re || pre, pre_renewal: pre || re}}
    end)
  end

  test "every catalog skill declares the skill DB hit in both modes" do
    rows = extract()

    mismatches =
      for %{name: name} <- Catalog.all(),
          {:ok, module} = Catalog.module_for(name),
          module != EnsembleSkill,
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          expected = rows |> Map.get(definition.id, %{}) |> Map.get(mode, :missing),
          expected != definition.hit do
        {mode, definition.name, expected, definition.hit}
      end

    assert mismatches == []
  end
end
