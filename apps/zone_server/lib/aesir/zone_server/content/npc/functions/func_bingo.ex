defmodule Aesir.ZoneServer.Content.Npc.Functions.FuncBingo do
  @moduledoc """
  Fills and displays a five-by-five Bingo plate.

  ## Behavior

  - Accepts each number from 1 through 25 once and remembers the first invalid square.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Script.Ctx

  @doc "Fills the plate from the requested square, returning 0 for a retry or 1 when complete."
  @spec call(Ctx.t(), [pos_integer()]) :: {Ctx.t(), 0 | 1}
  def call(ctx, [position]) do
    plate = get_temp_var(ctx, :bingoplate, []) |> Enum.take(position - 1)
    fill(ctx, plate, position)
  end

  defp fill(ctx, plate, 26), do: {set_temp_var(ctx, :bingoplate, plate), 1}

  defp fill(ctx, plate, position) do
    {ctx, number} = ctx |> display(plate) |> next() |> input(:int)

    if number in 1..25 and number not in plate do
      fill(ctx, plate ++ [number], position + 1)
    else
      ctx = ctx |> set_temp_var(:bingoplate, plate) |> set_temp_var(:bingo_case, position)
      {ctx, 0}
    end
  end

  @doc "Displays a five-row plate, highlighting the next empty square during entry."
  @spec display(Ctx.t(), [integer()]) :: Ctx.t()
  def display(ctx, plate) do
    squares = Enum.map(plate, &square/1)
    open = 25 - length(squares)
    blanks = if open > 0, do: ["^ff0000[__]^000000" | List.duplicate("[   ]", open - 1)], else: []

    (squares ++ blanks)
    |> Enum.chunk_every(5)
    |> Enum.reduce(ctx, fn row, ctx -> mes(ctx, Enum.join(row, " ")) end)
  end

  defp square(99), do: "[^ff0000-  -^000000]"
  defp square(n) when n < 10, do: "[0#{n}]"
  defp square(n), do: "[#{n}]"
end
