defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NinjaCatalogTest do
  @moduledoc """
  Every Ninja skill in the catalog (ids 522 to 544) builds in both modes and
  matches its skill DB row in each mode, numeric fields, element, ammunition,
  weapons, item cost and boolean flags alike, against the checked-in extract
  `test/support/fixtures/ninja_skill_db/<mode>.yml` (the source rows at the
  pinned reference commit, projected to the fields the audit compares).
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.Audit
  alias Aesir.ZoneServer.Mmo.Skill.Catalog

  @fixtures Path.expand("../../../../../support/fixtures/ninja_skill_db", __DIR__)
  @external_resource Path.join(@fixtures, "re.yml")
  @external_resource Path.join(@fixtures, "pre-re.yml")

  test "every Ninja skill audits clean against its skill DB row in both modes" do
    rows = %{renewal: rows("re.yml"), pre_renewal: rows("pre-re.yml")}

    audited =
      for %{name: name} <- Catalog.all(),
          {:ok, module} = Catalog.module_for(name),
          mode <- [:renewal, :pre_renewal],
          definition = module.definition(mode),
          definition.id in 522..544 do
        {mode, definition.id,
         Audit.compare(definition, Map.fetch!(rows[mode], definition.id), mode)}
      end

    assert Enum.reject(audited, fn {_mode, _id, findings} -> findings == [] end) == []
    assert MapSet.subset?(MapSet.new([522, 523, 524, 533]), MapSet.new(audited, &elem(&1, 1)))
  end

  defp rows(file) do
    @fixtures
    |> Path.join(file)
    |> YamlElixir.read_from_file!()
    |> Map.fetch!("Body")
    |> Map.new(&{Map.fetch!(&1, "Id"), &1})
  end
end
