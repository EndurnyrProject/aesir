defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Go3 do
  @moduledoc """
  Seats players at the five Bingo plates.

  ## Behavior

  - Cycles through the seats in order, wrapping back to the first after the fifth.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "que_bingo",
        x: 49,
        y: 136,
        dir: 0,
        sprite: 45,
        name: "go3",
        scope: :shared,
        unique_name: "go3#bingo",
        trigger: {1, 1}
      }
    ]

  @seats [{49, 125}, {53, 121}, {51, 116}, {46, 116}, {45, 121}]

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    seat = get_server_temp_var(ctx, "hu_bingob", 0)
    {x, y} = Enum.fetch!(@seats, seat)

    ctx
    |> warp("que_bingo", x, y)
    |> set_server_temp_var("hu_bingob", rem(seat + 1, 5))
  end
end
