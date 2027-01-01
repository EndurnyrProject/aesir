defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.End1a do
  @moduledoc """
  Directs players leaving a completed Bingo game.

  ## Behavior

  - Sends players on the relevant Hugel quest step to Eukran and everyone else to the lobby.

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
        name: "end1a",
        scope: :shared,
        unique_name: "end1a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "end1b",
        scope: :shared,
        unique_name: "end1b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "end1c",
        scope: :shared,
        unique_name: "end1c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "end1d",
        scope: :shared,
        unique_name: "end1d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "end1e",
        scope: :shared,
        unique_name: "end1e#bingo",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnInit", ctx)

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> disablenpc("end1a#bingo")
    |> disablenpc("end1b#bingo")
    |> disablenpc("end1c#bingo")
    |> disablenpc("end1d#bingo")
    |> disablenpc("end1e#bingo")
  end

  def on_event("OnTouch", ctx) do
    if get_char_var(ctx, :hg_ma1, 0) == 6 do
      warp(ctx, "que_bingo", 45, 186)
    else
      warp(ctx, "que_bingo", 40, 121)
    end
  end
end
