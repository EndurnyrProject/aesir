defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Ponox do
  @moduledoc """
  Ponox, who runs the waiting room of the Party Arena stage.

  ## Behavior

  - Opens a chat room for players of base level 10 and above.
  - Moves five waiting players to the staging room, shows the Helper and starts the
    staging time limit.
  - Holds the queue until the current party is done.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "arena_room", x: 162, y: 88, dir: 3, sprite: 124, name: "Ponox", scope: :shared}
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> waitingroom("Party Mode - 5 Member Parties", 11, "Ponox::OnStartArena", 5, 0, 10)
    |> enablewaitingroomevent()
  end

  def on_event("OnStartArena", ctx) do
    ctx
    |> donpcevent("toarena#party::OnInit")
    |> donpcevent("toout#party::OnInit")
    |> warpwaitingpc("prt_are_in", 73, 78)
    |> donpcevent("toout#party::OnTimer")
    |> donpcevent("Helper#party::OnEnter")
    |> disablewaitingroomevent()
  end

  def on_event("OnStart", ctx), do: enablewaitingroomevent(ctx)
end
