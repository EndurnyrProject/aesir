defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force05startPri do
  @moduledoc """
  Stage 5 trigger for the Priest Arena track.

  ## Behavior

  - Starts the Gargoyle encounter, then adds Hydras below base level 70 or
    Penomenas at level 70 and above.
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
        x: 159,
        y: 174,
        dir: 0,
        sprite: -1,
        name: "force_05start",
        scope: :shared,
        unique_name: "force_05start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx = donpcevent(ctx, "force_05mob#pri::OnEnable")

    event =
      if base_level(ctx) < 70 do
        "force_05ex#pri::OnOn1"
      else
        "force_05ex#pri::OnOn2"
      end

    ctx
    |> donpcevent(event)
    |> disablenpc("force_05start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
