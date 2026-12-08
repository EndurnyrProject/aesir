defmodule Aesir.Credo.Check.NoStatusCaseTables do
  @moduledoc """
  Flags a `case` with three or more clauses matching `:sc_*` atoms outside the
  status effect tree. Per-status knowledge lives with the status, behind a
  callback on its module, not in a table in the consumer.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/mmo/status_effect/"
          # Existing violators. This list only shrinks.
        ]
      }
    ],
    explanations: [check: "Move per-status values into a callback on the status module."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({:case, meta, [_subject, [do: clauses]]} = ast, issues, im) when is_list(clauses) do
    if Enum.count(clauses, &status_clause?/1) >= 3 do
      issue =
        format_issue(im,
          message: "A case over status ids belongs on the status modules as a callback.",
          trigger: "case",
          line_no: meta[:line]
        )

      {ast, [issue | issues]}
    else
      {ast, issues}
    end
  end

  defp walk(ast, issues, _im), do: {ast, issues}

  defp status_clause?({:->, _, [[{:when, _, [pattern | _guards]}], _body]}),
    do: status_atom?(pattern)

  defp status_clause?({:->, _, [patterns, _body]}), do: status_atom?(patterns)
  defp status_clause?(_clause), do: false

  defp status_atom?(pattern) do
    {_ast, found?} =
      Macro.prewalk(pattern, false, fn
        atom, acc when is_atom(atom) ->
          {atom, acc or String.starts_with?(Atom.to_string(atom), "sc_")}

        node, acc ->
          {node, acc}
      end)

    found?
  end
end
