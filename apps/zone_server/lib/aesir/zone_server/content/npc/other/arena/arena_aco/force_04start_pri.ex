defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force04startPri do
  @moduledoc """
  Stage 4 trigger for the Priest Arena track.

  ## Behavior

  - Starts an undead encounter with additional enemies at base level 90 and above.
  - Disables the trigger after activation.

  ## Credits

  - Original from rAthena, authors and contributors:
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "force_5-1",
        x: 69,
        y: 174,
        dir: 0,
        sprite: -1,
        name: "force_04start",
        scope: :shared,
        unique_name: "force_04start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    event =
      if base_level(ctx) < 90 do
        "force_04mob#pri::OnOn1"
      else
        "force_04mob#pri::OnOn2"
      end

    ctx
    |> donpcevent(event)
    |> disablenpc("force_04start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
