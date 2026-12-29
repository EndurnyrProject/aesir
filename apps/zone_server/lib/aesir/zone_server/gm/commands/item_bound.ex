defmodule Aesir.ZoneServer.Gm.Commands.ItemBound do
  @moduledoc """
  `@itembound <item_id> <amount> <bound_type> [char_name | char_id]` - gives a
  bound item to an online player (self by default).
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Gm.Recipient
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @usage "Usage: @itembound <item_id> <amount> <bound_type> [target]"

  @impl true
  def name, do: "itembound"

  @impl true
  def scope([_id, _amount, _binding, _target | _]), do: :char_command
  def scope(_), do: :command

  @impl true
  def execute(args, ctx) do
    with {:ok, item_id, amount, bound, target_arg} <- parse(args),
         {:ok, item_def} <- resolve_item(item_id) do
      Recipient.deliver(ctx, target_arg, :name_or_id, fn pid, target_name ->
        PlayerSession.give_item(pid, item_def, amount, bound: bound)
        {:ok, "Gave #{amount}x #{item_def.name} to #{target_name}"}
      end)
    end
  end

  defp parse([id, amount, bound | rest]) do
    with {item_id, ""} <- Integer.parse(id),
         {amount, ""} when amount > 0 <- Integer.parse(amount),
         {:ok, bound} <- parse_bound(bound) do
      {:ok, item_id, amount, bound, rest}
    else
      _ -> {:error, @usage}
    end
  end

  defp parse(_), do: {:error, @usage}

  defp parse_bound("account"), do: {:ok, 1}
  defp parse_bound("1"), do: {:ok, 1}
  defp parse_bound("char"), do: {:ok, 4}
  defp parse_bound("4"), do: {:ok, 4}
  defp parse_bound(_), do: :error

  defp resolve_item(item_id) do
    with {:error, :item_not_found} <- ItemManagement.get_item_by_id(item_id) do
      {:error, "Item not found"}
    end
  end
end
