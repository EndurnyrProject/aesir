defmodule Aesir.ZoneServer.Npc.SourceNames do
  @moduledoc """
  Restores declaration order and movement aliases lost when splitting NPCs by map.
  Only conflicting declarations need provenance. Identical keys consume successive rows.
  """
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Warp

  @type kind :: :script | :shop | :warp
  @type placement :: Placement.t() | Shop.t() | Warp.t()
  @type annotation :: {placement(), non_neg_integer(), String.t() | nil}

  @doc "Annotates immutable placements without changing their catalog priority."
  @spec annotate(Layout.mode(), kind(), [placement()]) :: [annotation()]
  def annotate(mode, kind, records) do
    Application.app_dir(:zone_server, "priv/npc_transpile/placement_names.json")
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!(Atom.to_string(mode))
    |> annotate_rows(kind, records)
  end

  @doc false
  @spec annotate_rows([list()], kind(), [placement()]) :: [annotation()]
  def annotate_rows(rows, kind, records) do
    pending = Enum.group_by(rows, &hd/1)
    keys = Enum.map(records, &identity(kind, &1))
    conflicts = conflicts(keys)

    {result, _} =
      Enum.map_reduce(Enum.zip(records, keys), pending, fn {record, key}, remaining ->
        case Map.get(remaining, key, []) do
          [[_, rank, name] | rest] ->
            {{record, rank, name}, Map.put(remaining, key, rest)}

          [] ->
            {{record, 0, unranked(key, conflicts)}, remaining}
        end
      end)

    result
  end

  defp unranked(key, conflicts) do
    if MapSet.member?(conflicts, key),
      do:
        raise(
          ArgumentError,
          "missing provenance for #{inspect(key)}; regenerate placement_names.json"
        )

    name = Enum.at(key, 1)
    if name != "", do: name
  end

  defp identity(:script, p), do: ["script", p.unique_name, p.map, p.x, p.y]
  defp identity(:shop, p), do: ["shop", p.id, p.map, p.x, p.y]
  defp identity(:warp, p), do: ["warp", p.id, p.map, p.x, p.y, p.to_map, p.to_x, p.to_y]

  @doc false
  @spec conflicts([list()]) :: MapSet.t()
  def conflicts(keys) do
    names = Enum.frequencies_by(keys, &Enum.at(&1, 1))
    ids = Enum.frequencies_by(keys, &legacy/1)

    for [_, name | _] = key <- keys,
        (name not in [nil, ""] and names[name] > 1) or ids[legacy(key)] > 1,
        into: MapSet.new(),
        do: key
  end

  defp legacy(["warp", _, map, x, y | _]), do: {:warp, :erlang.phash2({map, x, y})}
  defp legacy([kind, name, map, x, y]), do: {kind, :erlang.phash2({map, x, y, name})}
end
