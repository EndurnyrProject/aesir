defmodule Aesir.ZoneServer.Gm.Commands.ResetStat do
  @moduledoc """
  `@resetstat` - resets the calling GM's stat allocation, restoring the classic
  status points and trait points earned for the current base level (rAthena
  `resetstate`). Delivery mirrors `@resetskill`: a `{:progression, {:reset_stats}}`
  message is sent to the caller's own session through `PlayerEvents.notify/2`.
  Sending (rather than calling the session) avoids a self-call deadlock, since the
  GM command runs inside the session process.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerEvents

  @impl true
  def name, do: "resetstat"

  @impl true
  def execute(_args, ctx) do
    PlayerEvents.notify(
      ctx.game_state.character_id,
      {:progression, {:reset_stats}}
    )

    {:ok, "Stats reset"}
  end
end
