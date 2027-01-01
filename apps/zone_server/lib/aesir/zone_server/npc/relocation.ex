defmodule Aesir.ZoneServer.Npc.Relocation do
  @moduledoc "Owner-local sparse pose overrides, published one map at a time."
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Relocation.LocalWriter
  alias Aesir.ZoneServer.Npc.Relocation.Pose
  alias Aesir.ZoneServer.Npc.SourceNames
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @type snapshot :: %{optional(non_neg_integer()) => Pose.t()}
  @type error :: {:error, :map_unavailable | :unconfirmed | :not_found}

  @doc "Moves one placement on its owner. An unconfirmed write is never replayed."
  @spec move(MoveTarget.t(), integer(), integer(), integer() | nil) :: :ok | error()
  def move({_, _, map} = target, x, y, heading), do: route(map, :write, [target, x, y, heading])

  @doc "Reads the effective placement on the owner, including floating NPCs."
  @spec current(MoveTarget.t()) :: {:ok, SourceNames.placement()} | error()
  def current({_, _, map} = target), do: route(map, :read, [target])

  defp route(map, kind, args) do
    case Owner.call(map || Placement.world(), __MODULE__, kind, args, kind: kind) do
      {:ok, result} -> result
      {:error, _} = error -> error
    end
  end

  @doc false
  @spec read(MoveTarget.t()) :: {:ok, SourceNames.placement()} | error()
  def read({_, _, map} = target) do
    case MoveTarget.base(target) do
      {:ok, p} -> {:ok, project(p, snapshot(map))}
      :error -> {:error, :not_found}
    end
  end

  @doc false
  @spec write(MoveTarget.t(), integer(), integer(), integer() | nil) :: :ok | error()
  def write({_, _, map} = target, x, y, heading) do
    case writer(map) do
      nil -> {:error, :map_unavailable}
      pid when pid == self() -> commit(target, x, y, heading)
      pid -> GenServer.call(pid, {:move_npc, target, x, y, heading})
    end
  catch
    :exit, {:noproc, _} -> {:error, :map_unavailable}
    :exit, _ -> {:error, :unconfirmed}
  end

  defp writer(nil), do: Process.whereis(LocalWriter)

  defp writer(map) do
    Coordinator.writer(map) ||
      if not (Placement.placed?(map) or Owner.local?(map)), do: Process.whereis(LocalWriter)
  end

  @doc false
  @spec commit(MoveTarget.t(), integer(), integer(), integer() | nil) :: :ok | error()
  def commit({_, id, map} = target, x, y, heading) do
    with true <- Owner.serves?(map || Placement.world()),
         {:ok, base} <- MoveTarget.base(target),
         poses = snapshot(map),
         home = {base.x, base.y, base.dir},
         live = Map.get(poses, id, home),
         {:ok, pose} <- next(map, live, x, y, heading) do
      updated = if pose == home, do: Map.delete(poses, id), else: Map.put(poses, id, pose)
      old = viewers(map, live)
      :ok = publish(map || Placement.world(), updated)

      refresh(target, old, viewers(map, pose))
    else
      {:error, _} = error -> error
      false -> {:error, :map_unavailable}
      :error -> {:error, :not_found}
    end
  end

  defp refresh(target, old, new) do
    Enum.each(MapSet.union(old, new), fn {char_id, pid} = viewer ->
      audience = if MapSet.member?(old, viewer), do: :old, else: :new
      GenServer.cast(pid, {:npc, {:relocated, char_id, target, audience}})
    end)
  end

  defp viewers(nil, _), do: MapSet.new()

  defp viewers(map, {x, y, _}) do
    for id <- SpatialIndex.get_players_in_range(map, x, y, Config.view_range()),
        {:ok, pid} <- [UnitRegistry.get_player_pid(id)],
        into: MapSet.new(),
        do: {id, pid}
  end

  defp next(nil, {x, y, dir}, _, _, heading), do: {:ok, {x, y, Pose.facing(dir, heading)}}

  defp next(map, live, x, y, heading) do
    case MapCache.get(map) do
      {:ok, data} -> {:ok, Pose.next(live, x, y, heading, data)}
      {:error, _} -> {:error, :map_unavailable}
    end
  end

  defp publish(map, poses) when map_size(poses) == 0, do: clear_map(map)

  defp publish(map, poses) do
    :ets.insert(table(), {map, poses})
    :ok
  end

  @doc "Take one local snapshot for the whole scan."
  @spec snapshot(String.t() | nil) :: snapshot()
  def snapshot(map), do: :ets.lookup_element(table(), map || Placement.world(), 2, %{})

  @doc "Project a service catalog slice from one snapshot in its original priority order."
  @spec on_map([SourceNames.placement()], String.t()) :: [SourceNames.placement()]
  def on_map(rows, map) do
    poses = snapshot(map)
    if map_size(poses) == 0, do: rows, else: Enum.map(rows, &project(&1, poses))
  end

  @doc "Applies the live pose to a base record without changing its ID."
  @spec project(SourceNames.placement(), snapshot()) :: SourceNames.placement()
  def project(p, poses) when map_size(poses) == 0, do: p

  def project(p, poses) do
    id = MoveTarget.gid(p)

    case Map.fetch(poses, id) do
      :error -> p
      {:ok, {x, y, dir}} -> Map.merge(p, %{gid: id, x: x, y: y, dir: dir})
    end
  end

  @doc "Drops only the departing map's row."
  @spec clear_map(String.t()) :: :ok
  def clear_map(map) do
    :ets.delete(table(), map)
    :ok
  end

  @doc "Catalog replacement requires stopped map units before any ID can be reused."
  @spec reset!() :: :ok
  def reset! do
    if :ets.whereis(table()) != :undefined do
      active = Enum.any?(:ets.tab2list(table()), fn {map, _} -> Owner.local?(map) end)

      if active,
        do: raise(ArgumentError, "stop moved maps before reloading NPC catalogs")

      :ets.delete_all_objects(table())
    end

    :ok
  end

  defp table, do: EtsTable.table_for(:npc_poses)
end
