defmodule Aesir.Credo.Check.NoSnapshotBuilderInSessions do
  @moduledoc """
  Flags any `SnapshotBuilder` reference under the player and mob unit trees. A
  session mutating its own state never pushes world snapshots itself.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{
        included: [
          "apps/zone_server/lib/aesir/zone_server/unit/mob/",
          "apps/zone_server/lib/aesir/zone_server/unit/player/"
        ]
      }
    ],
    explanations: [check: "Player and mob sessions must not reference SnapshotBuilder."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({:__aliases__, meta, parts} = ast, issues, issue_meta) when is_list(parts) do
    if :SnapshotBuilder in parts do
      issue =
        format_issue(issue_meta,
          message: "Sessions must not push world snapshots (SnapshotBuilder).",
          trigger: "SnapshotBuilder",
          line_no: meta[:line]
        )

      {ast, [issue | issues]}
    else
      {ast, issues}
    end
  end

  defp walk(ast, issues, _issue_meta), do: {ast, issues}
end
