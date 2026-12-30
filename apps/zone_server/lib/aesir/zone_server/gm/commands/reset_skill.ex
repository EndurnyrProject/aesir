defmodule Aesir.ZoneServer.Gm.Commands.ResetSkill do
  @moduledoc """
  `@resetskill` - refunds the calling GM's learned skills into skill points
  (rAthena `resetskill`). Delivery mirrors `@job`: a `{:progression, {:reset_skills}}`
  message is sent to the caller's own session through `PlayerEvents.notify/2`.
  Sending (rather than calling the session) avoids a self-call deadlock, since the
  GM command runs inside the session process.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerEvents

  @impl true
  def name, do: "resetskill"

  @impl true
  def execute(_args, ctx) do
    PlayerEvents.notify(
      ctx.game_state.character_id,
      {:progression, {:reset_skills}}
    )

    {:ok, "Skills reset"}
  end
end
