defmodule Aesir.ZoneServer.Gm.Commands.Rentitem do
  @moduledoc """
  `@rentitem <item_id> <seconds> [char_name | char_id]` - gives a time-limited
  rental item to an online player (self by default).
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Gm.Recipient
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @usage "Usage: @rentitem <item_id> <seconds> [target]"

  @impl true
  @spec name() :: String.t()
  def name, do: "rentitem"

  @impl true
  def scope([_id, _seconds, _target | _]), do: :char_command
  def scope(_), do: :command

  @impl true
  def execute(args, ctx) do
    with {:ok, item_id, seconds, target_arg} <- parse(args),
         {:ok, item_def} <- resolve_item(item_id) do
      Recipient.deliver(ctx, target_arg, :name_or_id, fn pid, target_name ->
        rent(pid, item_id, seconds, item_def.name, target_name)
      end)
    end
  end

  defp rent(pid, item_id, seconds, item_name, target_name) do
    case PlayerSession.script_apply(pid, {:give_item_rental, item_id, seconds, []}) do
      {:ok, _game_state} -> {:ok, "Rented #{seconds}s #{item_name} to #{target_name}"}
      {:error, reason} -> {:error, error_message(reason)}
    end
  end

  defp parse([id, seconds | rest]) do
    with {item_id, ""} <- Integer.parse(id),
         {seconds, ""} when seconds > 0 <- Integer.parse(seconds) do
      {:ok, item_id, seconds, rest}
    else
      _ -> {:error, @usage}
    end
  end

  defp parse(_), do: {:error, @usage}

  defp resolve_item(item_id) do
    with {:error, :item_not_found} <- ItemManagement.get_item_by_id(item_id) do
      {:error, "Item not found"}
    end
  end

  defp error_message(:not_rentable), do: "Item is not rentable"
  defp error_message(:inventory_full), do: "Inventory full"
  defp error_message(:bad_duration), do: "Invalid duration"
end
