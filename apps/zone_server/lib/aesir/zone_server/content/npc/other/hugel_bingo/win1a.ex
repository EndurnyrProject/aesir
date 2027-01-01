defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.Win1a do
  @moduledoc """
  Starts the Bingo award ceremony.

  ## Behavior

  - Clears all number triggers and opens the five prize triggers.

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
        x: 79,
        y: 19,
        dir: 0,
        sprite: 139,
        name: "win1a",
        scope: :shared,
        unique_name: "win1a#bingo",
        trigger: {4, 4}
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnWin", ctx) do
    initnpctimer(ctx)
  end

  def on_event("OnTimer1000", ctx) do
    ctx
    |> donpcevent("1a#bingo::OnInit")
    |> enablenpc("win2a#bingo")
    |> enablenpc("win2b#bingo")
    |> enablenpc("win2c#bingo")
    |> enablenpc("win2d#bingo")
    |> enablenpc("win2e#bingo")
  end
end
