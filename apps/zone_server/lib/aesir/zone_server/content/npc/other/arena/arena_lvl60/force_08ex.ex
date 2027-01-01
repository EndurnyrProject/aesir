defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force08ex do
  @moduledoc """
  Opens the boss room of the level 60 solo course.

  ## Behavior

  - The eighth room is a corridor without monsters, so it counts as cleared as soon as it
    starts.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_08ex", scope: :shared, unique_name: "force_08ex#60"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "arena#60::OnReset_08")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
