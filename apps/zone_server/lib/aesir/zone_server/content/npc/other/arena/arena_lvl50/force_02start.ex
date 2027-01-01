defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl50.Force02start do
  @moduledoc """
  Room 2 startup for the level-50 solo Arena.

  ## Behavior

  - Summons the room 2 monsters directly.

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
    spawn: [%{name: "force_02start", scope: :shared, unique_name: "force_02start#50"}]

  @impl true
  def on_event("OnEnable", ctx), do: donpcevent(ctx, "force_02mob#50::OnSummonMob2")

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
