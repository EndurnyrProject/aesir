defmodule Aesir.ZoneServer.Gm.Commands.Item do
  @moduledoc """
  `@item <item_id> <amount> [char_name | char_id]` - gives an item to an online
  player (self by default). Delivery is `PlayerSession.give_item/3` on the
  target's session.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Gm.Recipient
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @usage "Usage: @item <item_id> <amount> [target]"

  @impl true
  def name, do: "item"

  @impl true
  def scope([_id, _amount, _target | _]), do: :char_command
  def scope(_), do: :command

  @impl true
  def execute(args, ctx) do
    with {:ok, item_id, amount, target_arg} <- parse(args),
         {:ok, item_def} <- resolve_item(item_id) do
      Recipient.deliver(ctx, target_arg, :name_or_id, fn pid, target_name ->
        PlayerSession.give_item(pid, item_def, amount)
        {:ok, "Gave #{amount}x #{item_def.name} to #{target_name}"}
      end)
    end
  end

  defp parse([id, amount | rest]) do
    with {item_id, ""} <- Integer.parse(id),
         {amount, ""} when amount > 0 <- Integer.parse(amount) do
      {:ok, item_id, amount, rest}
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
end
