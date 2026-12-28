defmodule Aesir.ZoneServer.StandInUnitContents do
  @moduledoc """
  Map unit contents with no map state: every unit gets a trivial worker and
  nothing is prepared, activated or swept.

  The peer nodes of the distributed placement tests use it
  (`config :zone_server, :unit_contents`), so they run the real reconciler,
  units and keepers without the NPC corpus or a database.
  """

  @behaviour Aesir.ZoneServer.Map.Unit.Contents

  @impl true
  def prepare(_maps), do: :ok

  @impl true
  def worker(map), do: Supervisor.child_spec({Agent, fn -> map end}, id: :worker)

  @impl true
  def activate(_maps), do: :ok

  @impl true
  def sweep(_map), do: :ok
end
