defmodule Aesir.ZoneServer.Gm.Commands.JailFor do
  @moduledoc "Applies a signed calendar adjustment to a sentence."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.JailTerm
  alias Aesir.ZoneServer.Gm.Sanctions
  @impl true
  def name, do: "jailfor"
  @impl true
  def execute(args, ctx) do
    with [token, name] <- Sanctions.split(args, ctx),
         {:ok, minutes} <- JailTerm.minutes(token, NaiveDateTime.utc_now()) do
      Sanctions.start(ctx, name, {:jailfor, minutes})
    else
      _ -> {:error, "Usage: @jailfor <duration> <player>"}
    end
  end
end
