defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.BingoWaitingRoom do
  @moduledoc """
  Groups Bingo players at the arcade entrance.

  ## Behavior

  - Sends five players at a time to the game and charges each 1,000 zeny.
  - Pauses admission until the current round ends.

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
        x: 48,
        y: 84,
        dir: 5,
        sprite: 124,
        name: "Bingo Waiting Room",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    waitingroom(ctx, "Bingo Waiting Room - 5 People", 50, "Bingo Waiting Room::OnWarp", 5, 1000)
  end

  def on_event("OnWarp", ctx) do
    ctx
    |> warpwaitingpc("que_bingo", 46, 141)
    |> donpcevent("start#bingo::OnStart")
    |> enablenpc("plate1#bingo")
    |> enablenpc("plate2#bingo")
    |> enablenpc("plate3#bingo")
    |> enablenpc("plate4#bingo")
    |> enablenpc("plate5#bingo")
    |> disablewaitingroomevent()
  end

  def on_event("OnStart", ctx) do
    enablewaitingroomevent(ctx)
  end
end
