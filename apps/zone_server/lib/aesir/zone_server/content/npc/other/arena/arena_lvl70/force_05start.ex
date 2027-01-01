defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl70.Force05start do
  @moduledoc """
  Room 5 startup for the level-70 solo Arena.

  ## Behavior

  - Starts the monster encounter for room 5.

  ## Credits

  - SinSloth (original script)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl70.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_05start", scope: :shared, unique_name: "force_05start#70"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "force_05mob#70::OnEnable")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
