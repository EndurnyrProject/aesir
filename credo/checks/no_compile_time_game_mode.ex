defmodule Aesir.Credo.Check.NoCompileTimeGameMode do
  @moduledoc """
  Flags a compile-time game mode switch: `Application.compile_env` reading
  `:game_mode`, or `GameMode.mode()` evaluated in a module attribute. The mode seam
  is runtime, so one build serves both modes.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [
      check: "Read the game mode at runtime with GameMode.mode(), never at compile time."
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @type_attributes [:spec, :type, :typep, :opaque, :callback, :macrocallback]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({{:., _, [{:__aliases__, _, [:Application]}, fun]}, meta, args} = ast, issues, im)
       when fun in [:compile_env, :compile_env!] do
    if contains?(args, &(&1 == :game_mode)),
      do: {ast, [issue(im, meta, "Application.#{fun}") | issues]},
      else: {ast, issues}
  end

  defp walk({:@, meta, [{name, _, [value]}]} = ast, issues, im)
       when is_atom(name) and name not in @type_attributes do
    if contains?(value, &mode_call?/1),
      do: {ast, [issue(im, meta, "GameMode.mode") | issues]},
      else: {ast, issues}
  end

  defp walk(ast, issues, _im), do: {ast, issues}

  defp contains?(ast, pred) do
    {_ast, found?} = Macro.prewalk(ast, false, fn node, acc -> {node, acc or pred.(node)} end)
    found?
  end

  defp mode_call?({{:., _, [{:__aliases__, _, parts}, :mode]}, _, []}) when is_list(parts),
    do: List.last(parts) == :GameMode

  defp mode_call?(_ast), do: false

  defp issue(issue_meta, meta, trigger) do
    format_issue(issue_meta,
      message: "The game mode is a runtime seam; do not read it at compile time.",
      trigger: trigger,
      line_no: meta[:line]
    )
  end
end
