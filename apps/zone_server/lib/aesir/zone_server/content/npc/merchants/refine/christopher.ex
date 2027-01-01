defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Christopher do
  @moduledoc """
  Forging supplier who runs the blacksmith workshop in Geffen.

  ## Behavior

  - Sells anvils and hammers one at a time, and furnaces, Phracon and Emveretarcon in amounts of up
    to 500. Entering 0 cancels the deal and an amount out of range is asked for again.
  - Refuses a sale the player cannot pay for, and a bulk sale they cannot carry.
  - Purifies 5 Rough Oridecons into an Oridecon, or 5 Rough Eluniums into an Elunium.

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

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "geffen_in",
        x: 110,
        y: 172,
        dir: 0,
        sprite: 63,
        name: "Christopher",
        scope: :shared,
        unique_name: "Christopher#1"
      }
    ]

  @rough_oridecon 756
  @rough_elunium 757
  @oridecon 984
  @elunium 985
  @rough_per_ore 5
  @max_amount 500

  @short_of_zeny "I don't think I can let ye have this with the zeny ye have. I can't lose me money because of ye."
  @thanks "Thank ye fer shopping at me workshop. Feel free to come anytime, whenever ye need."
  @farewell "Feel free to come anytime, whenever ye need. Fare ye well."

  @furnace %{
    item: 612,
    price: 150,
    cancelled: ["Aye, the deal is canceled. Fare ye well."],
    short_of_zeny: @short_of_zeny,
    no_room:
      "Ye look like you don't got enough room in yer inventory. Put some stuff into your Kafra Storage, why don't ye?",
    thanks: @thanks
  }
  @phracon %{
    item: 1010,
    price: 200,
    cancelled: ["Deal has", "been canceled.", "Fare ye well."],
    short_of_zeny:
      "Ye don't have enough money. Ye know I can't sell this at a lower price... You know how the wifey nags about Zeny.",
    no_room:
      "Ye look like you don't have the room to carry anythin' new. Why don't ye put some things into Kafra Storage n' come back.",
    thanks: @thanks
  }
  @emveretarcon %{
    item: 1011,
    price: 1000,
    cancelled: ["Deal has", "been canceled.", "Fare ye well."],
    short_of_zeny: @short_of_zeny,
    no_room:
      "Me friend... Seems to me ye don't have Inventory space. Why doncha put some things into Kafra Storage first?",
    thanks:
      "Thank ye fer shopping at me workshop. Feel free to come anytime, whenever ye need, whenever ye want."
  }

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> speak(
        "Welcome to Christopher's Workshop. Ye can get all yer stuff for forging here. What business"
      )
      |> mes("brings ye to me?")
      |> next()
      |> select([
        "Purchase Anvil",
        "Purchase Forging Item",
        "Purchase Metal",
        "Purify Rough Ores",
        "Cancel"
      ])

    case choice do
      1 ->
        offer_anvils(ctx)

      2 ->
        offer_tools(ctx)

      3 ->
        offer_metals(ctx)

      4 ->
        offer_purification(ctx)

      5 ->
        ctx
        |> speak(
          "Feel free to come anytime, whenever ye need and whenever ye want. Fare ye well."
        )
        |> close()
    end
  end

  defp offer_anvils(ctx) do
    {ctx, choice} =
      ctx
      |> speak(
        "A better Anvil gives ye a greeeater chance to make better weapons, ye know? But they'll cost ye more zeny. Just get it off yer chest and buy what fits your purposes best, laddy."
      )
      |> next()
      |> select([
        "Anvil - 30,000 zeny",
        "Oridecon Anvil - 120,000 zeny",
        "Golden Anvil - 300,000 zeny",
        "Better Anvil than the others.",
        "Cancel."
      ])

    case choice do
      1 ->
        sell_one(
          ctx,
          986,
          30_000,
          "This is the cheapest one, but efficient enough to forge most items. Thank ye fer shopping at me workshop.  Feel free to come anytime, whenever ye need."
        )

      2 ->
        sell_one(
          ctx,
          987,
          120_000,
          "Aye, friend ye have an eye for the anvil. This must be the proper anvil for a Blacksmith, eh? Thank ye fer shopping at me workshop.  Feel free to come anytime, whenever ye need."
        )

      3 ->
        sell_one(
          ctx,
          988,
          300_000,
          "This one is the best among all me stuffs in me workshop! With this, ye can rule the Blacksmith world! Thank ye fer shopping at me workshop.  Feel free to come anytime, whenever ye need."
        )

      4 ->
        ctx
        |> speak("Well, sorry. But I don't have anythin' harder' than the Golden Anvil.")
        |> next()
        |> speak(
          "Me thinks 'Ringgel,' the Legendary Anvil Maker would have one. But, I don't think ye can find him, though he be somewhere in this world."
        )
        |> close()

      5 ->
        ctx
        |> speak("Okay, feel free to come anytime, whenever ye need. Fare ye well.")
        |> close()
    end
  end

  defp offer_tools(ctx) do
    {ctx, choice} =
      ctx
      |> speak(
        "A respectable blacksmith uses fine tools. Ye can become one o'those with me Stuff. Choose anything ye want."
      )
      |> next()
      |> select([
        "Mini-Furnace - 150 zeny",
        "Iron Hammer - 1000 zeny",
        "Golden Hammer - 3000 zeny",
        "Oridecon Hammer - 5000 zeny",
        "Cancel."
      ])

    case choice do
      1 ->
        ctx
        |> speak(
          "It's a much needed tool fer refining metal! So, How many do ye wish to buy? If ye want to quit, just type the number '0.'"
        )
        |> next()
        |> ask_amount(@furnace)

      2 ->
        sell_one(ctx, 613, 1000, @thanks)

      3 ->
        sell_one(ctx, 614, 3000, @thanks)

      4 ->
        sell_one(ctx, 615, 5000, @thanks)

      5 ->
        ctx |> speak(@farewell) |> close()
    end
  end

  defp offer_metals(ctx) do
    {ctx, choice} =
      ctx
      |> speak(
        "I prepare every Metal, and only the high quality ones o'course. Now then, which one do ye need?"
      )
      |> next()
      |> select(["Phracon - 200z.", "Emveretarcon - 1000z.", "Cancel."])

    case choice do
      1 ->
        ctx
        |> speak(
          "So, How many do ye wish to buy? If ye dont want anything, just type the number as '0.'"
        )
        |> next()
        |> ask_amount(@phracon)

      2 ->
        ctx
        |> speak(
          "So, how many do ye wish to buy? If ye dont want anything at all, just type the number as '0.'"
        )
        |> next()
        |> ask_amount(@emveretarcon)

      3 ->
        ctx |> speak(@farewell) |> close()
    end
  end

  defp offer_purification(ctx) do
    {ctx, choice} =
      ctx
      |> speak(
        "I can purify yer Oridecon and Elunium. I make a refined Ore out of 5 o'each rough ones. Well... Which one do ye want to make?"
      )
      |> next()
      |> select(["Make Oridecon", "Make Elunium", "Cancel."])

    case choice do
      1 -> purify_oridecon(ctx)
      2 -> purify_elunium(ctx)
      3 -> ctx |> speak(@farewell) |> close()
    end
  end

  defp purify_oridecon(ctx) do
    if count_item(ctx, @rough_oridecon) < @rough_per_ore do
      ctx
      |> speak("I told ye, I need 5 o'the rough Oridecons fer one Oridecon.")
      |> close()
    else
      ctx
      |> delitem(@rough_oridecon, @rough_per_ore)
      |> give_item(@oridecon, 1)
      |> speak(
        "Here's an Oridecon fer ye. Ye will be always welcome here, I'll be waitin' for ye."
      )
      |> close()
    end
  end

  defp purify_elunium(ctx) do
    if count_item(ctx, @rough_elunium) < @rough_per_ore do
      ctx
      |> speak("I told ye, I need 5 rough Eluniums fer one Elunium.")
      |> close()
    else
      ctx
      |> delitem(@rough_elunium, @rough_per_ore)
      |> give_item(@elunium, 1)
      |> speak(
        "Arrr, here's yer Elunium. Yer business is always welcome here, so feel free to come again."
      )
      |> close()
    end
  end

  defp sell_one(ctx, item, price, thanks) do
    if zeny(ctx) < price do
      ctx |> speak(@short_of_zeny) |> close()
    else
      ctx
      |> give_item(item, 1)
      |> pay_zeny(price)
      |> speak(thanks)
      |> close()
    end
  end

  defp ask_amount(ctx, goods) do
    {ctx, amount} = input(ctx, :int)

    cond do
      amount == 0 ->
        goods.cancelled
        |> Enum.reduce(mes(ctx, "[Christopher Guillenrow]"), &mes(&2, &1))
        |> close()

      amount < 0 or amount > @max_amount ->
        ctx
        |> speak("Ye can buy 500, er less.")
        |> next()
        |> ask_amount(goods)

      true ->
        sell_bulk(ctx, goods, amount)
    end
  end

  defp sell_bulk(ctx, goods, amount) do
    cost = amount * goods.price

    cond do
      zeny(ctx) < cost ->
        ctx |> speak(goods.short_of_zeny) |> close()

      checkweight(ctx, [{goods.item, amount}]) == 0 ->
        ctx |> speak(goods.no_room) |> close()

      true ->
        ctx
        |> give_item(goods.item, amount)
        |> pay_zeny(cost)
        |> speak(goods.thanks)
        |> close()
    end
  end

  defp speak(ctx, line), do: ctx |> mes("[Christopher Guillenrow]") |> mes(line)
end
