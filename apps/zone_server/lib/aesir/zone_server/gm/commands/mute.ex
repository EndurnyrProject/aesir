defmodule Aesir.ZoneServer.Gm.Commands.Mute do
  @moduledoc "Applies a signed manner adjustment to one online character."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Sanctions

  @impl true
  def name, do: "mute"

  @impl true
  def execute(args, ctx) do
    with [token, name] <- Sanctions.split(args, ctx),
         {:ok, amount} <- amount(token) do
      Sanctions.start(ctx, name, {:mute, amount})
    else
      _ -> {:error, "Usage: @mute <minutes> <player>"}
    end
  end

  @doc "The signed input field is eleven bytes including its optional sign."
  @spec amount(String.t()) :: {:ok, integer()} | :error
  def amount(token) when byte_size(token) <= 11 do
    case Integer.parse(token) do
      {n, ""} when n in -2_147_483_648..2_147_483_647 -> {:ok, n}
      _ -> :error
    end
  end

  def amount(_), do: :error
end
