defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.AuctionHallGuideLhz do
  @moduledoc """
  Welcomes visitors to the Auction Hall.

  ## Behavior

  - Offers a free transfer to the local Auction Hall entrance.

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
      %{
        map: "lighthalzen",
        x: 205,
        y: 169,
        dir: 6,
        sprite: 833,
        name: "Auction Hall Guide",
        scope: :shared,
        unique_name: "Auction Hall Guide#lhz"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FAuctionwarper

  @impl true
  def on_talk(ctx), do: FAuctionwarper.call(ctx, [4])
end
