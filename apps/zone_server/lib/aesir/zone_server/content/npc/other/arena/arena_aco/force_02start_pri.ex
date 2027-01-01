defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force02startPri do
  @moduledoc """
  Stage 2 trigger for the Priest Arena track.

  ## Behavior

  - Starts an Orc Skeleton encounter below base level 70, or a Ghoul encounter
    at level 70 and above.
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
        x: 25,
        y: 69,
        dir: 0,
        sprite: -1,
        name: "force_02start",
        scope: :shared,
        unique_name: "force_02start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    event =
      if base_level(ctx) < 70 do
        "force_02mob#pri::OnOn1"
      else
        "force_02mob#pri::OnOn2"
      end

    ctx
    |> donpcevent(event)
    |> disablenpc("force_02start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
