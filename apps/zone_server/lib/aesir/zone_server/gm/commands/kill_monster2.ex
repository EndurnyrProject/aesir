defmodule Aesir.ZoneServer.Gm.Commands.KillMonster2 do
  @moduledoc "Clears monsters without generating rewards."
  @behaviour Aesir.ZoneServer.Gm.Command
  alias Aesir.ZoneServer.Gm.Commands.KillMonster
  @impl true
  def name, do: "killmonster2"
  @impl true
  def execute(args, ctx), do: KillMonster.start(args, ctx, name(), :suppress_rewards)
end
