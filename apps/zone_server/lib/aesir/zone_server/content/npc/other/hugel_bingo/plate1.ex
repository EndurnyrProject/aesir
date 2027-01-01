defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Plate1 do
  @moduledoc """
  Collects the numbers on each player’s Bingo plate.

  ## Behavior

  - Repeats an invalid square without discarding earlier choices.
  - Reports a completed plate to the game coordinator.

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
        y: 125,
        dir: 0,
        sprite: 139,
        name: "plate1",
        scope: :shared,
        unique_name: "plate1#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "plate2",
        scope: :shared,
        unique_name: "plate2#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "plate3",
        scope: :shared,
        unique_name: "plate3#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "plate4",
        scope: :shared,
        unique_name: "plate4#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "plate5",
        scope: :shared,
        unique_name: "plate5#bingo",
        trigger: {1, 1}
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncBingo

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx) do
    Enum.reduce(1..5, ctx, fn i, ctx -> disablenpc(ctx, "plate#{i}#bingo") end)
  end

  def on_event("OnTouch", ctx) do
    ctx |> set_temp_var(:bingo_case, 1) |> fill()
  end

  defp fill(ctx) do
    {ctx, complete} = FuncBingo.call(ctx, [get_temp_var(ctx, :bingo_case, 1)])
    ctx = set_temp_var(ctx, :bingo_fill, complete)

    if complete == 1 do
      ctx
      |> donpcevent("start#bingo::OnEnter")
      |> FuncBingo.display(get_temp_var(ctx, :bingoplate, []))
      |> close()
    else
      ctx
      |> mes("The numbers you have entered")
      |> mes("exceed the limit, or you have")
      |> mes("already entered these numbers.")
      |> mes("Please enter your numbers again.")
      |> next()
      |> fill()
    end
  end
end
