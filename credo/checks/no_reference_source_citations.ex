defmodule Aesir.Credo.Check.NoReferenceSourceCitations do
  @moduledoc """
  Flags C++ source file citations (`quest.cpp`, `quest.cpp:908`) in comments and in
  `@moduledoc`, `@doc`, `@typedoc` and `@shortdoc`. Code docs describe the mechanic
  in its own terms; reference citations belong in design docs.
  """

  use Credo.Check,
    base_priority: :high,
    category: :readability,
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
