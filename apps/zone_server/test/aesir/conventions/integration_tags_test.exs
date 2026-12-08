defmodule Aesir.ZoneServer.Conventions.IntegrationTagsTest do
  @moduledoc """
  An integration test pinned to one game mode must turn off the other mode's
  integration tag. `IntegrationCase` tags every test with both `integration_re: true`
  and `integration_pre_re: true`, and an include filter on either one selects the test
  whatever its `game_mode` tag says.

  The check reads each test's effective tags (module, describe, then test level), so
  the flags may sit on separate attribute lines or at an outer level. Only literal
  `game_mode` values are checked.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  @inherited %{integration_re: true, integration_pre_re: true}

  test "a mode-specific integration turns off the opposite integration tag" do
    violators =
      for {path, code} <- ConventionScan.test_sources(),
          String.ends_with?(path, ".exs"),
          code =~ ~r/^\s*use\s+Aesir\.ZoneServer\.IntegrationCase\b/m,
          tags <- test_tags(code),
          not mode_flags_consistent?(tags),
          uniq: true,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "game_mode: :renewal needs integration_pre_re: false (and :pre_renewal needs integration_re: false)"
    )
  end

  defp mode_flags_consistent?(%{game_mode: :renewal} = tags),
    do: tags.integration_pre_re == false

  defp mode_flags_consistent?(%{game_mode: :pre_renewal} = tags),
    do: tags.integration_re == false

  defp mode_flags_consistent?(_tags), do: true

  defp test_tags(code) do
    {_ast, bodies} =
      code
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {:defmodule, _meta, [_name, [do: body]]} = node, bodies -> {node, [body | bodies]}
        node, bodies -> {node, bodies}
      end)

    Enum.flat_map(bodies, fn body ->
      statements = statements(body)
      scope_tags(statements, merge_attribute(statements, :moduletag, @inherited))
    end)
  end

  defp scope_tags(statements, inherited) do
    scope = merge_attribute(statements, :describetag, inherited)

    {tests, _pending} =
      Enum.reduce(statements, {[], %{}}, fn
        {:@, _, [{:tag, _, [value]}]}, {tests, pending} ->
          {tests, Map.merge(pending, tag_map(value))}

        {:test, _, [_name | _]}, {tests, pending} ->
          {[Map.merge(scope, pending) | tests], %{}}

        {nesting, _, [_ | _] = args}, {tests, pending} when nesting in [:describe, :for] ->
          nested = args |> List.last() |> Keyword.get(:do) |> statements()
          {scope_tags(nested, scope) ++ tests, pending}

        _statement, acc ->
          acc
      end)

    tests
  end

  defp merge_attribute(statements, attribute, tags) do
    for {:@, _, [{^attribute, _, [value]}]} <- statements, reduce: tags do
      acc -> Map.merge(acc, tag_map(value))
    end
  end

  defp tag_map(value) when is_atom(value), do: %{value => true}
  defp tag_map(value) when is_list(value), do: Map.new(value)

  defp statements({:__block__, _, statements}), do: statements
  defp statements(nil), do: []
  defp statements(statement), do: [statement]
end
