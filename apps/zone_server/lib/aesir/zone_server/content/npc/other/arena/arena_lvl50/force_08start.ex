defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force08start do
  @moduledoc """
  Handoff from room 8 in the level-50 solo Arena.

  ## Behavior

  - Triggers the room 8 reset, which prepares the final encounter and opens its entrance.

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
    spawn: [%{name: "force_08start", scope: :shared, unique_name: "force_08start#50"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "force_08ex#50::OnEnable")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
