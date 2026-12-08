defmodule Aesir.Credo.Check.NoDefstruct do
  @moduledoc """
  Flags `defstruct`. Structs are declared with `TypedStruct`, so the struct, its
  enforced keys and its `t()` type come from one declaration. `defexception` is fine.
  """

  use Credo.Check,
    base_priority: :high,
    category: :readability,
    param_defaults: [
      # Existing violators. This list only shrinks.
      files: %{
        excluded: [
          "apps/commons/lib/aesir/commons/cluster/entry.ex",
          "apps/commons/lib/aesir/commons/inter_server/schemas/online_user.ex",
          "apps/commons/lib/aesir/commons/inter_server/schemas/server_status.ex",
          "apps/commons/lib/aesir/commons/inter_server/schemas/session.ex",
          "apps/commons/lib/aesir/commons/network/quic_connection.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill_tree/entry.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skills/monk/combo.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/waiting_room.ex"
        ]
      }
    ],
    explanations: [check: "Declare structs with `use TypedStruct` + `typedstruct do ... end`."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({:defstruct, meta, _args} = ast, issues, issue_meta) do
    issue =
      format_issue(issue_meta,
        message: "Use TypedStruct instead of defstruct.",
        trigger: "defstruct",
        line_no: meta[:line]
      )

    {ast, [issue | issues]}
  end

  defp walk(ast, issues, _issue_meta), do: {ast, issues}
end
