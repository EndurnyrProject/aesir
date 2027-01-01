defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.AuctionBroker do
  @moduledoc """
  Greets visitors to the Auction Hall.

  ## Behavior

  - Visitors who ask to see the goods receive a private notice that auctions are disabled.
  - Declining ends the conversation without the notice.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Kisuka

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/auction.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{name: "Auction Broker", scope: :shared, unique_name: "AuctionBroker", hidden_name: "dum"},
      %{
        map: "auction_01",
        x: 182,
        y: 68,
        dir: 6,
        sprite: 98,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#moc1"
      },
      %{
        map: "auction_01",
        x: 182,
        y: 75,
        dir: 0,
        sprite: 99,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#moc2"
      },
      %{
        map: "auction_01",
        x: 177,
        y: 75,
        dir: 2,
        sprite: 98,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#moc3"
      },
      %{
        map: "auction_01",
        x: 177,
        y: 68,
        dir: 4,
        sprite: 99,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#moc4"
      },
      %{
        map: "auction_01",
        x: 21,
        y: 74,
        dir: 4,
        sprite: 117,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#prt1"
      },
      %{
        map: "auction_01",
        x: 27,
        y: 78,
        dir: 4,
        sprite: 116,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#prt2"
      },
      %{
        map: "auction_01",
        x: 16,
        y: 78,
        dir: 4,
        sprite: 115,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#prt3"
      },
      %{
        map: "auction_02",
        x: 158,
        y: 47,
        dir: 6,
        sprite: 90,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#yuno1"
      },
      %{
        map: "auction_02",
        x: 145,
        y: 47,
        dir: 2,
        sprite: 90,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#yuno2"
      },
      %{
        map: "auction_02",
        x: 151,
        y: 54,
        dir: 0,
        sprite: 90,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#yuno3"
      },
      %{
        map: "auction_02",
        x: 152,
        y: 41,
        dir: 4,
        sprite: 90,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#yuno4"
      },
      %{
        map: "auction_02",
        x: 57,
        y: 46,
        dir: 2,
        sprite: 874,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#lhz1"
      },
      %{
        map: "auction_02",
        x: 31,
        y: 46,
        dir: 6,
        sprite: 874,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#lhz2"
      },
      %{
        map: "auction_02",
        x: 43,
        y: 65,
        dir: 4,
        sprite: 833,
        name: "Auction Broker",
        scope: :shared,
        unique_name: "Auction Broker#lhz3"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Auction Broker]")
      |> mes("Welcome to the Auction Hall.")
      |> mes("Would you like to view the goods?")
      |> next()
      |> select(["Yes", "No"])

    ctx = mes(ctx, "[Auction Broker]")

    if choice == 1 do
      ctx
      |> mes("Very well.")
      |> mes("Please take")
      |> mes("a look, and see")
      |> mes("What's being offered~")
      |> dispbottom("Auction System is disabled.", 0xFF0000)
      |> close()
    else
      ctx
      |> mes("Very well, then.")
      |> mes("If you change your")
      |> mes("mind, then please")
      |> mes("come and check")
      |> mes("out the auctions~")
      |> close()
    end
  end
end
