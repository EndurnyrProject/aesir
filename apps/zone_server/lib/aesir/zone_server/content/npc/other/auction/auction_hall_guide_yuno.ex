defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.AuctionHallGuideYuno do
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
        map: "yuno",
        x: 129,
        y: 116,
        dir: 0,
        sprite: 90,
        name: "Auction Hall Guide",
        scope: :shared,
        unique_name: "Auction Hall Guide#yuno"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FAuctionwarper

  @impl true
  def on_talk(ctx), do: FAuctionwarper.call(ctx, [3])
end
