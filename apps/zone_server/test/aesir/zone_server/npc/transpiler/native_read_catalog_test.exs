defmodule Aesir.ZoneServer.Npc.Transpiler.NativeReadCatalogTest do
  @moduledoc "Checks that expression calls emitted directly by codegen are native to the analyzer."
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Npc.Transpiler.Analyzer
  alias Aesir.ZoneServer.Npc.Transpiler.Codegen

  @allowed []

  test "directly emitted call reads are listed in the analyzer's native commands" do
    {_, native} =
      Macro.prewalk(source_ast(Analyzer), [], fn
        {:@, _, [{:native_cmds, _, [{:sigil_w, _, [{:<<>>, _, [text]}, []]}]}]} = node, acc ->
          {node, String.split(text) ++ acc}

        node, acc ->
          {node, acc}
      end)

    {_, reads} = Macro.prewalk(source_ast(Codegen), [], &collect_reads/2)
    missing = Enum.sort(Enum.uniq(reads) -- native) -- @allowed

    assert missing == [], "codegen-native reads missing from analyzer: #{inspect(missing)}"
  end

  defp source_ast(module) do
    module.module_info(:compile)[:source] |> File.read!() |> Code.string_to_quoted!()
  end

  defp collect_reads({:@, _, [{:rathena_calls, _, [{:%{}, _, calls}]}]} = node, acc),
    do: {node, Enum.map(calls, &elem(&1, 0)) ++ acc}

  defp collect_reads({:defp, _, [head | _]} = node, acc),
    do: {node, call_names(head) ++ acc}

  defp collect_reads(node, acc), do: {node, acc}

  defp call_names(
         {:when, _, [{:hoist_walk, _, [{:{}, _, [:call, name, _]} | _]}, {:in, _, [name, names]}]}
       )
       when is_list(names), do: names

  defp call_names({:when, _, [head, _guard]}), do: call_names(head)

  defp call_names({function, _, [{:{}, _, [:call, name, _]} | _]})
       when function in [:render, :hoist_walk] and is_binary(name), do: [name]

  defp call_names(_head), do: []
end
