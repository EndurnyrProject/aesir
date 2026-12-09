defmodule Aesir.ZoneServer.Conventions.MimicTest do
  @moduledoc """
  Mimic conventions for test files: where modules are copied, how a file claims its
  Mimic mode, and that expectations are verified.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  @claims_mode ~r/^\s*setup\b.*:set_mimic_from_context\b|\bset_mimic_from_context\(|^\s*use\s+Aesir\.ZoneServer\.IntegrationCase\b/m
  @verifies ~r/^\s*setup\b.*:verify_on_exit!|\bverify_on_exit!\(|^\s*use\s+Mimic\b|^\s*use\s+Aesir\.ZoneServer\.IntegrationCase\b/m

  setup_all do
    %{sources: ConventionScan.test_sources()}
  end

  test "modules are copied for Mimic only in test_helper.exs", %{sources: sources} do
    sources
    |> Enum.reject(fn {path, _code} -> Path.basename(path) == "test_helper.exs" end)
    |> paths_matching(~r/\bMimic\.copy\b/)
    |> ConventionScan.assert_allowlisted(
      [],
      "Copy modules once in the app's test/test_helper.exs, never at runtime in a test"
    )
  end

  test "a test file that stubs claims its Mimic mode", %{sources: sources} do
    violators =
      for {path, code} <- sources,
          String.ends_with?(path, "_test.exs"),
          code =~ ~r/\b(stub|expect)\(/,
          not (code =~ @claims_mode),
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "A file calling stub/expect needs `setup :set_mimic_from_context` (or IntegrationCase)"
    )
  end

  test "a test file with expectations verifies them on exit", %{sources: sources} do
    violators =
      for {path, code} <- sources,
          String.ends_with?(path, "_test.exs"),
          code =~ ~r/\bexpect\(/,
          not (code =~ @verifies),
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "A file calling expect needs `setup :verify_on_exit!` (or `use Mimic`)"
    )
  end

  defp paths_matching(sources, pattern) do
    for {path, code} <- sources, code =~ pattern, do: path
  end
end
