defmodule Aesir.Credo.Check.NoDefstruct do
  @moduledoc """
  Flags `defstruct`. Structs are declared with `TypedStruct`, so the struct, its
  enforced keys and its `t()` type come from one declaration. `defexception` is fine.
  """

  use Credo.Check,
    base_priority: :high,
    category: :readability,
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
