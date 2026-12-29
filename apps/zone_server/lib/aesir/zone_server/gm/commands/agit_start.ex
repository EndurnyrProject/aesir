defmodule Aesir.ZoneServer.Gm.Commands.AgitStart do
  @moduledoc """
  `@agitstart` - starts the WoE agit window: every FE castle is armed
  (`gvg` mapflag, Emperium summon) and the WoE-begun broadcast is sent.
  """
  @behaviour Aesir.ZoneServer.Gm.Command

  alias Aesir.ZoneServer.Mmo.Woe.Server

  @impl true
  def name, do: "agitstart"

  @impl true
  def execute(_args, _ctx) do
    Server.start()
    {:ok, "WoE started."}
  end
end
