defmodule Aesir.Credo.Check.NoGameModeInOrchestration do
  @moduledoc """
  Flags `GameMode.mode()` in the combat and stat orchestration modules: the damage
  calculators, the skill and status interpreters, and the unit stat modules. Mode
  differences live behind the `Mechanics` family seam, not in inline mode branches.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{
        included: [
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/damage_calculator.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/magic_damage_calculator.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/misc_damage_calculator.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/interpreter.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/interpreter.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/mob/stats.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/stats.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/stats.ex"
        ],
        # Existing violators. This list only shrinks.
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/damage_calculator.ex"
        ]
      }
    ],
    explanations: [
      check: "Put mode-specific formulas behind a Mechanics family, not GameMode.mode() branches."
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({{:., _, [{:__aliases__, _, parts}, :mode]}, meta, []} = ast, issues, im)
       when is_list(parts) do
    if List.last(parts) == :GameMode do
      issue =
        format_issue(im,
          message:
            "Route mode-specific formulas through a Mechanics family, not GameMode.mode().",
          trigger: "GameMode.mode",
          line_no: meta[:line]
        )

      {ast, [issue | issues]}
    else
      {ast, issues}
    end
  end

  defp walk(ast, issues, _im), do: {ast, issues}
end
