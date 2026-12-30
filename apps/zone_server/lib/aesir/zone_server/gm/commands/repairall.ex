defmodule Aesir.ZoneServer.Gm.Commands.RepairAll do
  @moduledoc """
  `@repairall [char_name | char_id]` - repairs every broken item for an online
  player (self by default) at no cost. Delivery is `PlayerSession.repair_all/1`
  on the target's session.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Gm.Recipient
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @impl true
  def name, do: "repairall"

  @impl true
  def execute(args, ctx) do
    Recipient.deliver(ctx, args, :name_or_id, fn pid, target_name ->
      PlayerSession.repair_all(pid)
      {:ok, "Repaired all broken items for #{target_name}"}
    end)
  end
end
