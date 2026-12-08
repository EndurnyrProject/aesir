defmodule Aesir.Credo.Check.ImportTaskRequiresCompile do
  @moduledoc """
  Flags an `aesir.import.*` Mix task that does not declare `@requirements ["compile"]`.
  Without it the task runs whatever beams are compiled, so stale code regenerates data.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: ~s(Every Mix.Tasks.Aesir.Import.* task declares @requirements ["compile"].)
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    {_ast, found} = Macro.prewalk(SourceFile.ast(source_file), MapSet.new(), &collect/2)

    if MapSet.subset?(MapSet.new([:import_task, :mix_task]), found) and :compile not in found do
      [
        format_issue(IssueMeta.for(source_file, params),
          message: ~s(Import tasks must declare @requirements ["compile"].),
          trigger: "use Mix.Task",
          line_no: 1
        )
      ]
    else
      []
    end
  end

  defp collect(
         {:defmodule, _, [{:__aliases__, _, [:Mix, :Tasks, :Aesir, :Import, _ | _]} | _]} = ast,
         acc
       ),
       do: {ast, MapSet.put(acc, :import_task)}

  defp collect({:use, _, [{:__aliases__, _, [:Mix, :Task]} | _]} = ast, acc),
    do: {ast, MapSet.put(acc, :mix_task)}

  defp collect({:@, _, [{:requirements, _, [requirements]}]} = ast, acc)
       when is_list(requirements),
       do: {ast, if("compile" in requirements, do: MapSet.put(acc, :compile), else: acc)}

  defp collect(ast, acc), do: {ast, acc}
end
