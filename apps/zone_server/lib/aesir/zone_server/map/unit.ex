defmodule Aesir.ZoneServer.Map.Unit do
  @moduledoc """
  One running map: the supervisor of everything that makes the map run on this
  node. The world unit (`Aesir.ZoneServer.Placement.world/0`) is one too, for
  what has no map.

  Its children, in order:

  1. `Aesir.ZoneServer.Map.Unit.Keeper`, which holds the map's cluster
     registration and removes the map's state when the unit stops.
  2. A `Task.Supervisor` registered as `{:scripts, map}`, for the detached
     scripts of the map's NPCs.
  3. The unit's worker (`c:Aesir.ZoneServer.Map.Unit.Contents.worker/1`): the
     map's coordinator.

  A worker crash restarts the worker alone. Any keeper exit ends the whole
  unit. Nothing restarts a unit except `Aesir.ZoneServer.Map.MapManager`, which
  starts the units this node should run and that run nowhere.

  A unit is local when `{:unit, map}` is in `Aesir.ZoneServer.MapRegistry`
  (`Aesir.ZoneServer.Map.Owner.local?/1`).
  """

  use Supervisor, restart: :temporary

  alias Aesir.ZoneServer.Map.Unit.Contents
  alias Aesir.ZoneServer.Map.Unit.Keeper

  @registry Aesir.ZoneServer.MapRegistry

  @doc "Starts the unit of `map_name`. Fails when the map already runs here or elsewhere."
  @spec start_link(map_name: String.t()) :: Supervisor.on_start()
  def start_link(opts) do
    map = Keyword.fetch!(opts, :map_name)
    Supervisor.start_link(__MODULE__, map, name: via({:unit, map}))
  end

  @doc "Stops the unit of `map` on this node, removing the map's state. A no-op when it does not run here."
  @spec stop(String.t()) :: :ok
  def stop(map) do
    case Registry.lookup(@registry, {:unit, map}) do
      [{pid, _value}] -> Supervisor.stop(pid, :shutdown)
      [] -> :ok
    end
  catch
    :exit, _already_stopping -> :ok
  end

  @doc """
  The module that prepares, activates and sweeps a unit's state and names its
  worker. Always `Aesir.ZoneServer.Map.Unit.Contents`, except on the peer nodes
  of the distributed placement tests.
  """
  @spec contents() :: module()
  def contents, do: Application.get_env(:zone_server, :unit_contents, Contents)

  @impl Supervisor
  def init(map) do
    keeper = Supervisor.child_spec({Keeper, map}, restart: :temporary, significant: true)
    scripts = {Task.Supervisor, name: via({:scripts, map})}

    children = [keeper, scripts | List.wrap(contents().worker(map))]

    Supervisor.init(children, strategy: :rest_for_one, auto_shutdown: :any_significant)
  end

  defp via(key), do: {:via, Registry, {@registry, key}}
end
