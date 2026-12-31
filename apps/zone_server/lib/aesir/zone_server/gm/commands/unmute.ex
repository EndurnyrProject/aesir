defmodule Aesir.ZoneServer.Gm.Commands.Unmute do
  @moduledoc "Ends an online character's mute under the same rank policy as a penalty."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Sanctions
  @impl true
  def name, do: "unmute"
  @impl true
  def execute(args, ctx),
    do: Sanctions.start(ctx, Map.get(ctx, :raw_args, Enum.join(args, " ")), :unmute)
end
