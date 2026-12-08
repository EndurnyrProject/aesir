defmodule Aesir.Credo.Check.NoStatusKnowledgeInCasters do
  @moduledoc """
  Flags status knowledge in the casters and the cast time and delay formulas: any
  `StatusEffect.Effects.*` module or `:sc_*` atom. What a status does to casting
  comes from a callback on the status module, never from a case in the caster.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{
        included: [
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/after_cast_delay.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/cast_time.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/caster.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/caster/"
        ],
        # Existing violators. This list only shrinks.
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/caster.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/caster/player.ex"
        ]
      }
    ],
    explanations: [
      check: "Casters and cast formulas ask status callbacks; they never name a status."
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    ast = SourceFile.ast(source_file)
    {_ast, {_line, issues}} = Macro.prewalk(ast, {1, []}, &walk(&1, &2, issue_meta))
    issues
  end

  defp walk({:__aliases__, meta, parts} = ast, {_line, issues}, im) when is_list(parts) do
    line = meta[:line]

    if status_effects_alias?(parts),
      do: {ast, {line, [issue(im, line, "StatusEffect.Effects") | issues]}},
      else: {ast, {line, issues}}
  end

  defp walk({_, meta, _} = ast, {line, issues}, _im) when is_list(meta),
    do: {ast, {Keyword.get(meta, :line, line), issues}}

  defp walk(atom, {line, issues}, im) when is_atom(atom) do
    if String.starts_with?(Atom.to_string(atom), "sc_"),
      do: {atom, {line, [issue(im, line, inspect(atom)) | issues]}},
      else: {atom, {line, issues}}
  end

  defp walk(ast, acc, _im), do: {ast, acc}

  defp status_effects_alias?([:StatusEffect, :Effects | _]), do: true
  defp status_effects_alias?([_ | rest]), do: status_effects_alias?(rest)
  defp status_effects_alias?([]), do: false

  defp issue(issue_meta, line, trigger) do
    format_issue(issue_meta,
      message: "Casters must not name a status (#{trigger}); add a status callback instead.",
      trigger: trigger,
      line_no: line
    )
  end
end
