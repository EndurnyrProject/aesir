defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force06start do
  @moduledoc """
  Room 6 startup for the level-50 solo Arena.

  ## Behavior

  - Starts the monster encounter for room 6.

  ## Credits

  - SinSloth (original script)
  - Samuray22 (effect constants)
  - Euphy (label standardization and script updates)

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_lvl50.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "force_06start", scope: :shared, unique_name: "force_06start#50"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "force_06mob#50::OnEnable")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
