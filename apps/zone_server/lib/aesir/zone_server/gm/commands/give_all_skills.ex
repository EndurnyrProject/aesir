defmodule Aesir.ZoneServer.Gm.Commands.GiveAllSkills do
  @moduledoc """
  `@giveallskills` - maximizes the calling GM's current job-lineage skills.
  Sends a progression event to the GM's own session to avoid a self-call.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Unit.Player.PlayerEvents

  @impl true
  def name, do: "giveallskills"

  @impl true
  def execute(_args, ctx) do
    PlayerEvents.notify(
      ctx.game_state.character_id,
      {:progression, {:give_all_skills}}
    )

    {:ok, "Skills maximized"}
  end
end
