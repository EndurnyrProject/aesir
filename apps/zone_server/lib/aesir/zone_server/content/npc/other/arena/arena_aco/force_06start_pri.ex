defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force06startPri do
  @moduledoc """
  Stage 6 trigger for the Priest Arena track.

  ## Behavior

  - Spawns Permeters, then adds one Khalitzburg below base level 70, two at
    levels 70 to 79, or four at level 80 and above.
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
        x: 174,
        y: 130,
        dir: 0,
        sprite: -1,
        name: "force_06start",
        scope: :shared,
        unique_name: "force_06start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx = donpcevent(ctx, "force_06ex#pri::OnEnable")

    level = base_level(ctx)

    event =
      cond do
        level < 70 -> "force_06mob#pri::OnOn1"
        level < 80 -> "force_06mob#pri::OnOn2"
        true -> "force_06mob#pri::OnOn3"
      end

    ctx
    |> donpcevent(event)
    |> disablenpc("force_06start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
