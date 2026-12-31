defmodule Aesir.ZoneServer.Gm.Commands.Recall do
  @moduledoc "Recalls one eligible character to the issuer's original cell."
  @behaviour Aesir.ZoneServer.Gm.Command
  require Logger
  alias Aesir.ZoneServer.Gm.Movement
  alias Aesir.ZoneServer.Gm.Operation
  @impl true
  def name, do: "recall"
  @impl true
  def execute([], _), do: {:error, "Usage: @recall <player>"}

  def execute(args, %{game_state: player, issuer_group: group} = ctx) do
    target = Map.get(ctx, :raw_args, Enum.join(args, " "))
    cell = {player.map_name, player.x, player.y}
    ref = Map.get(ctx, :request_id)

    Operation.start(ctx, name(), fn -> recall(target, group, cell, ref) end)
  end

  defp recall(target, group, cell, ref) do
    case Movement.resolve(target) do
      {:ok, entry} ->
        if ref,
          do:
            Logger.info(%{
              event: :gm_target,
              request_id: ref,
              command: name(),
              target_id: entry.char_id
            })

        case Movement.move(:recall, entry, group, cell) do
          :moved -> {:ok, "Recalled #{entry.name}."}
          :unconfirmed -> {:error, "Recall unconfirmed."}
          {:error, reason} -> {:error, "Recall failed: #{reason}."}
        end

      {:error, reason} ->
        {:error, "Recall failed: #{reason}."}
    end
  end
end
