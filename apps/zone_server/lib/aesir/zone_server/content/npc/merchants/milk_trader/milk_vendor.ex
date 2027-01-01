defmodule Aesir.ZoneServer.Content.Npc.Merchants.MilkTrader.MilkVendor do
  @moduledoc """
  Exchanges Empty Bottles for Milk in Prontera.

  ## Behavior

  - Trades every Empty Bottle the player carries, each with 15 zeny, for one Milk.
  - Refuses players without bottles, without enough zeny for all of them, or without room for the
    milk.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Lupus

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Restored the zeny check: the script compares `Zeny` with `.@Total_cost`, the same
    case-insensitive variable as `.@total_cost`, but the transpiler read it as a separate unset one
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "prontera", x: 73, y: 140, dir: 0, sprite: 86, name: "Milk Vendor", scope: :shared}
    ]

  @empty_bottle 713
  @milk 519
  @milk_price 15
  @milk_weight 50

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0, do: refuse_overloaded(ctx), else: offer_milk(ctx)
  end

  defp refuse_overloaded(ctx) do
    ctx
    |> mes("^3355FFJust a minute!")
    |> mes("I can't offer any of my")
    |> mes("services to you because")
    |> mes("you're carrying too much")
    |> mes("stuff. Put your extra items in")
    |> mes("Kafra Storage and come again~")
    |> close()
  end

  defp offer_milk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Milk Vendor]")
      |> mes("Hey, hey...")
      |> mes("If you bring me")
      |> mes("1 Empty Bottle and")
      |> mes("15 Zeny, I'll exchange")
      |> mes("them for 1 Milk. How")
      |> mes("does that sound?")
      |> next()
      |> select(["Exchange all empty bottles.", "Cancel"])

    if choice == 1, do: exchange_bottles(ctx), else: close(ctx)
  end

  defp exchange_bottles(ctx) do
    bottles = count_item(ctx, @empty_bottle)
    total_cost = bottles * @milk_price

    cond do
      bottles <= 0 ->
        refuse_without_bottles(ctx)

      zeny(ctx) < total_cost ->
        refuse_without_zeny(ctx, total_cost)

      max_weight(ctx) - weight(ctx) < bottles * @milk_weight ->
        refuse_without_room(ctx)

      true ->
        ctx
        |> pay_zeny(total_cost)
        |> delitem(@empty_bottle, bottles)
        |> give_item(@milk, bottles)
        |> close()
    end
  end

  defp refuse_without_bottles(ctx) do
    ctx
    |> mes("[Milk Vendor]")
    |> mes("Hey...")
    |> mes("You don't have")
    |> mes("any Empty Bottles.")
    |> mes("I can't really give you")
    |> mes("this milk any other")
    |> mes("way, you know...")
    |> close()
  end

  defp refuse_without_zeny(ctx, total_cost) do
    ctx
    |> mes("[Milk Vendor]")
    |> mes("Oh, whoa~!")
    |> mes("You don't have enough")
    |> mes("zeny to exchange all")
    |> mes("these Empty Bottles for")
    |> mes("Milk. You need to have")
    |> mes("at least #{total_cost} zeny.")
    |> close()
  end

  defp refuse_without_room(ctx) do
    ctx
    |> mes("[Milk Vendor]")
    |> mes("Hmm...")
    |> mes("Would you make")
    |> mes("a little more room")
    |> mes("in your inventory")
    |> mes("before I give you")
    |> mes("all of this milk?")
    |> close()
  end
end
