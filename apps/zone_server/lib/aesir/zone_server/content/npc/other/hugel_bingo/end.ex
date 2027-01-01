defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.End do
  @moduledoc """
  Closes the Bingo room after a win.

  ## Behavior

  - Opens the exits, returns remaining participants to the lobby and restarts admission.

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
        x: 89,
        y: 59,
        dir: 0,
        sprite: 139,
        name: "end",
        scope: :shared,
        unique_name: "end#bingo",
        trigger: {4, 4}
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnEnd", ctx) do
    initnpctimer(ctx)
  end

  def on_event("OnTimer1000", ctx) do
    ctx
    |> enablenpc("end1a#bingo")
    |> enablenpc("end1b#bingo")
    |> enablenpc("end1c#bingo")
    |> enablenpc("end1d#bingo")
    |> enablenpc("end1e#bingo")
  end

  def on_event("OnTimer5000", ctx) do
    ctx
    |> disablenpc("end1a#bingo")
    |> disablenpc("end1b#bingo")
    |> disablenpc("end1c#bingo")
    |> disablenpc("end1d#bingo")
    |> disablenpc("end1e#bingo")
    |> areawarp("que_bingo", 44, 115, 54, 126, "que_bingo", 40, 121)
    |> set_server_temp_var("hu_bingoa", 0)
    |> donpcevent("Bingo Waiting Room::OnStart")
  end
end
