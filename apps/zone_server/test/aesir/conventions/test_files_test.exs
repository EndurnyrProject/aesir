defmodule Aesir.ZoneServer.Conventions.TestFilesTest do
  @moduledoc """
  Conventions for test files: factories instead of builders, what an async file may
  not touch, the boot-global map coordinator, sleeping, and deadline assertions.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  @global_write ~r/\bApplication\.put_env\b|\bSystem\.put_env\b|:persistent_term\.put\b|\.reload(\(\s*\)|\/0)/

  setup_all do
    %{sources: ConventionScan.test_sources()}
  end

  test "test files build fixtures with factories, not *_fixture functions", %{sources: sources} do
    sources
    |> with_suffix("_test.exs")
    |> paths_matching(~r/^\s*defp?\s+\w+_fixture\b/m)
    |> ConventionScan.assert_allowlisted(
      [],
      "Build rows with Aesir.Factory and structs with Aesir.ZoneServer.Factory"
    )
  end

  test "async files do not write global state", %{sources: sources} do
    violators =
      for {path, code} <- with_suffix(sources, ".exs"),
          ConventionScan.async?(code),
          code =~ @global_write,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "Env, :persistent_term and catalog reload writes need an async: false file"
    )
  end

  test "schema changes run only in sync files", %{sources: sources} do
    violators =
      for {path, code} <- with_suffix(sources, ".exs"),
          ConventionScan.async?(code),
          code =~ ~r/\bALTER\s+(TABLE|SEQUENCE)\b/i,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "ALTER TABLE/SEQUENCE locks the table for every concurrent sandbox; use async: false"
    )
  end

  test "tests do not reach the boot-global map coordinator", %{sources: sources} do
    sources
    |> paths_matching(~r/\bMapManager\.get_coordinator\b|\bensure_coordinator\b/)
    |> ConventionScan.assert_allowlisted(
      [],
      "Start a per-test map with start_per_test_map/1 instead"
    )
  end

  test "tests wait with assert_eventually or eventually, not by sleeping", %{sources: sources} do
    sources
    |> with_suffix(".exs")
    |> paths_matching(~r/\bProcess\.sleep\b/)
    |> ConventionScan.assert_allowlisted(
      [],
      "Use assert_eventually/eventually or a message instead of sleeping"
    )
  end

  test "deadline assertions bracket the call instead of subtracting the current time",
       %{sources: sources} do
    sources
    |> with_suffix(".exs")
    |> paths_matching(
      ~r/\bassert_in_delta\(?\s*[\w.]*expires_at\s*-\s*(System\.monotonic_time\b|now\b)/
    )
    |> ConventionScan.assert_allowlisted(
      [],
      "Assert expires_at between before + d and after + d around the call"
    )
  end

  defp with_suffix(sources, suffix) do
    Enum.filter(sources, fn {path, _code} -> String.ends_with?(path, suffix) end)
  end

  defp paths_matching(sources, pattern) do
    for {path, code} <- sources, code =~ pattern, do: path
  end
end
