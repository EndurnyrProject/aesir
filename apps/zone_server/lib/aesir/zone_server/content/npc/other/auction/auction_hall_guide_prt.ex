defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.AuctionHallGuidePrt do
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
        map: "prontera",
        x: 218,
        y: 120,
        dir: 4,
        sprite: 117,
        name: "Auction Hall Guide",
        scope: :shared,
        unique_name: "Auction Hall Guide#prt"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FAuctionwarper

  @impl true
  def on_talk(ctx), do: FAuctionwarper.call(ctx, [2])
end
