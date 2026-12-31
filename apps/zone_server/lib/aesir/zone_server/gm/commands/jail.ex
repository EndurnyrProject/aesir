defmodule Aesir.ZoneServer.Gm.Commands.Jail do
  @moduledoc "Confines an online character indefinitely."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Sanctions
  @impl true
  def name, do: "jail"
  @impl true
  def execute(args, ctx),
    do: Sanctions.start(ctx, Map.get(ctx, :raw_args, Enum.join(args, " ")), :jail)
end
