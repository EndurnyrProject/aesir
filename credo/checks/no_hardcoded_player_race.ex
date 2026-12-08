defmodule Aesir.Credo.Check.NoHardcodedPlayerRace do
  @moduledoc """
  Flags the `:player_human` atom outside `Race`. The player's race differs by game
  mode, so race-modifier code asks `Race.player_race/0` instead of hardcoding it.
  Typespecs are ignored.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    param_defaults: [
      files: %{
        # The owner, then existing violators. The violators only shrink.
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/mmo/race.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/item_management/rathena_script/bonus_keys.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/item_management/rathena_script/resolver.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/mob_management/importer.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skills/dancer/dc_winkcharm.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skills/gunslinger/gs_bullseye.ex"
        ]
      }
    ],
    explanations: [check: "Use Race.player_race/0 instead of the :player_human literal."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @type_attributes [:spec, :type, :typep, :opaque, :callback, :macrocallback]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    ast = SourceFile.ast(source_file)
    {_ast, {_line, issues}} = Macro.prewalk(ast, {1, []}, &walk(&1, &2, issue_meta))
    issues
  end

  defp walk({:@, _, [{name, _, _}]}, acc, _im) when name in @type_attributes, do: {nil, acc}

  defp walk(:player_human, {line, issues}, im),
    do: {:player_human, {line, [issue(im, line) | issues]}}

  defp walk({_, meta, _} = ast, {line, issues}, _im) when is_list(meta),
    do: {ast, {Keyword.get(meta, :line, line), issues}}

  defp walk(ast, acc, _im), do: {ast, acc}

  defp issue(issue_meta, line) do
    format_issue(issue_meta,
      message: "Use Race.player_race/0 instead of hardcoding :player_human.",
      trigger: ":player_human",
      line_no: line
    )
  end
end
