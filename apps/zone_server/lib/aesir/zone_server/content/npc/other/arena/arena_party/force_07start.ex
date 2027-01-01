defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force07start do
  @moduledoc """
  Starts the seventh room of the Party Arena stage.

  ## Behavior

  - Summons the room's monsters when a player walks in, then turns itself off.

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
      %{
        map: "force_1-2",
        x: 92,
        y: 124,
        dir: 0,
        sprite: -1,
        name: "force_07start",
        scope: :shared,
        unique_name: "force_07start#party",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> donpcevent("force_07mob#party::OnEnable") |> disablenpc("force_07start#party")
  end
end
