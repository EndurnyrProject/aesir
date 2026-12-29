defmodule Aesir.ZoneServer.Gm.Commands.Zeny do
  @moduledoc """
  `@zeny <amount> [character name]` credits an online character's Zeny, or the
  calling GM's when no name is given. The recipient's session owns the grant.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Gm.Recipient
  alias Aesir.ZoneServer.Unit.Player.PlayerSession

  @usage "Usage: @zeny <amount> [character name]"

  @impl true
  def name, do: "zeny"

  @impl true
  def scope([_amount, _target | _]), do: :char_command
  def scope(_), do: :command

  @impl true
  def execute([amount_str | name_parts], ctx) do
    case Integer.parse(amount_str) do
      {amount, ""} when amount > 0 ->
        Recipient.deliver(ctx, name_parts, :name, fn pid, name ->
          PlayerSession.grant_zeny(pid, amount)
          {:ok, "Gave #{amount} Zeny to #{name}"}
        end)

      _ ->
        {:error, @usage}
    end
  end

  def execute(_, _ctx), do: {:error, @usage}
end
