defmodule Aesir.ZoneServer.Map.Unit.Contents do
  @moduledoc """
  What a map unit holds besides its processes: the state built when the map
  starts on this node and removed when it stops.

  The callbacks are the seam a map unit and the reconciler go through
  (`Aesir.ZoneServer.Map.Unit.contents/0`); this module is their real
  implementation. The world unit (`Aesir.ZoneServer.Placement.world/0`) owns
  what has no map, so for it "the map's NPCs" are the floating ones.
  """

  require Logger

  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable.Scopes
  alias Aesir.ZoneServer.Map.BossRespawn
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Persistence
  alias Aesir.ZoneServer.Mmo.Woe.Services
  alias Aesir.ZoneServer.Npc.Events, as: NpcEvents
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Vars
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Builds the state the given maps need before they start: the castle rows of
  the castle maps among them, from the database, and the pending boss respawn
  deadlines of all of them. One query per store, whatever the number of maps.
  """
  @callback prepare([String.t()]) :: :ok | {:error, term()}

  @doc "The child a unit of `map` runs after its keeper and script supervisor, or `nil`."
  @callback worker(String.t()) :: Supervisor.child_spec() | nil

  @doc "Runs `OnInit` for the NPCs of the given maps, once they all run."
  @callback activate([String.t()]) :: :ok

  @doc """
  Removes everything `map` owns on this node: its rows, the rows of the units
  it owns, and the runtime state of its NPCs. Rows of players, homunculi and
  pets standing on the map are left alone.
  """
  @callback sweep(String.t()) :: :ok

  @behaviour __MODULE__

  @impl __MODULE__
  def prepare(maps) do
    Enum.each(maps, &Relocation.clear_map/1)
    castles = for map <- maps, {:ok, castle} <- [CastleDb.by_map(map)], do: castle

    # The maps have no unit yet.
    Owner.unguarded(maps, fn ->
      with {:ok, rows} <- load_castles(castles) do
        Enum.each(castles, &CastleStore.init/1)
        :ok = CastleStore.hydrate(rows)
        Enum.each(castles, &Services.sync/1)
        reconcile_bosses(maps -- [Placement.world()])
      end
    end)
  end

  # Off in the test environment, where a map can start outside a database sandbox.
  defp reconcile_bosses(maps) do
    if Config.boss_respawn_reconcile_on_boot?(), do: BossRespawn.reconcile(maps), else: :ok
  end

  # A castle started without its owner would be open to conquest, so a failed
  # read refuses the batch instead of seeding neutral rows.
  defp load_castles([]), do: {:ok, %{}}

  defp load_castles(castles) do
    :ok = Persistence.drain()
    {:ok, castles |> Enum.map(& &1.id) |> Persistence.load()}
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      Logger.error("castle state unavailable, maps not prepared: #{Exception.message(error)}")
      {:error, error}
  end

  @impl __MODULE__
  def worker(map) do
    if map == Placement.world(),
      do: world_worker(),
      else: Supervisor.child_spec({Coordinator, map_name: map}, [])
  end

  # Left out in test for the reason `Aesir.ZoneServer.MechanicsSupervisor` gives
  # for its schedulers: a real one would act on wall-clock edges during the suite.
  if Mix.env() == :test do
    defp world_worker, do: nil
  else
    defp world_worker, do: Supervisor.child_spec(Aesir.ZoneServer.Mmo.Woe.Scheduler, [])
  end

  @impl __MODULE__
  def activate(maps), do: NpcEvents.run_on_init(maps: Enum.map(maps, &npc_map/1))

  @impl __MODULE__
  def sweep(map) do
    # A sweep runs with the map's unit gone, or not started yet.
    Owner.unguarded([map], fn ->
      sweep_npcs(npc_map(map))
      sweep_units(map)

      for {module, function} <- owned(:map_owned), do: apply(module, function, [map])

      BossRespawn.forget(map)
    end)
  end

  defp sweep_npcs(npc_map) do
    clearers = owned(:npc_owned)

    for gid <- NpcRegistry.gids_on(npc_map) do
      NpcSession.stop(gid)
      for {module, function} <- clearers, do: apply(module, function, [gid])
    end

    for module <- NpcRegistry.modules_only_on(npc_map) do
      Vars.clear_npc({:npc, module.npc_id()})
    end
  end

  # The rows of a unit span the spatial, registry and status tables, so they
  # are removed unit by unit through the stores, not table by table.
  defp sweep_units(map) do
    for unit_type <- Unit.map_owned_types(),
        unit_id <- SpatialIndex.get_units_on_map(unit_type, map) do
      SpatialIndex.remove_unit(unit_type, unit_id)
      UnitRegistry.unregister_unit(unit_type, unit_id)
      StatusStorage.clear_unit_statuses(unit_type, unit_id)
    end
  end

  @spec owned(:map_owned | :npc_owned) :: [{module(), atom()}]
  defp owned(kind) do
    for {_table, {^kind, clear}} <- Scopes.shared() ++ Scopes.npc(), uniq: true, do: clear
  end

  defp npc_map(map), do: if(map == Placement.world(), do: nil, else: map)
end
