defmodule Aesir.ZoneServer.Content.Npc.Functions.KunaiTrade do
  @moduledoc """
  Exchanges shurikens and elemental stones for elemental kunai on behalf of Kashin.

  ## Behavior

  - States the price of a set of 10 kunai and asks how many sets to trade, from 1 to 500.
  - Checks the materials and the free weight for the whole order before trading.
  - Always ends the calling script.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team
    - erKURITA
    - Playtester
    - ultramage
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Rathena

  @doc """
  Callable rAthena global function `Kunai_Trade`; throws `{:script_end, ctx}`.

  Takes the shuriken id, its amount per set, the stone id, its amount per set, and the kunai id.
  """
  @spec call(Ctx.t(), [integer()]) :: no_return()
  def call(ctx, args), do: scoped_call(ctx, args, &run/2)

  @spec run(Ctx.t(), [integer()]) :: no_return()
  defp run(ctx, [shuriken_id, shurikens_per_set, stone_id, stones_per_set, kunai_id]) do
    {ctx, sets} =
      ctx
      |> mes("[Kashin]")
      |> mes("You can exchange")
      |> mes("#{shurikens_per_set} #{Rathena.getitemname(shuriken_id)} and")
      |> mes("#{stones_per_set} #{Rathena.getitemname(stone_id)} for every")
      |> mes("set of 10 #{Rathena.getitemname(kunai_id)}.")
      |> next()
      |> mes("[Kashin]")
      |> mes("I can only give you a maximum of 500 sets of Kunais at a time.")
      |> mes("If you want to cancel the trade, then please enter ''0.'' How many")
      |> mes("Kunai sets would you like?")
      |> next()
      |> input(:int)

    shurikens = shurikens_per_set * sets
    stones = stones_per_set * sets
    kunais = 10 * sets

    cond do
      sets < 1 or sets > 500 ->
        ctx |> refuse_amount() |> halt()

      count_item(ctx, shuriken_id) < shurikens or count_item(ctx, stone_id) < stones ->
        ctx |> refuse_missing_materials() |> halt()

      checkweight(ctx, [{kunai_id, kunais}]) == 0 ->
        ctx |> refuse_overweight() |> halt()

      true ->
        ctx
        |> confirm_trade()
        |> delitem(shuriken_id, shurikens)
        |> delitem(stone_id, stones)
        |> give_item(kunai_id, kunais)
        |> close()
        |> halt()
    end
  end

  defp refuse_amount(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("Eh? I'm sorry, but")
    |> mes("I can't give you that")
    |> mes("many Kunai sets. Please")
    |> mes("enter a value less than 500.")
    |> close()
  end

  defp refuse_missing_materials(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("Hmm, you don't have")
    |> mes("enough items for this")
    |> mes("Kunai exchange. Please")
    |> mes("check your items again.")
    |> close()
  end

  defp refuse_overweight(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("Hmm, it seems like your")
    |> mes("Inventory doesn't have")
    |> mes("enough space to store")
    |> mes("more items. You better")
    |> mes("free up some space first.")
    |> close()
  end

  defp confirm_trade(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("Great, everything is in")
    |> mes("order, so let's go ahead")
    |> mes("and complete this trade.")
    |> mes("I'm sure that you'll be")
    |> mes("quite satisfied with")
    |> mes("these Kunais.")
  end

  defp halt(ctx), do: throw({:script_end, ctx})
end
