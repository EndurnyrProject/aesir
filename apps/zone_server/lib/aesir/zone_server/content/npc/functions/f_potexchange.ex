defmodule Aesir.ZoneServer.Content.Npc.Functions.FPotexchange do
  @moduledoc """
  Exchanges common monster drops for Red Potions on behalf of the town Merchants.

  ## Behavior

  - Turns away players who cannot afford a single potion.
  - States how many potions the carried items are worth, then asks how many to trade: 0 cancels,
    and more than 100 is asked again.
  - Always ends the calling script.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Team
    - L0ne_W0lf
    - Lupus
    - KarLaeda

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Rathena

  @red_potion 501

  @doc """
  Callable rAthena global function `F_PotExchange`; throws `{:script_end, ctx}`.

  Takes the id of the item to collect and how many of it one Red Potion costs.
  """
  @spec call(Ctx.t(), [integer()]) :: no_return()
  def call(ctx, args), do: scoped_call(ctx, args, &run/2)

  @spec run(Ctx.t(), [integer()]) :: no_return()
  defp run(ctx, [item_id, items_per_potion]) do
    if count_item(ctx, item_id) < items_per_potion,
      do: ctx |> demand_items(item_id) |> halt(),
      else: ctx |> offer_deal(item_id, items_per_potion) |> halt()
  end

  defp demand_items(ctx, item_id) do
    item_name = Rathena.getitemname(item_id)

    ctx
    |> mes("[Merchant]")
    |> mes("Hey, where are")
    |> mes("all those #{item_name}")
    |> mes("that you promised?")
    |> mes("Give me #{item_name}!")
    |> close()
  end

  defp offer_deal(ctx, item_id, items_per_potion) do
    item_name = Rathena.getitemname(item_id)
    carried = count_item(ctx, item_id)

    {ctx, choice} =
      ctx
      |> mes("[Merchant]")
      |> mes("Okay, let me check")
      |> mes("how many #{item_name} you")
      |> mes("have on you. Hmm...")
      |> next()
      |> mes("[Merchant]")
      |> mes("You have")
      |> mes("a total of #{carried} #{item_name}.")
      |> mes("I can give you a total")
      |> mes("of #{div(carried, items_per_potion)} Red Potions for those.")
      |> next()
      |> mes("[Merchant]")
      |> mes("What do you say?")
      |> mes("Do we have a deal?")
      |> next()
      |> select(["Deal.", "No deal."])

    if choice == 1,
      do: trade(ctx, item_id, items_per_potion),
      else: regret_refusal(ctx)
  end

  defp trade(ctx, item_id, items_per_potion) do
    {ctx, potions} =
      ctx
      |> mes("[Merchant]")
      |> mes("You know the exact")
      |> mes("number of Red Potions")
      |> mes("you want to receive for")
      |> mes("those #{Rathena.getitemname(item_id)}, don't you?")
      |> next()
      |> mes("[Merchant]")
      |> mes("Now, I can trade you")
      |> mes("a minimum of 1 Red Potion")
      |> mes("and a maximum of 100 Red Potions")
      |> mes("at one time. If you change your")
      |> mes("mind, just enter '0' to cancel.")
      |> next()
      |> ask_potion_amount()

    price = potions * items_per_potion

    cond do
      potions == 0 ->
        scold_indecision(ctx)

      count_item(ctx, item_id) < price ->
        refuse_amount(ctx)

      true ->
        ctx
        |> mes("[Merchant]")
        |> mes("There you go!")
        |> mes("Check how many Red Potions")
        |> mes("I've given you, it should be good. Thanks, that was a good deal~")
        |> delitem(item_id, price)
        |> give_item(@red_potion, potions)
        |> close()
    end
  end

  defp ask_potion_amount(ctx) do
    {ctx, answer} = input(ctx, :int)

    case Rathena.input_int(answer, 0, 101) do
      {_status, potions} when potions > 100 ->
        ctx
        |> mes("[Merchant]")
        |> mes("I can't give you more")
        |> mes("than 100 Red Potions")
        |> mes("at once. Let's try")
        |> mes("this again.")
        |> next()
        |> ask_potion_amount()

      {_status, potions} ->
        {ctx, potions}
    end
  end

  defp scold_indecision(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes("What...?")
    |> mes("Why the hell do you")
    |> mes("even bother to talk to me?")
    |> mes("Pretty indecisive, aren't you?")
    |> close()
  end

  defp refuse_amount(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes(
      "Uh oh, the number you entered doesn't seem right. You better check the number of Red Potions that you can trade for again."
    )
    |> close()
  end

  defp regret_refusal(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes("Huh~")
    |> mes("Alright.")
    |> mes("Though aren't")
    |> mes("Red Potions more useful")
    |> mes("to an adventurer like you?")
    |> close()
  end

  defp halt(ctx), do: throw({:script_end, ctx})
end
