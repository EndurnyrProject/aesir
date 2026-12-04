defmodule Aesir.ZoneServer.Mmo.StatusEffect.FailListCatalogTest do
  @moduledoc """
  Pins every implemented status' Fail list (`prevented_by` plus `conflicts_with`),
  in the active mode, to the reference status database, from the checked-in
  extract `test/support/fixtures/status_fail_lists.tsv`.

  Engine-only statuses and the variants of a split reference status have no
  Fail list of their own in the reference and are skipped.
  """
  use ExUnit.Case, async: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects

  @extract Path.expand("../../../../support/fixtures/status_fail_lists.tsv", __DIR__)
  @external_resource @extract

  test "every implemented status fails to start on exactly the reference's Fail list" do
    rules = rules()

    mismatches =
      for module <- Effects.all(),
          metadata = module.metadata(),
          not metadata.engine_only,
          is_nil(metadata.reference_status),
          expected = Map.get(rules, module.id(), :missing),
          expected != :absent,
          actual = MapSet.new(metadata.prevented_by ++ metadata.conflicts_with),
          expected != actual,
          do: {module.id(), expected, actual}

    assert mismatches == []
  end

  defp rules do
    column = if GameMode.mode() == :renewal, do: 1, else: 2

    @extract
    |> File.read!()
    |> String.split("\n", trim: true)
    |> Enum.reject(&String.starts_with?(&1, "#"))
    |> Map.new(fn line ->
      fields = String.split(line, "\t")
      {String.to_atom(hd(fields)), parse(Enum.at(fields, column))}
    end)
  end

  defp parse("absent"), do: :absent
  defp parse("-"), do: MapSet.new()
  defp parse(ids), do: ids |> String.split(",") |> MapSet.new(&String.to_atom/1)
end
