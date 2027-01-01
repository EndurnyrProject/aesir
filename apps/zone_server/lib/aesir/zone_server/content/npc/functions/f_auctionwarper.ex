defmodule Aesir.ZoneServer.Content.Npc.Functions.FAuctionwarper do
  @moduledoc """
  Shared invitation to the Auction Hall.

  ## Behavior

  - Each guide sends visitors to a different entrance after the dialogue closes.
  - Declining leaves the visitor in town.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Kisuka

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/auction.txt`
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx

  @doc "Prompts the visitor at the given guide and ends the calling script."
  @spec call(Ctx.t(), [term()]) :: no_return()
  def call(ctx, args) do
    {ctx, choice} =
      ctx
      |> mes("[Auction Hall Guide]")
      |> mes("Hello, would you")
      |> mes("like to enter the")
      |> mes("Auction Hall?")
      |> next()
      |> select(["Yes", "No"])

    ctx = if choice == 1, do: enter(ctx, List.first(args)), else: farewell(ctx)
    throw({:script_end, ctx})
  end

  defp enter(ctx, guide) do
    ctx = ctx |> mes("[Auction Hall Guide]") |> welcome(guide) |> close2()

    case guide do
      1 -> warp(ctx, "auction_01", 179, 53)
      2 -> warp(ctx, "auction_01", 21, 43)
      3 -> warp(ctx, "auction_02", 151, 23)
      4 -> warp(ctx, "auction_02", 43, 24)
      _ -> farewell(ctx)
    end
  end

  defp welcome(ctx, guide) when guide in [1, 4] do
    ctx
    |> mes("Great! Well then,")
    |> mes("I hope you have fun")
    |> mes("and enjoy the auction~")
  end

  defp welcome(ctx, _guide), do: mes(ctx, "Enjoy your auction.")

  defp farewell(ctx) do
    ctx
    |> mes("[Auction Hall Guide]")
    |> mes("Alright then,")
    |> mes("see you later.")
    |> mes("If you change your")
    |> mes("mind, please come")
    |> mes("and enjoy the auctions~")
    |> close()
  end
end
