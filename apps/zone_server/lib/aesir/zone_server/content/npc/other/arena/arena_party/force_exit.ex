defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.ForceExit do
  @moduledoc """
  Releases the farewell crowd on the way out of the Party Arena stage.

  ## Behavior

  - Summons the crowd near the exit when a player walks out of the boss room, then turns
    itself off.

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
        x: 59,
        y: 178,
        dir: 0,
        sprite: -1,
        name: "force_exit",
        scope: :shared,
        unique_name: "force_exit#party",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx |> donpcevent("force_exitmob#party::OnEnable") |> disablenpc("force_exit#party")
  end
end
