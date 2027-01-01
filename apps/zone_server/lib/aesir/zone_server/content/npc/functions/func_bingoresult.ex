defmodule Aesir.ZoneServer.Content.Npc.Functions.FuncBingoresult do
  @moduledoc """
  Announces one Bingo draw.

  ## Behavior

  - Activates the corresponding number trigger at each of the five seats.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  - Publishes the current draw before activating the seats so the prize sees the same number.
  """

  import Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Script.Ctx

  @doc "Calls the given draw and opens the five matching number triggers."
  @spec call(Ctx.t(), [pos_integer()]) :: {Ctx.t(), nil}
  def call(ctx, [draw]) do
    number = Enum.fetch!(get_server_var(ctx, "bingo", []), draw - 1)

    text =
      "Eukran: The #{num_suffix(ctx, draw)} number is #{number}. Please check your Bingo Plate."

    ctx =
      ctx
      |> mapannounce("que_bingo", text, 4, 0xFFAB54)
      |> set_server_temp_var("bingoresult", draw)

    ctx =
      Enum.reduce(~w(a b c d e), ctx, fn seat, ctx -> enablenpc(ctx, "#{draw}#{seat}#bingo") end)

    {ctx, nil}
  end
end
