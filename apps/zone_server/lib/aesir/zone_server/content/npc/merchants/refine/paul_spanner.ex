defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.PaulSpanner do
  @moduledoc """
  Forging supplier for the blacksmiths of Einbroch.

  ## Behavior

  - Turns the player away when they have no room for another item.
  - Sells anvils one at a time, and tools and metals in amounts of up to 500. Entering 0 cancels the
    trade and an amount out of range is asked for again.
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
      %{map: "ein_in01", x: 38, y: 29, dir: 0, sprite: 63, name: "Paul Spanner", scope: :shared}
    ]

  @capacity_probe [{1201, 1}]
  @rough_oridecon 756
  @rough_elunium 757
  @oridecon 984
  @elunium 985
  @rough_per_ore 5
  @max_amount 500

  @thanks "Thank you for using my shop. If you need anything, just let me know."

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, @capacity_probe) == 0,
      do: refuse_overloaded(ctx),
      else: offer_services(ctx)
  end

  defp refuse_overloaded(ctx) do
    ctx
    |> mes("- Wait a minute !! -")
    |> mes("- Currently you're carrying -")
    |> mes("- too many items with you. -")
    |> mes("- Please try again -")
    |> mes("- after you lose some weight. -")
    |> close()
  end

  defp offer_services(ctx) do
    {ctx, choice} =
      ctx
      |> speak("Welcome, my friend.")
      |> mes("In my shop, you will find everything that you need in forging.")
      |> mes("Tell me what you need.")
      |> next()
      |> select([
        "Purchase Anvil.",
        "Purchase Forging Items.",
        "Purchase Metal.",
        "Process Ores.",
        "Quit."
      ])

    case choice do
      1 -> offer_anvils(ctx)
      2 -> offer_tools(ctx)
      3 -> offer_metals(ctx)
      4 -> offer_processing(ctx)
      5 -> say_goodbye(ctx)
    end
  end

  defp offer_anvils(ctx) do
    {ctx, choice} =
      ctx
      |> speak("Anvil is the most necessary item for Blacksmiths.")
      |> mes("Since you will use an Anvil more than once, you'd better buy a nice one.")
      |> next()
      |> select([
        "Anvil - 30,000z.",
        "Oridecon Anvil - 120,000z.",
        "Golden Anvil - 300,000z.",
        "I need a better anvil.",
        "Cancel."
      ])

    case choice do
      1 ->
        sell_anvil(
          ctx,
          986,
          30_000,
          "It is the cheapest anvil which has the most basic ability.",
          @thanks
        )

      2 ->
        sell_anvil(
          ctx,
          987,
          120_000,
          "Ah, you have an eye for anvil. A Blacksmith needs an anvil at least as good as this.",
          @thanks
        )

      3 ->
        sell_anvil(
          ctx,
          988,
          300_000,
          "I can tell your ambition to become a good Blacksmith just by looking at you to choose this Golden Anvil!",
          "This anvil will surely aid you in creating the best weapons."
        )

      4 ->
        ctx
        |> speak("I am sorry, but I do not sell better anvils than Golden Anvil.")
        |> mes(
          "Unless you find the legendary anvil of 'Linggell', I don't think that you could find better one than Golden Anvil in any other places."
        )
        |> close()

      5 ->
        say_goodbye(ctx)
    end
  end

  defp sell_anvil(ctx, anvil, price, comment, closing) do
    if zeny(ctx) < price do
      ctx
      |> speak("With that much of money, you cannot even buy a toy anvil!")
      |> close()
    else
      ctx
      |> give_item(anvil, 1)
      |> pay_zeny(price)
      |> speak(comment)
      |> mes(closing)
      |> close()
    end
  end

  defp offer_tools(ctx) do
    {ctx, choice} =
      ctx
      |> speak("You need various materials to process ores and to forge weapons.")
      |> mes("I have everything that you need. Take a look.")
      |> next()
      |> select([
        "Mini Furnace - 150z.",
        "Iron Hammer - 1,000z.",
        "Golden Hammer - 3,000z.",
        "Oridecon Hammer - 5,000z.",
        "Cancel."
      ])

    case choice do
      1 ->
        ctx
        |> speak("You definitely need this furnace to process ores!")
        |> next()
        |> order_tool(612, 150)

      2 ->
        order_tool(ctx, 613, 1000)

      3 ->
        order_tool(ctx, 614, 3000)

      4 ->
        order_tool(ctx, 615, 5000)

      5 ->
        say_goodbye(ctx)
    end
  end

  defp order_tool(ctx, tool, price) do
    ctx
    |> speak("So, how many do you need? If you want to cancel the trade, enter '0'.")
    |> next()
    |> ask_amount(:tool, tool, price)
  end

  defp offer_metals(ctx) do
    {ctx, choice} =
      ctx
      |> speak("I have high quality metal.")
      |> mes("So, which metal would you like to buy?")
      |> next()
      |> select(["Phracon - 200z.", "Emveretarcon - 1,000z.", "Quit."])

    case choice do
      1 -> order_metal(ctx, 1010, 200)
      2 -> order_metal(ctx, 1011, 1000)
      3 -> say_goodbye(ctx)
    end
  end

  defp order_metal(ctx, metal, price) do
    ctx
    |> speak("So, how many of them do you need? If you want to cancel the trade, enter '0'.")
    |> next()
    |> ask_amount(:metal, metal, price)
  end

  defp ask_amount(ctx, kind, item, price) do
    {ctx, amount} = input(ctx, :int)

    cond do
      amount == 0 ->
        ctx |> speak(cancelled_line(kind)) |> close()

      amount < 0 or amount > @max_amount ->
        ctx
        |> speak(limit_line(kind))
        |> next()
        |> ask_amount(kind, item, price)

      true ->
        sell_bulk(ctx, kind, item, amount, amount * price)
    end
  end

  defp sell_bulk(ctx, kind, item, amount, cost) do
    cond do
      zeny(ctx) < cost ->
        ctx
        |> speak("You don't have enough money. Sorry, I cannot sell them at a loss.")
        |> close()

      checkweight(ctx, [{item, amount}]) == 0 ->
        ctx |> speak(no_room_line(kind)) |> close()

      true ->
        ctx
        |> trade(kind, item, amount, cost)
        |> speak(@thanks)
        |> close()
    end
  end

  defp trade(ctx, :tool, item, amount, cost),
    do: ctx |> pay_zeny(cost) |> give_item(item, amount)

  defp trade(ctx, :metal, item, amount, cost),
    do: ctx |> give_item(item, amount) |> pay_zeny(cost)

  defp cancelled_line(:tool),
    do: "You have canceled the trade. If you need anything, just let me know."

  defp cancelled_line(:metal),
    do: "The trade has been canceled. If you need anything, just let me know."

  defp limit_line(:tool), do: "You can only buy 500 or less at a time."
  defp limit_line(:metal), do: "You can buy 500 or less at a time."

  defp no_room_line(:tool),
    do: "Hey, you look pale. Why don't you go lighten your weight first."

  defp no_room_line(:metal),
    do: "Hey, you look pale. Why don't you go lighten your weight first?"

  defp offer_processing(ctx) do
    {ctx, choice} =
      ctx
      |> speak("I can process Oridecon and Elunium for you.")
      |> mes("You need 5 ores to process them into one Oridecon or Elunium.")
      |> mes("So, which one do you want to process?")
      |> select(["Oridecon", "Elunium", "Quit."])

    case choice do
      1 -> process_ore(ctx, "Oridecon", @rough_oridecon, @oridecon)
      2 -> process_ore(ctx, "Elunium", @rough_elunium, @elunium)
      3 -> say_goodbye(ctx)
    end
  end

  defp process_ore(ctx, ore_name, rough, ore) do
    if count_item(ctx, rough) < @rough_per_ore do
      ctx
      |> speak("You need 5 ores to process them into one pure #{ore_name}.")
      |> close()
    else
      ctx
      |> delitem(rough, @rough_per_ore)
      |> give_item(ore, 1)
      |> speak("There you go. Thank you for using my service.")
      |> close()
    end
  end

  defp say_goodbye(ctx), do: ctx |> speak("If you need anything, just let me know.") |> close()

  defp speak(ctx, line), do: ctx |> mes("[Paul Spanner]") |> mes(line)
end
