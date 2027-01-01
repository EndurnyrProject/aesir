defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl60.Force02start do
  @moduledoc """
  Room 2 startup for the level-60 solo Arena.

  ## Behavior

  - Starts the monster encounter for room 2.

  ## Credits

  - SinSloth (original script)
  - L0ne_W0lf (coordinate correction)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl60.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_02start", scope: :shared, unique_name: "force_02start#60"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "force_02mob#60::OnEnable")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
