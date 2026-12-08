defmodule Aesir.Credo.Check.NoReferenceSourceCitations do
  @moduledoc """
  Flags C++ source file citations (`quest.cpp`, `quest.cpp:908`) in comments and in
  `@moduledoc`, `@doc`, `@typedoc` and `@shortdoc`. Code docs describe the mechanic
  in its own terms; reference citations belong in design docs.
  """

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    param_defaults: [
      files: %{
        # Existing violators. This list only shrinks.
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/guild/position.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/damage_calculator.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/damage_inputs.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/damage_shared.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/target_resolver.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/item_drop/drop_calculator.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/job_management/importer.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/mob_management/importer.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/quest_management/time_limit.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/refine/refine.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/cast_conditions.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skills/gunslinger/gs_magicalbullet.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/aspd_potion0.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/aspd_potion1.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/aspd_potion2.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/aspd_potion3.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/exp_boost.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/inc_all_status.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/inc_cri.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/inc_flee2.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/jexp_boost.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/ruwach.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/effects/spcost_rate.ex",
          "apps/zone_server/lib/aesir/zone_server/npc/placement.ex",
          "apps/zone_server/lib/aesir/zone_server/npc/session.ex",
          "apps/zone_server/lib/aesir/zone_server/npc/transpiler/codegen.ex",
          "apps/zone_server/lib/aesir/zone_server/npc/transpiler/parser.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/mob/mob_session.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/mob/quest_hunt_credit.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/inventory_manager.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/item_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/loot_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/movement_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/npc_shop_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/packet_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/script_effect_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/quest_log.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/shop.ex",
          "apps/zone_server/lib/mix/tasks/aesir.import.pets.ex"
        ]
      }
    ],
    explanations: [
      check: "Describe mechanics in plain words; do not cite reference source files."
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @citation ~r/\w\.cpp\b/
  @doc_attributes [:moduledoc, :doc, :typedoc, :shortdoc]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta)) ++
      comment_issues(source_file, issue_meta)
  end

  defp walk({:@, meta, [{name, _, [doc]}]} = ast, issues, im) when name in @doc_attributes do
    {_doc, cited?} =
      Macro.prewalk(doc, false, fn node, acc ->
        {node, acc or (is_binary(node) and node =~ @citation)}
      end)

    if cited?, do: {ast, [issue(im, meta[:line]) | issues]}, else: {ast, issues}
  end

  defp walk(ast, issues, _im), do: {ast, issues}

  defp comment_issues(source_file, issue_meta) do
    source_file
    |> SourceFile.source()
    |> Credo.Code.clean_charlists_strings_and_sigils()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.filter(fn {line, _no} -> line =~ ~r/#.*\w\.cpp\b/ end)
    |> Enum.map(fn {_line, no} -> issue(issue_meta, no) end)
  end

  defp issue(issue_meta, line_no) do
    format_issue(issue_meta,
      message: "Do not cite reference source files (.cpp) in docs or comments.",
      trigger: ".cpp",
      line_no: line_no
    )
  end
end
