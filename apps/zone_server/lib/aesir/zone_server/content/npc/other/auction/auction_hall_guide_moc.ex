defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.AuctionHallGuideMoc do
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
        map: "moc_ruins",
        x: 78,
        y: 173,
        dir: 6,
        sprite: 98,
        name: "Auction Hall Guide",
        scope: :shared,
        unique_name: "Auction Hall Guide#moc"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FAuctionwarper

  @impl true
  def on_talk(ctx), do: FAuctionwarper.call(ctx, [1])
end
