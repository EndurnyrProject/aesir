defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Cast do
  @moduledoc """
  Announces on the Party Arena battle map that the stage is reopening.

  ## Behavior

  - Tells a normal reset apart from one forced by the time limit of the battle or of the
    reward room.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  - Fixed the announced map: the original names `force_2-1`, the level 60 stage. Each level
    stage announces on its own battle map, so this one uses `force_1-2`.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "cast", scope: :shared, unique_name: "cast#pt"}]

  @impl true
  def on_talk(ctx), do: on_event("OnTimeOver1", ctx)

  @impl true
  def on_event("OnTimeOver1", ctx),
    do: announce(ctx, "Arena will be reactivated due to an error occurred during battle.")

  def on_event("OnNomal1", ctx), do: announce(ctx, "Arena will be reactivated.")
  def on_event("OnNomal2", ctx), do: announce(ctx, "Arena will be reactivated.")

  def on_event("OnTimeOver2", ctx),
    do: announce(ctx, "Arena will be reactivated due to an error occurred in the waiting room.")

  defp announce(ctx, text), do: mapannounce(ctx, "force_1-2", text, 0, 0xFFCE00)
end
