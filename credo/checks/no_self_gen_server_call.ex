defmodule Aesir.Credo.Check.NoSelfGenServerCall do
  @moduledoc """
  Flags `GenServer.call(self(), ...)`. A process calling itself deadlocks until the
  call times out; continue deferred work with a self `send` or `cast` instead.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    explanations: [check: "Never `GenServer.call(self(), ...)`; use a self send or cast."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk(
         {{:., _, [{:__aliases__, _, [:GenServer]}, :call]}, meta, [{:self, _, []} | _]} = ast,
         issues,
         im
       ),
       do: {ast, [issue(im, meta) | issues]}

  defp walk(
         {:|>, meta, [{:self, _, []}, {{:., _, [{:__aliases__, _, [:GenServer]}, :call]}, _, _}]} =
           ast,
         issues,
         im
       ),
       do: {ast, [issue(im, meta) | issues]}

  defp walk(ast, issues, _im), do: {ast, issues}

  defp issue(issue_meta, meta) do
    format_issue(issue_meta,
      message: "GenServer.call(self(), ...) deadlocks; use send/cast to self.",
      trigger: "GenServer.call",
      line_no: meta[:line]
    )
  end
end
