defmodule Aesir.ZoneServer.Content.Npc.Merchants.NoviceExchange.MerchantAlde do
  @moduledoc """
  Merchant who exchanges common monster drops for Red Potions in Al De Baran.

  ## Behavior

  - Trades Red Potions for Worm Peelings, Feathers of Birds and Jellopies.
  - Turns away players who are carrying too much.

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

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "aldebaran",
        x: 152,
        y: 63,
        dir: 5,
        sprite: 85,
        name: "Merchant",
        scope: :shared,
        unique_name: "Merchant#alde"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FPotexchange

  @impl true
  def on_talk(ctx) do
    if max_weight(ctx) - weight(ctx) < 6301 or checkweight(ctx, [{1201, 1}]) == 0,
      do: refuse_overloaded(ctx),
      else: offer_exchange(ctx)
  end

  defp refuse_overloaded(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes("Haha!")
    |> mes("What are you, superhuman?")
    |> mes("You're carrying so much stuff!")
    |> mes("You better put some of that")
    |> mes("into Kafra Storage~")
    |> close()
  end

  defp offer_exchange(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Merchant]")
      |> mes("Good day!")
      |> mes("Have you collected any")
      |> mes("Worm Peelings or Feather of Birds?")
      |> mes("How about Jellopies? Oh yeah,")
      |> mes("I need those for something.")
      |> next()
      |> mes("[Merchant]")
      |> mes("Of course, I won't ask you")
      |> mes(
        "to give me that stuff for free. What about if I trade a Red Potion for 1 Worm Peeling, 7 Feather of Birds, or 10 Jellopies?"
      )
      |> next()
      |> select(["Sure!", "I think it's a rip-off!", "No, thanks."])

    case choice do
      1 -> choose_item(ctx)
      2 -> defend_price(ctx)
      3 -> accept_refusal(ctx)
      _ -> ctx
    end
  end

  defp choose_item(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Merchant]")
      |> mes("So which item do")
      |> mes("you want to bring me?")
      |> mes("Feathers of Birds?")
      |> mes("Worm Peelings?")
      |> mes("Or Jellopies?")
      |> next()
      |> select(["Worm Peelings", "Feathers of Birds", "Jellopies", "Cancel"])

    case choice do
      1 -> FPotexchange.call(ctx, [955, 1])
      2 -> FPotexchange.call(ctx, [916, 7])
      3 -> FPotexchange.call(ctx, [909, 10])
      4 -> ctx |> mes("[Merchant]") |> mes("Sure~") |> mes("No problem.") |> close()
      _ -> ctx
    end
  end

  defp defend_price(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes("A rip-off...?")
    |> mes("If you check the market value")
    |> mes("of the items being traded, I'm actually the one getting")
    |> mes("ripped off here.")
    |> close()
  end

  defp accept_refusal(ctx) do
    ctx
    |> mes("[Merchant]")
    |> mes("Alright,")
    |> mes("no problem.")
    |> mes("But come back to me")
    |> mes("if you change your mind.")
    |> close()
  end
end
