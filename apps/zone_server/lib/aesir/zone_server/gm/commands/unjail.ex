defmodule Aesir.ZoneServer.Gm.Commands.Unjail do
  @moduledoc "Ends the selected character's jail term."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Sanctions
  @impl true
  def name, do: "unjail"
  @impl true
  def execute(args, ctx),
    do: Sanctions.start(ctx, Map.get(ctx, :raw_args, Enum.join(args, " ")), :unjail)
end
