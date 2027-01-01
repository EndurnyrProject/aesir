defmodule Aesir.ZoneServer.Content.Npc.Other.Auction.InformationPost do
  @moduledoc """
  Marks the nearby Auction Hall guide.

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
      %{name: "Information Post", scope: :shared, unique_name: "AuctionSign", hidden_name: "dum"},
      %{
        map: "moc_ruins",
        x: 76,
        y: 176,
        dir: 6,
        sprite: 837,
        name: "Information Post",
        scope: :shared,
        unique_name: "Information Post#moc"
      },
      %{
        map: "prontera",
        x: 216,
        y: 120,
        dir: 4,
        sprite: 837,
        name: "Information Post",
        scope: :shared,
        unique_name: "Information Post#prt"
      },
      %{
        map: "yuno",
        x: 131,
        y: 116,
        dir: 0,
        sprite: 837,
        name: "Information Post",
        scope: :shared,
        unique_name: "Information Post#yuno"
      },
      %{
        map: "lighthalzen",
        x: 207,
        y: 169,
        dir: 6,
        sprite: 837,
        name: "Information Post",
        scope: :shared,
        unique_name: "Information Post#lhz"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx |> mes("[Information]") |> mes("Auction Warp Guide") |> close()
  end
end
