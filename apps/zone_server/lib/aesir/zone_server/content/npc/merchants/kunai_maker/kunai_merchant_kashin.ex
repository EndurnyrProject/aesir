defmodule Aesir.ZoneServer.Content.Npc.Merchants.KunaiMaker.KunaiMerchantKashin do
  @moduledoc """
  Kashin, distributor of elemental kunai for Ninjas.

  ## Behavior

  - Trades shurikens and elemental stones for sets of 10 elemental kunai with the Ninja class line.
  - Asks everyone else to spread the word.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team
    - erKURITA
    - Playtester
    - ultramage
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "que_ng",
        x: 72,
        y: 29,
        dir: 3,
        sprite: 83,
        name: "Kunai Merchant Kashin",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.KunaiTrade

  @impl true
  def on_talk(ctx) do
    if base_class(ctx) == :ninja, do: offer_kunai(ctx), else: introduce(ctx)
  end

  defp offer_kunai(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kashin]")
      |> mes("I am Kashin, distributor")
      |> mes("of Kunai for Ninjas. Take")
      |> mes("a look around and let me")
      |> mes("know if you're interested")
      |> mes("in any of my wares.")
      |> next()
      |> select([
        "10 Fell Poison Kunai",
        "10 Icicle Kunai",
        "10 High Wind Kunai",
        "10 Black Earth Kunai",
        "10 Heat Wave Kunai",
        "Cancel"
      ])

    case choice do
      1 -> KunaiTrade.call(ctx, [13250, 20, 7524, 1, 13259])
      2 -> KunaiTrade.call(ctx, [13251, 8, 7522, 2, 13255])
      3 -> KunaiTrade.call(ctx, [13252, 4, 7523, 2, 13257])
      4 -> KunaiTrade.call(ctx, [13253, 2, 7524, 1, 13256])
      5 -> KunaiTrade.call(ctx, [13254, 1, 7521, 2, 13258])
      6 -> farewell(ctx)
      _ -> ctx
    end
  end

  defp farewell(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("Well then, thank you")
    |> mes("for visiting my shop.")
    |> mes("Please come to me when")
    |> mes("you need to buy some")
    |> mes("Kunais. Goodbye for now~")
    |> close()
  end

  defp introduce(ctx) do
    ctx
    |> mes("[Kashin]")
    |> mes("I am Kashin, distributor")
    |> mes("of Kunai for Ninjas. If you")
    |> mes("have any friends that are")
    |> mes("Ninjas, then you might")
    |> mes("want to tell them about me.")
    |> close()
  end
end
