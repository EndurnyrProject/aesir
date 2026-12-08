defmodule Aesir.ZoneServer.ConventionScan do
  @moduledoc """
  Source reading for the convention tests in `test/aesir/conventions/`.

  Files are named by their path relative to the umbrella root, the form the tests'
  allowlists use. An allowlist names the legacy violators of a rule at the time it
  became a check, and it only shrinks: `assert_allowlisted/3` fails on a new violator
  and on a listed entry that no longer violates.
  """

  import ExUnit.Assertions

  @root Path.expand("../../../..", __DIR__)
  @own_dir "apps/zone_server/test/aesir/conventions/"

  @typedoc "A file path relative to the umbrella root and its source."
  @type source :: {path :: String.t(), code :: String.t()}

  @doc """
  Every app's test sources (`.ex` and `.exs` under `apps/*/test`), with whole-line
  comments removed so a pattern only matches code. The convention tests are left out
  because they quote the patterns they ban.
  """
  @spec test_sources() :: [source()]
  def test_sources do
    "apps/*/test/**/*.{ex,exs}"
    |> read()
    |> Enum.reject(fn {path, _code} -> String.starts_with?(path, @own_dir) end)
  end

  @doc "Reads the files matching `glob` (relative to the umbrella root), sorted by path, without whole-line comments."
  @spec read(String.t()) :: [source()]
  def read(glob) do
    @root
    |> Path.join(glob)
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.map(&{Path.relative_to(&1, @root), strip_comments(File.read!(&1))})
  end

  @doc "Whether the file declares its case `async: true`."
  @spec async?(String.t()) :: boolean()
  def async?(code), do: code =~ ~r/^\s*use\s+[\w.]+,\s*async:\s*true\b/m

  @doc """
  Asserts that `violators` are exactly the `allowlist`. A new violator breaks `rule`;
  a listed entry that no longer violates must be removed from the allowlist.
  """
  @spec assert_allowlisted([String.t()], [String.t()], String.t()) :: true
  def assert_allowlisted(violators, allowlist, rule) do
    new = violators -- allowlist
    fixed = allowlist -- violators

    assert new == [], "#{rule}. Violations:\n  " <> Enum.join(new, "\n  ")

    assert fixed == [],
           "No longer violating (#{rule}); remove from the allowlist:\n  " <>
             Enum.join(fixed, "\n  ")
  end

  defp strip_comments(code), do: String.replace(code, ~r/^\s*#.*$/m, "")
end
