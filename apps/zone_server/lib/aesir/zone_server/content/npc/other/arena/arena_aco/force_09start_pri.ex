defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force09startPri do
  @moduledoc """
  Stage 9 trigger for the Priest Arena track.

  ## Behavior

  - Announces the final encounter, then chooses a group of undead below base
    level 70, a Mimic at levels 70 to 79, Wrath Dead at levels 80 to 89, or
    Dark Illusion at level 90 and above.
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
        x: 99,
        y: 82,
        dir: 0,
        sprite: -1,
        name: "force_09start",
        scope: :shared,
        unique_name: "force_09start#pri",
        trigger: {1, 1}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx = donpcevent(ctx, "Trocco#aco2::On09_Start")

    level = base_level(ctx)

    event =
      cond do
        level < 70 -> "force_09mob#pri::OnOn4"
        level < 80 -> "force_09mob#pri::OnOn1"
        level < 90 -> "force_09mob#pri::OnOn2"
        true -> "force_09mob#pri::OnOn3"
      end

    ctx
    |> donpcevent(event)
    |> disablenpc("force_09start#pri")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
