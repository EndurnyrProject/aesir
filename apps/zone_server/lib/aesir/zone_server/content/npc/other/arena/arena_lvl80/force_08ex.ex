defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Force08ex do
  @moduledoc """
  Opens the boss room of the level 80 solo course.

  ## Behavior

  - The eighth room is a corridor without monsters, so it counts as cleared as soon as it
    starts.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl80.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_08ex", scope: :shared, unique_name: "force_08ex#80"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "arena#80::OnReset_08")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
