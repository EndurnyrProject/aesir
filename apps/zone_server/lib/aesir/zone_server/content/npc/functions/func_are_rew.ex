defmodule Aesir.ZoneServer.Content.Npc.Functions.FuncAreRew do
  @moduledoc """
  Exchanges Arena points for bundles of the consumable selected at Givu's counter.

  ## Behavior

  - Accepts up to 1,500 bundles. Zero cancels the exchange.
  - Checks the full price, deducts the points and gives the items before closing the dialog.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  """

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Rathena

  @doc "Exchanges bundles at the given unit price and ends the calling dialog."
  @spec call(Ctx.t(), [integer()]) :: no_return()
  def call(ctx, args), do: scoped_call(ctx, args, &exchange/2)

  defp exchange(ctx, [item, amount, price]) do
    name = Rathena.getitemname(item)

    {ctx, bundles} =
      ctx
      |> mes("[Givu]")
      |> mes("Would you like to exchange your arena points with #{name}?")
      |> mes("You can exchange ^3131FF#{price} arena points with #{amount} #{name}^000000.")
      |> mes(
        "If you wish to cancel, please enter 0. If you don't, please enter how many ^3131FFtimes^000000 of arena points you wish to spend."
      )
      |> next()
      |> input(:int)

    cost = bundles * price

    ctx =
      cond do
        bundles <= 0 ->
          ctx |> mes("[Givu]") |> mes("You have canceled your request.")

        bundles > 1500 ->
          ctx |> mes("[Givu]") |> mes("You have exceeded the maximum capacity.")

        get_char_var(ctx, :arena_point, 0) < cost ->
          ctx
          |> mes("[Givu]")
          |> mes("You do not have enough arena points.")
          |> mes("Please check the total amount of arena points you have.")

        true ->
          ctx
          |> set_char_var(:arena_point, get_char_var(ctx, :arena_point, 0) - cost)
          |> give_item(item, bundles * amount)
          |> mes("[Givu]")
          |> mes("Thank you, please come again.")
      end

    throw({:script_end, close(ctx)})
  end
end
