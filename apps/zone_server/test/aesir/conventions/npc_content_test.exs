defmodule Aesir.ZoneServer.Conventions.NpcContentTest do
  @moduledoc """
  Conventions for NPC content modules (`content/npc/`), which Credo does not scan: no
  tests for them, a module doc on each, and callback specs only where they narrow
  the `Npc` behaviour.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  # Legacy violators when the check landed; this list only shrinks.
  @npc_test_allowlist [
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/controller_test.exs",
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/dungeon_lever_test.exs",
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/flag_owner_test.exs",
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/inside_flag_test.exs",
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/outside_flag_test.exs",
    "apps/zone_server/test/aesir/zone_server/content/npc/woe/treasure_lever_test.exs"
  ]

  # Legacy violators when the check landed; this list only shrinks.
  @widening_spec_allowlist [
    "apps/zone_server/lib/aesir/zone_server/content/npc/quests/quests_13_1/allied_manager.ex"
  ]

  setup_all do
    %{npcs: ConventionScan.read("apps/*/lib/**/content/npc/**/*.ex")}
  end

  test "NPC content has no tests" do
    violators =
      for {path, _code} <- ConventionScan.test_sources(),
          path =~ ~r{/test/.*/content/npc/},
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      @npc_test_allowlist,
      "Do not write tests for NPC modules, warps or ported scripts"
    )
  end

  test "every NPC module has a module doc", %{npcs: npcs} do
    violators =
      for {path, code} <- npcs,
          count(code, ~r/^\s*defmodule\s/m) != count(code, ~r/^\s*@moduledoc\s+(?!false\b)/m),
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      [],
      "Every NPC module starts with a @moduledoc describing its purpose"
    )
  end

  test "NPC callback specs only narrow the return to no_return()", %{npcs: npcs} do
    violators =
      for {path, code} <- npcs,
          [_spec, return] <- Regex.scan(~r/@spec\s+on_(?:talk|event)\(.*?::\s*(\S+)/s, code),
          return != "no_return()",
          uniq: true,
          do: path

    ConventionScan.assert_allowlisted(
      violators,
      @widening_spec_allowlist,
      "on_talk/on_event are typed by the Npc behaviour; keep a @spec only for :: no_return()"
    )
  end

  defp count(code, pattern), do: pattern |> Regex.scan(code) |> length()
end
