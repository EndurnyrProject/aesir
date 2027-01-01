defmodule Aesir.ZoneServer.Content.Npc.Other.ComodoGambling.BlacksmithMiner do
  @moduledoc """
  Dwayne sells 3 Carat Diamonds at the mine.

  ## Behavior

  - Sells up to 500 diamonds at 55,000 zeny each. Entering zero cancels the sale.
  - Checks funds and carrying capacity before accepting payment.

  ## Credits

  - Original from rAthena by Reddozen, Cypress and Zefris
  - Contributors: MasterOfMuppets, Lupus, ultramage, Paradox924X, L0ne_W0lf, Kisuka, Masao,
    Euphy and Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/comodo_gambling.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mjolnir_02",
        x: 85,
        y: 362,
        dir: 3,
        sprite: 726,
        name: "Blacksmith Miner",
        scope: :shared
      }
    ]

  @price 55_000

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes(
        "^3355FFWait a second! Right now, you're carrying too many items with you. Please come back after putting some of your things into Kafra Storage.^000000"
      )
      |> close()
    else
      offer(ctx)
    end
  end

  defp offer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Dwayne]")
      |> mes("Wahahahaha~")
      |> mes("I've dug up a fortune!")
      |> next()
      |> mes("[Dwayne]")
      |> mes("Diamonds! Hundreds and")
      |> mes("thousands of Diamonds,")
      |> mes("all of them mine!")
      |> mes("I'm rich!")
      |> emotion(:smile)
      |> next()
      |> select(["I want to buy some.", "Congratulations."])

    case choice do
      1 ->
        order(ctx)

      2 ->
        ctx
        |> mes("[Dwayne]")
        |> mes("Haha, thank you~")
        |> mes("If by any chance")
        |> mes("you need a diamond,")
        |> mes("please drop by.")
        |> mes("I'll sell them to")
        |> mes("you at a cheap price.")
        |> close()

      _ ->
        ctx
    end
  end

  defp order(ctx) do
    {ctx, amount} =
      ctx
      |> mes("[Dwayne]")
      |> mes("Ah, you have an")
      |> mes("eye for valuables!")
      |> mes("Sure, sure why not!")
      |> mes("I'll give you a discount, too!")
      |> mes("55,000 Zeny for a diamond,")
      |> mes("how does that sound?")
      |> next()
      |> mes("[Dwayne]")
      |> mes("How many")
      |> mes("diamonds do you need?")
      |> mes("If you change your mind,")
      |> mes("please enter '0' to cancel.")
      |> next()
      |> input(:int)

    cond do
      amount == 0 ->
        ctx
        |> mes("[Dwayne]")
        |> mes("Alright, you've")
        |> mes("canceled the trade.")
        |> mes("Take care!")
        |> close()

      amount not in 1..500 ->
        ctx
        |> mes("[Dwayne]")
        |> mes("The maximum")
        |> mes("amount is 500.")
        |> mes("Please enter 500 or less.")
        |> close()

      true ->
        sell(ctx, amount)
    end
  end

  defp sell(ctx, amount) do
    cost = amount * @price

    cond do
      zeny(ctx) < cost ->
        ctx
        |> mes("[Dwayne]")
        |> mes("Errr...")
        |> mes("I'm sorry, but you")
        |> mes("do not have enough money.")
        |> mes("I'll be losing money if")
        |> mes("I sell them at that price.")
        |> close()

      max_weight(ctx) - weight(ctx) < amount * 100 ->
        ctx
        |> mes("[Dwayne]")
        |> mes("Errr...")
        |> mes("You're carrying too many items.")
        |> mes(
          "I don't think give you anything if there's no room in your inventory. Why don't you put some of your stuff into Kafra Storage?"
        )
        |> close()

      true ->
        ctx
        |> pay_zeny(cost)
        |> give_item(732, amount)
        |> mes("[Dwayne]")
        |> mes("Thank you for")
        |> mes("buying my diamonds!")
        |> mes("You're welcome to")
        |> mes("come back anytime.")
        |> close()
    end
  end
end
