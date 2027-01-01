defmodule Aesir.ZoneServer.Content.Npc.Functions.Phramain do
  @moduledoc """
  Sells Phracon and Emveretarcon for the metal merchants in town.

  ## Behavior

  - Turns the player away when they have no room for another item.
  - Sells up to 500 Phracon at 200 Zeny or Emveretarcon at 1000 Zeny each, and asks for the
    amount again when it is out of range. Entering 0 cancels the deal.
  - Refuses the sale when the player cannot pay for it or cannot carry it.
  - Explains that stronger equipment needs other metals.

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

  @capacity_probe [{1201, 1}]
  @phracon 1010
  @emveretarcon 1011
  @max_amount 500

  @doc """
  Callable rAthena global function `phramain(npc_name)`; throws `{:script_end, ctx}` once the
  conversation is over.
  """
  @spec call(Ctx.t(), [term()]) :: no_return()
  def call(ctx, args) do
    npc = "[#{Enum.at(args, 0, 0)}]"

    ctx =
      if checkweight(ctx, @capacity_probe) == 0,
        do: refuse_overloaded(ctx),
        else: offer_metals(ctx, npc)

    throw({:script_end, ctx})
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

  defp offer_metals(ctx, npc) do
    {ctx, choice} =
      ctx
      |> mes(npc)
      |> mes("I sell 2 kinds of Metal")
      |> mes("for tempering weaponry.")
      |> mes("I have ^007777Phracon^000000 for Level 1")
      |> mes("Weapons, and ^007777Emveretarcon^000000")
      |> mes("for Level 2 Weapons.")
      |> next()
      |> select(["Phracon - 200 Zeny", "Emveretarcon - 1000 Zeny", "Ask about other Metals"])

    case choice do
      1 -> take_order(ctx, npc, @phracon, 200)
      2 -> take_order(ctx, npc, @emveretarcon, 1000)
      3 -> explain_other_metals(ctx, npc)
    end
  end

  defp explain_other_metals(ctx, npc) do
    ctx
    |> mes(npc)
    |> mes("Other metals?")
    |> mes(
      "Well, you'll need special metals to upgrade higher level weapons, or any kind of armor. But you know, Oridecon and Elunium is really"
    )
    |> mes("hard to just find...")
    |> close()
  end

  defp take_order(ctx, npc, metal, price) do
    ctx
    |> mes(npc)
    |> mes("So how many do you wish to buy?")
    |> mes("If you don't want any, please enter the number, '0.'")
    |> next()
    |> ask_amount(npc, metal, price)
  end

  defp ask_amount(ctx, npc, metal, price) do
    {ctx, amount} = input(ctx, :int)

    cond do
      amount == 0 ->
        ctx
        |> mes(npc)
        |> mes("The deal has")
        |> mes("been cancelled.")
        |> close()

      amount < 0 or amount > @max_amount ->
        ctx
        |> mes(npc)
        |> mes("Alright, you can")
        |> mes("puchase up to 500.")
        |> mes("No more than that,")
        |> mes("got it? Good.")
        |> next()
        |> ask_amount(npc, metal, price)

      true ->
        sell(ctx, npc, metal, amount, amount * price)
    end
  end

  defp sell(ctx, npc, metal, amount, cost) do
    cond do
      zeny(ctx) < cost ->
        ctx
        |> mes(npc)
        |> mes("Err...")
        |> mes("You don't have")
        |> mes("enough Zeny to buy")
        |> mes("#{amount} of them.")
        |> close()

      checkweight(ctx, [{metal, amount}]) == 0 ->
        ctx
        |> mes(npc)
        |> mes("Hmm...")
        |> mes(
          "I can't give you anything if you don't have enough room in your inventory. Why don't you put your extra things in Kafra Storage and try again?"
        )
        |> close()

      true ->
        ctx
        |> give_item(metal, amount)
        |> pay_zeny(cost)
        |> mes(npc)
        |> mes("Here you are!")
        |> mes("Thank you for")
        |> mes("your patronage.")
        |> close()
    end
  end
end
