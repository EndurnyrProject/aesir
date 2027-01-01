defmodule Aesir.ZoneServer.Content.Npc.Merchants.CoinExchange.Merchant132 do
  @moduledoc """
  The Manuk and Splendide merchants, who trade local coins for consumables.

  ## Behavior

  - Speaks an unintelligible language unless the player wears the Ring of the Ancient Wise King
    and has finished its Episode 13.2 quest.
  - Sells 3 of the chosen item for one Manuk or Splendide Coin.
  - Opens a book that describes the items.

  ## Credits

  - Original from rAthena, authors and contributors:
    - rAthena Dev Team
    - Gepard
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{name: "", scope: :shared, unique_name: "merchant_13_2"},
      %{
        map: "man_in01",
        x: 286,
        y: 16,
        dir: 1,
        sprite: 454,
        name: "Merchant of Manuk",
        scope: :shared
      },
      %{
        map: "spl_in01",
        x: 110,
        y: 326,
        dir: 5,
        sprite: 439,
        name: "Merchant of Splendide",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @wise_king_ring 2782

  @impl true
  def on_talk(ctx) do
    merchant = strnpcinfo(ctx, 1)
    ctx = mes(ctx, "[#{merchant}]")

    cond do
      is_equipped(ctx, @wise_king_ring) == 0 or get_char_var(ctx, :ep13_2_rhea, 0) != 100 ->
        ctx |> speak_native(merchant) |> close()

      checkweight(ctx, [{1201, 1}]) == 0 ->
        ctx
        |> mes("It looks like you're carrying too many things.")
        |> mes("Why not put some of your items in storage and come back?")
        |> close()

      true ->
        show_wares(ctx, merchant, stock(merchant))
    end
  end

  defp speak_native(ctx, "Merchant of Manuk"),
    do: ctx |> mes("Rtt od d") |> mes("Qwo hd is d irr")

  defp speak_native(ctx, _splendide), do: ctx |> mes("BurWehAla") |> mes("tasnarAndu Ie Ru")

  defp stock("Merchant of Manuk") do
    %{
      book: 11_019,
      coin: 6080,
      items: [12_342, 12_343, 12_348],
      labels: ["Manuk's Opportunity", "Manuk's Courage", "Manuk's Faith", "Cancel"]
    }
  end

  defp stock(_splendide) do
    %{
      book: 11_018,
      coin: 6081,
      items: [12_344, 12_345, 12_349],
      labels: [
        "Buy Pinguicula's Fruit Jam",
        "Buy Luciola's Honey Jam",
        "Buy Cornus' Tears",
        "Do nothing"
      ]
    }
  end

  defp show_wares(ctx, merchant, stock) do
    {ctx, choice} =
      ctx
      |> mes("Hello.")
      |> mes("What are you looking for?")
      |> next()
      |> select(["View item description" | stock.labels])

    ctx = mes(ctx, "[#{merchant}]")

    case choice do
      1 ->
        ctx
        |> mes("Here are the item descriptions.")
        |> close2()
        |> readbook(stock.book, 1)

      choice when choice in 2..4 ->
        offer_trade(ctx, merchant, Enum.at(stock.items, choice - 2), stock.coin)

      _ ->
        say_farewell(ctx)
    end
  end

  defp offer_trade(ctx, merchant, item, coin) do
    {ctx, choice} =
      ctx
      |> mes("I can sell you 3 #{Rathena.getitemname(item)} for ^3131FF1 coin^000000.")
      |> next()
      |> select(["Purchase", "Do not purchase"])

    case choice do
      1 -> ctx |> mes("[#{merchant}]") |> trade_coin(item, coin)
      2 -> ctx |> mes("[#{merchant}]") |> say_farewell()
      _ -> ctx
    end
  end

  defp trade_coin(ctx, item, coin) do
    if count_item(ctx, coin) == 0 do
      ctx
      |> mes("You don't have enough coins.")
      |> close()
    else
      ctx
      |> mes("Thank you for coming.")
      |> delitem(coin, 1)
      |> give_item(item, 3)
      |> close()
    end
  end

  defp say_farewell(ctx) do
    ctx
    |> mes("Come again if you change your mind.")
    |> close()
  end
end
