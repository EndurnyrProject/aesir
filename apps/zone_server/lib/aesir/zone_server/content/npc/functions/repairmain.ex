defmodule Aesir.ZoneServer.Content.Npc.Functions.Repairmain do
  @moduledoc """
  Repairs every broken item in the player's inventory for the repairmen in town.

  ## Behavior

  - Counts the broken items and offers to repair all of them for 5000 Zeny each.
  - Refuses the repair when the player cannot pay for all of them.
  - Counts the items again before charging and stops when the number changed.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Syrus22
    - dafide18
    - Skotlex
    - Xantara
    - Masao
    - Euphy
    - Atemo
    - Lemongrass

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script merchants/refine.txt
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx

  @repair_price 5000

  @doc """
  Callable rAthena global function `repairmain(npc_name)`; throws `{:script_end, ctx}` once the
  conversation is over.
  """
  @spec call(Ctx.t(), [term()]) :: no_return()
  def call(ctx, args) do
    npc = "[#{Enum.at(args, 0, 0)}]"

    {ctx, choice} =
      ctx
      |> mes(npc)
      |> mes("Hey there!")
      |> mes("Do you want me")
      |> mes("to repair any items?")
      |> mes("You can count on me")
      |> mes("for item repairs!")
      |> next()
      |> select(["Actually, I do have some items...", "None at the moment."])

    ctx =
      case choice do
        1 -> inspect_items(ctx, npc, count_broken(ctx))
        2 -> dismiss(ctx, npc)
      end

    throw({:script_end, ctx})
  end

  defp count_broken(ctx) do
    1
    |> Stream.iterate(&(&1 + 1))
    |> Enum.take_while(&(getbrokenid(ctx, &1) != 0))
    |> length()
  end

  defp dismiss(ctx, npc) do
    ctx
    |> mes(npc)
    |> mes("Hohoho...")
    |> mes("You don't have")
    |> mes("any business with me")
    |> mes("if you don't have any")
    |> mes("items to repair.")
    |> close()
  end

  defp inspect_items(ctx, npc, 0) do
    ctx
    |> mes(npc)
    |> mes("Oh wow, this is incredible!")
    |> mes("You must take very good care of your things. None of your items are damaged!")
    |> next()
    |> mes(npc)
    |> mes("If everyone is like you, I'm going to be unemployed!! Haha~!")
    |> close()
  end

  defp inspect_items(ctx, npc, broken) do
    total_cost = @repair_price * broken

    {ctx, choice} =
      ctx
      |> mes(npc)
      |> mes("Hmm...")
      |> mes("Let's see...")
      |> mes("Out of all your items,")
      |> mes("#{broken} are damaged.")
      |> mes("Would you like to repair?")
      |> next()
      |> mes(npc)
      |> mes(
        "Each repair costs #{@repair_price} Zeny. So to repair all your damaged items would cost #{total_cost} Zeny! Would you like to repair the items?"
      )
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 -> repair_items(ctx, npc, broken, total_cost)
      2 -> decline_repair(ctx, npc)
    end
  end

  defp decline_repair(ctx, npc) do
    ctx
    |> mes(npc)
    |> mes(
      "Well, it's no skin off my nose, but it's not good to leave items damaged. You should get them repaired as soon as possible!"
    )
    |> close()
  end

  defp repair_items(ctx, npc, broken, total_cost) do
    cond do
      zeny(ctx) < total_cost ->
        ctx
        |> mes(npc)
        |> mes("Whoa whoa...")
        |> mes(
          "Check your wallet before you receive the repair bill! I can't repair anything because you don't have enough Zeny."
        )
        |> close()

      count_broken(ctx) != broken ->
        ctx
        |> mes(npc)
        |> mes(
          "Mmm? Something's wrong. Wait... Equip the items you need to repair and then come back to me."
        )
        |> close()

      true ->
        ctx = pay_zeny(ctx, total_cost)

        broken..1//-1
        |> Enum.reduce(ctx, &repair(&2, &1))
        |> mes(npc)
        |> mes(
          "Okay! All done. Now, try to be a little more careful. Items have lives too you know."
        )
        |> close()
    end
  end
end
