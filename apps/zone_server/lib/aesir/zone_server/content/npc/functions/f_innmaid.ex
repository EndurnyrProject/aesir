defmodule Aesir.ZoneServer.Content.Npc.Functions.FInnmaid do
  @moduledoc """
  Reception menu shared by the town inns.

  ## Behavior

  - Saves the respawn point at the inn's own save location.
  - Charges 5,000 zeny for a rest that restores all HP and SP, then returns so the calling
    receptionist can show the guest to a room.
  - Every other choice, and a guest who cannot pay, ends the calling script.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Darkchild
    - Playtester
    - kobra_k88
    - erKURITA
    - L0ne_W0lf
    - Samuray22
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx

  @doc """
  Callable rAthena global function `F_InnMaid`.

  Takes the speaker's title, the inn's name, and the map, x and y of its save location. Returns
  `{ctx, nil}` after a paid rest; every other path throws `{:script_end, ctx}`.
  """
  @spec call(Ctx.t(), [term()]) :: {Ctx.t(), nil}
  def call(ctx, args), do: scoped_call(ctx, args, &run/2)

  defp run(ctx, [title, inn, map, x, y]) do
    {ctx, choice} =
      ctx
      |> mes(title)
      |> mes("Welcome to")
      |> mes("#{inn}.")
      |> mes("How may I help you?")
      |> next()
      |> select(["Save", "Take a Rest -> 5000 zeny", "Cancel"])

    case choice do
      1 -> ctx |> save_respawn(title, map, x, y) |> halt()
      2 -> ctx |> mes(title) |> rest()
      3 -> ctx |> close() |> halt()
      _ -> halt(ctx)
    end
  end

  defp save_respawn(ctx, title, map, x, y) do
    ctx
    |> mes(title)
    |> mes("Your respawn point")
    |> mes("has been saved.")
    |> mes("Thank you,")
    |> mes("please come again.")
    |> savepoint(map, x, y)
    |> close()
  end

  defp rest(ctx) do
    if zeny(ctx) < 5000 do
      ctx
      |> mes(
        "I'm sorry, but the service charge is 5,000 zeny. Please make sure that you have enough money to check in next time, okay?"
      )
      |> close()
      |> halt()
    else
      ctx =
        ctx
        |> mes("Thank you.")
        |> mes("I hope you")
        |> mes("enjoy your rest~")
        |> close2()
        |> pay_zeny(5000)
        |> percent_heal(hp: 100, sp: 100)

      {ctx, nil}
    end
  end

  defp halt(ctx), do: throw({:script_end, ctx})
end
