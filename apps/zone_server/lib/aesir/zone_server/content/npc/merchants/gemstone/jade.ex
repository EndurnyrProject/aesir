defmodule Aesir.ZoneServer.Content.Npc.Merchants.Gemstone.Jade do
  @moduledoc """
  Jade, who changes two gemstones of one color into one of another.

  ## Behavior

  - Turns away players who cannot carry anything else.
  - Changes Blue Gemstones into Red, Red into Yellow and Yellow into Blue.
  - Trades every pair the player holds, or a chosen amount of up to 100.

  ## Credits

  - Original from rAthena, authors and contributors:
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon",
        x: 173,
        y: 238,
        dir: 5,
        sprite: 754,
        name: "Jade",
        scope: :shared,
        unique_name: "Jade#pay"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @yellow_gemstone 715
  @red_gemstone 716
  @blue_gemstone 717

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes(
        "^3355FFWait a second! Right now, you're carrying too many items with you. Please come back after putting some of your things into Kafra Storage.^000000"
      )
      |> close()
    else
      ask_color(ctx)
    end
  end

  defp ask_color(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Jade]")
      |> mes("Bring me two")
      |> mes("Gemstones of the")
      |> mes("same color, and I will")
      |> mes("change them to Gemstones")
      |> mes("of a different color.")
      |> next()
      |> select([
        "Blue Gemstones into Red ones!",
        "Red Gemstones into Yellow ones!",
        "Yellow Gemstones into Blue ones!"
      ])

    case choice do
      1 -> offer_trade(ctx, @blue_gemstone, @red_gemstone)
      2 -> offer_trade(ctx, @red_gemstone, @yellow_gemstone)
      3 -> offer_trade(ctx, @yellow_gemstone, @blue_gemstone)
      _ -> ctx
    end
  end

  defp offer_trade(ctx, offered, wanted) do
    case div(count_item(ctx, offered), 2) do
      pairs when pairs < 1 ->
        ctx
        |> mes("[Jade]")
        |> mes("Hah...!")
        |> mes("You're kidding me, right?")
        |> mes("I can't provide you with this")
        |> mes("service if you don't")
        |> mes("give me at least")
        |> mes("2 #{Rathena.getitemname(offered)}s!")
        |> close()

      pairs ->
        ask_amount(ctx, offered, wanted, pairs)
    end
  end

  defp ask_amount(ctx, offered, wanted, pairs) do
    {ctx, choice} =
      ctx
      |> mes("[Jade]")
      |> mes("I believe I can create")
      |> mes("a total of #{pairs} #{Rathena.getitemname(wanted)}s")
      |> mes("using the #{Rathena.getitemname(offered)}s")
      |> mes("that you currently have.")
      |> mes("What do you want to do?")
      |> next()
      |> select(["Give me as many as you can.", "I want to set the amount.", "I quit."])

    case choice do
      1 ->
        trade_gemstones(ctx, offered, wanted, pairs)

      2 ->
        ctx
        |> mes("[Jade]")
        |> mes("So how many")
        |> mes("do you want?")
        |> mes("The maximum number")
        |> mes("that you can enter is 100.")
        |> next()
        |> read_amount(offered, wanted, pairs)

      3 ->
        ctx
        |> mes("[Jade]")
        |> mes("Sure, no problem.")
        |> mes("Come back any time.")
        |> close()

      _ ->
        ctx
    end
  end

  defp read_amount(ctx, offered, wanted, pairs) do
    {ctx, entered} = input(ctx, :int)
    {_, amount} = Rathena.input_int(entered, 0, 101)

    cond do
      amount == 0 ->
        ctx
        |> mes("[Jade]")
        |> mes("None at all?")
        |> mes("I guess you")
        |> mes("changed your mind...")
        |> close()

      amount > 100 ->
        ctx
        |> mes("[Jade]")
        |> mes("Errm...")
        |> mes("I asked you to enter")
        |> mes("an amount no greater")
        |> mes("than 100, remember...?")
        |> next()
        |> read_amount(offered, wanted, pairs)

      amount > pairs ->
        ctx
        |> mes("[Jade]")
        |> mes("Errm...")
        |> mes("You don't have that")
        |> mes("many gems to trade...")
        |> next()
        |> read_amount(offered, wanted, pairs)

      true ->
        trade_gemstones(ctx, offered, wanted, amount)
    end
  end

  defp trade_gemstones(ctx, offered, wanted, amount) do
    ctx
    |> delitem(offered, amount * 2)
    |> give_item(wanted, amount)
    |> mes("[Jade]")
    |> mes("There you go.")
    |> mes("Feel free to come")
    |> mes("back any time.")
    |> mes("Hm, what's that look for?")
    |> mes("Is there something on my face?")
    |> close()
  end
end
