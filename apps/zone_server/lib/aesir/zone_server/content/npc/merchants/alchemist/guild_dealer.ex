defmodule Aesir.ZoneServer.Content.Npc.Merchants.Alchemist.GuildDealer do
  @moduledoc """
  Gever Al Sharp, the Alchemist Union dealer of Medicine Bowls and production manuals.

  ## Behavior

  - Turns away players who cannot carry anything else.
  - Sells up to 2,000 Medicine Bowls at once for 8 zeny each, after checking zeny and weight.
  - Sells production manuals for 100,000 zeny, or 240,000 zeny for the Condensed Potion one.

  ## Credits

  - Original from rAthena, authors and contributors:
    - rAthena Dev Team
    - MasterOfMuppets
    - Reddozen
    - Lupus
    - SinSloth
    - L0ne_W0lf
    - Masao
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alde_alche",
        x: 24,
        y: 188,
        dir: 3,
        sprite: 740,
        name: "Guild Dealer",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @medicine_bowl 7134
  @bowl_price 8
  @bowl_weight 10

  @manuals [
    {"Potion Creation Guide", 7144, 100_000},
    {"Alcohol Creation Guide", 7127, 100_000},
    {"Bottle Grenade Creation Guide", 7128, 100_000},
    {"Acid Bottle Creation Guide", 7129, 100_000},
    {"Plant Bottle Creation Guide", 7130, 100_000},
    {"Marine Sphere Bottle Creation Guide", 7131, 100_000},
    {"Glistening Coat Creation Guide", 7132, 100_000},
    {"Condensed Potion Creation Guide", 7133, 240_000}
  ]

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("- Wait a minute! -")
      |> mes("- Currently you are carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please come back again -")
      |> mes("- after you store some items into kafra storage. -")
      |> close()
    else
      offer_services(ctx)
    end
  end

  defp offer_services(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("Welcome to the")
      |> mes("Alchemist Union.")
      |> mes("How can I assist you today?")
      |> next()
      |> select(["Purchase materials.", "Purchase a production manual.", "Quit."])

    case choice do
      1 ->
        offer_materials(ctx)

      2 ->
        offer_manuals(ctx)

      3 ->
        ctx
        |> mes("[Gever Al Sharp]")
        |> mes("Alright then,")
        |> mes("have a good day.")
        |> close()

      _ ->
        ctx
    end
  end

  defp offer_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("What would you like?")
      |> next()
      |> select(["Medicine Bowl - 8 Zeny", "Cancel."])

    if choice == 1 do
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("How many do you want?")
      |> mes("Enter '0' if you want to quit.")
      |> next()
      |> ask_bowl_quantity()
    else
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("Well then,")
      |> mes("come again when")
      |> mes("you need to purchase")
      |> mes("materials related to")
      |> mes("Alchemy, alright?")
      |> close()
    end
  end

  defp ask_bowl_quantity(ctx) do
    {ctx, entered} = input(ctx, :int)
    {_, quantity} = Rathena.input_int(entered, 0, 2001)

    cond do
      quantity == 0 ->
        ctx
        |> mes("[Gever Al Sharp]")
        |> mes("The deal was cancelled.")
        |> mes("Come again next time.")
        |> close()

      quantity > 2000 ->
        ctx
        |> mes("[Gever Al Sharp]")
        |> mes("The number must")
        |> mes("be less than 2000.")
        |> next()
        |> ask_bowl_quantity()

      true ->
        sell_bowls(ctx, quantity)
    end
  end

  defp sell_bowls(ctx, quantity) do
    cost = quantity * @bowl_price

    cond do
      zeny(ctx) < cost ->
        refuse_without_zeny(ctx)

      max_weight(ctx) - weight(ctx) < quantity * @bowl_weight ->
        ctx
        |> mes("[Gever Al Sharp]")
        |> mes("It doesn't seem like")
        |> mes("you can carry everything.")
        |> mes("Please check the space")
        |> mes("in your inventory.")
        |> close()

      true ->
        ctx
        |> pay_zeny(cost)
        |> give_item(@medicine_bowl, quantity)
        |> mes("[Gever Al Sharp]")
        |> mes("Thank you.")
        |> mes("Come again.")
        |> close()
    end
  end

  defp offer_manuals(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("What do you need?")
      |> mes(
        "Manuals are generally 100,000 zeny. But there are a couple of special manuals that will cost more."
      )
      |> next()
      |> select(Enum.map(@manuals, &elem(&1, 0)) ++ ["Cancel Deal."])

    case choice do
      choice when choice in 1..8 ->
        {_label, manual, price} = Enum.at(@manuals, choice - 1)
        sell_manual(ctx, manual, price)

      9 ->
        ctx
        |> mes("[Gever Al Sharp]")
        |> mes("Well then...")
        |> mes("Come back if you")
        |> mes("ever need to buy")
        |> mes("a production manual.")
        |> close()

      _ ->
        ctx
    end
  end

  defp sell_manual(ctx, manual, price) do
    if zeny(ctx) < price, do: refuse_without_zeny(ctx), else: confirm_manual(ctx, manual, price)
  end

  defp confirm_manual(ctx, manual, price) do
    {ctx, choice} =
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("#{Rathena.getitemname(manual)}?")
      |> mes("That'll be #{price} zeny.")
      |> next()
      |> select(["Purchase.", "Quit."])

    if choice == 1 do
      ctx
      |> pay_zeny(price)
      |> give_item(manual, 1)
      |> mes("[Gever Al Sharp]")
      |> mes("Thank you for")
      |> mes("your patronage.")
      |> close()
    else
      ctx
      |> mes("[Gever Al Sharp]")
      |> mes("Come again")
      |> mes("next time.")
      |> close()
    end
  end

  defp refuse_without_zeny(ctx) do
    ctx
    |> mes("[Gever Al Sharp]")
    |> mes("You don't")
    |> mes("have enough zeny.")
    |> mes("Check how much zeny")
    |> mes("you have first.")
    |> close()
  end
end
