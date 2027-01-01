defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Force0801 do
  @moduledoc """
  Entry warp for both Acolyte Arena tracks.

  ## Behavior

  - Warps the entrant to the first room, then enables the matching stage 1 trigger.
  - Uses the Acolyte track only when the entrant's base job is Acolyte.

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
        x: 62,
        y: 26,
        dir: 0,
        sprite: 45,
        name: "force_08_01",
        scope: :shared,
        unique_name: "force_08_01#aco",
        trigger: {1, 1}
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx = warp(ctx, "force_5-1", 40, 26)

    if Rathena.job_id(base_job(ctx)) == Rathena.job_id(:acolyte) do
      enablenpc(ctx, "force_01start#aco")
    else
      enablenpc(ctx, "force_01start#pri")
    end
  end

  @impl true
  def on_talk(ctx), do: on_event("OnTouch_", ctx)
end
