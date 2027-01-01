defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaLvl80.Cast do
  @moduledoc """
  Announces on the level 80 Izlude Arena stage that the arena reopens.

  ## Behavior

  - Reports a failed run, a reward room timeout, or a winner who has collected the reward.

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
    spawn: [%{name: "cast", scope: :shared, unique_name: "cast#80"}]

  @impl true
  def on_talk(ctx), do: on_event("OnTimeOver1", ctx)

  @impl true
  def on_event("OnTimeOver1", ctx),
    do: announce_stage(ctx, "Arena will be reactivated due to an error occurred during battle.")

  def on_event("OnTimeOver2", ctx) do
    announce_stage(ctx, "Arena will be activated due to an error occurred in the waiting room.")
  end

  def on_event("OnNomal1", ctx), do: announce_stage(ctx, "Arena will be reactivated.")
  def on_event("OnNomal2", ctx), do: announce_stage(ctx, "Arena will be reactivated.")

  defp announce_stage(ctx, text), do: mapannounce(ctx, "force_4-1", text, 0, 0xFFCE00)
end
