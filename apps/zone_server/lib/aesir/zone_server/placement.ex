defmodule Aesir.ZoneServer.Placement do
  @moduledoc """
  The operator's map placement table.

  `config :zone_server, :placement` holds this node's zone name (`:zone`, from
  `ZONE_NAME`) and the table (`:zones`), which is the same on every zone node:

      config :zone_server, :placement,
        zones: %{"castles" => ["@castles", "gl_*"]}

  A named zone hosts exactly the maps it lists; a map listed for a zone is
  **declared**. Nodes without a zone name share every other map, the
  **automatic** maps. An entry is an exact map name, a pattern with `*`,
  `@castles` (every castle map) or `@world` (the unit that owns what has no
  map). With no table and no zone name every map is automatic.

  The expanded table is built by `reload/0` and cached in `:persistent_term`.
  `zone_name/0` and `fingerprint/0` read the configuration alone, so they work
  before the map cache is loaded.
  """

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb

  @pt_key __MODULE__
  @world "@world"

  @type owner :: {:zone, String.t()} | :auto

  @typep table :: %{
           config: keyword(),
           by_map: %{String.t() => String.t()},
           automatic: [String.t()],
           placed: MapSet.t(String.t()),
           problems: [String.t()]
         }

  @doc "The map name of the world unit, which owns what has no map."
  @spec world() :: String.t()
  def world, do: @world

  @doc """
  Builds the expanded table and caches it. `opts` replace the configuration
  (`:config`), the map names (`:maps`) and the castle map names (`:castle_maps`).
  """
  @spec reload(keyword()) :: :ok
  def reload(opts \\ []) do
    config = Keyword.get_lazy(opts, :config, &env/0)
    maps = Keyword.get_lazy(opts, :maps, &MapCache.list_maps/0)

    castle_maps =
      Keyword.get_lazy(opts, :castle_maps, fn -> Enum.map(CastleDb.all(), & &1.map) end)

    :persistent_term.put(@pt_key, build(config, maps, castle_maps))
  end

  @doc "Raises `ArgumentError` naming the first problem of the table, if any."
  @spec validate!() :: :ok
  def validate! do
    case table().problems do
      [] -> :ok
      [problem | _rest] -> raise ArgumentError, "invalid map placement: " <> problem
    end
  end

  @doc "This node's zone name, or `nil` for an unnamed node."
  @spec zone_name() :: String.t() | nil
  def zone_name do
    case Keyword.get(config(), :zone) do
      "" -> nil
      zone -> zone
    end
  end

  @doc "Whether this node shares the automatic maps: its zone name is not in the table."
  @spec automatic_node?() :: boolean()
  def automatic_node?, do: not Map.has_key?(zones(config()), zone_name())

  @doc "The zone a map is declared for, or `:auto`."
  @spec assignment(String.t()) :: owner()
  def assignment(map) do
    case table().by_map do
      %{^map => zone} -> {:zone, zone}
      _automatic -> :auto
    end
  end

  @doc """
  Whether the table places `map`: it was a map of the map cache when the table
  was built, or it is the world unit. A map made up later is placed nowhere,
  so no node ever runs it.
  """
  @spec placed?(String.t()) :: boolean()
  def placed?(map), do: MapSet.member?(table().placed, map)

  @doc "The maps declared for this node's zone."
  @spec local_declared() :: [String.t()]
  def local_declared do
    zone = zone_name()
    for {map, ^zone} <- table().by_map, do: map
  end

  @doc "Every map no zone lists, plus the world unit unless a zone lists it."
  @spec automatic() :: [String.t()]
  def automatic, do: table().automatic

  @doc """
  Picks one of `nodes` for `map` by rendezvous hash: every node picks the same
  one for the same set, and removing a node moves only that node's maps.
  """
  @spec owner_among(String.t(), [node()]) :: node() | nil
  def owner_among(_map, []), do: nil
  def owner_among(map, nodes), do: Enum.max_by(nodes, &{:erlang.phash2({map, &1}), &1})

  @doc "A hash of the table as configured, equal on nodes that share the table."
  @spec fingerprint() :: binary()
  def fingerprint do
    normalized = for {zone, entries} <- zones(config()), do: {zone, Enum.sort(entries)}

    :crypto.hash(:sha256, :erlang.term_to_binary(Enum.sort(normalized)))
  end

  @spec build(keyword(), [String.t()], [String.t()]) :: table()
  defp build(config, maps, castle_maps) do
    zone = Keyword.get(config, :zone)
    zones = zones(config)
    known = [@world | maps]

    expanded =
      for {name, entries} <- zones, entry <- entries do
        {name, entry, expand(entry, known, castle_maps)}
      end

    claims =
      for {name, _entry, matched} <- expanded, map <- matched, uniq: true, do: {map, name}

    by_map = Map.new(claims)

    problems =
      unknown_zone(zone, zones) ++
        for({name, []} <- zones, do: "zone #{inspect(name)} lists no map") ++
        for(
          {name, entry, []} <- expanded,
          do: "entry #{inspect(entry)} of zone #{inspect(name)} matches no map"
        ) ++
        for {map, names} <- Enum.group_by(claims, &elem(&1, 0), &elem(&1, 1)),
            length(names) > 1,
            do:
              "map #{inspect(map)} is listed for zones #{Enum.map_join(names, ", ", &inspect/1)}"

    %{
      config: config,
      by_map: by_map,
      automatic: Enum.reject(known, &Map.has_key?(by_map, &1)),
      placed: MapSet.new(known),
      problems: problems
    }
  end

  defp unknown_zone(zone, zones) when zone in [nil, ""] or is_map_key(zones, zone), do: []
  defp unknown_zone(zone, _zones), do: ["zone #{inspect(zone)} is not in the placement table"]

  @spec expand(String.t(), [String.t()], [String.t()]) :: [String.t()]
  defp expand("@castles", _known, castle_maps), do: castle_maps

  defp expand(entry, known, _castle_maps) do
    pattern =
      entry
      |> Regex.escape()
      |> String.replace("\\*", ".*")
      |> then(&Regex.compile!("^" <> &1 <> "$"))

    Enum.filter(known, &Regex.match?(pattern, &1))
  end

  defp zones(config), do: Keyword.get(config, :zones) || %{}

  defp config do
    case :persistent_term.get(@pt_key, nil) do
      nil -> env()
      table -> table.config
    end
  end

  defp env, do: Application.get_env(:zone_server, :placement, [])

  @spec table() :: table()
  defp table do
    case :persistent_term.get(@pt_key, nil) do
      nil ->
        :ok = reload()
        :persistent_term.get(@pt_key)

      table ->
        table
    end
  end
end
