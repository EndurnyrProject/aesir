defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.Vendigos do
  @moduledoc """
  Hidden announcer of new Acolyte class Arena records in the lobby.

  ## Behavior

  - Names the new record holder of the Acolyte mode or of one of the four Priest level bands.
  - Gives the top Priest band as level 91 to 160 in renewal and 91 to 99 in pre-renewal.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{name: "", scope: :shared, unique_name: "#Vendigos"}]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_event("OnLineRec_aco", ctx), do: announce_record(ctx, "arn_acotopn$", "Acolyte Mode")

  def on_event("OnLineRec_pri60", ctx),
    do: announce_record(ctx, "arn_pritopn60$", "Priest: Level 70 or lower")

  def on_event("OnLineRec_pri70", ctx),
    do: announce_record(ctx, "arn_pritopn70$", "Priest: Level 80 or lower")

  def on_event("OnLineRec_pri80", ctx),
    do: announce_record(ctx, "arn_pritopn80$", "Priest: Level 90 or lower")

  def on_event("OnLineRec_pri90", ctx) do
    max_level = if Rathena.truthy?(checkre(ctx, 0)), do: "160", else: "99"
    announce_record(ctx, "arn_pritopn90$", "Priest: Level 91~#{max_level}")
  end

  @impl true
  def on_talk(ctx), do: on_event("OnLineRec_aco", ctx)

  defp announce_record(ctx, holder_var, mode) do
    holder = get_server_var(ctx, holder_var, "")

    mapannounce(
      ctx,
      "arena_room",
      "Vendigos: #{holder} has made a new record in the Arena Time Force Battle - #{mode}. Congratulations!",
      1,
      "0xFFFF00"
    )
  end
end
