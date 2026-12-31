defmodule Aesir.ZoneServer.InterruptedImport do
  @moduledoc "A destination that exits after pulling the session, before confirming import."
  alias Aesir.ZoneServer.Unit.Player.Handoff

  @spec pull(pid(), String.t(), pid()) :: :export_received
  def pull(source, map, observer) do
    {:ok, _export} = Handoff.request(%{from: source, map: map}, self())
    send(observer, :export_received)
  end
end
