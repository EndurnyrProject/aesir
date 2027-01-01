defmodule Aesir.ZoneServer.Npc.MoveTarget do
  @moduledoc "Immutable catalog identities for single-placement operations."
  alias Aesir.Commons.GameMode

  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.PlacementIds
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Shop
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.SourceNames
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps

  @type t :: {SourceNames.kind(), non_neg_integer(), String.t() | nil}

  @doc "Assigns identities before indexing, restoring the original hit priority."
  @spec assign(SourceNames.kind(), [SourceNames.annotation()]) :: [SourceNames.placement()]
  def assign(kind, annotations) do
    ordered = annotations |> Enum.with_index() |> Enum.sort_by(fn {{_, rank, _}, _} -> rank end)
    legacy = Enum.map(ordered, fn {{p, _, _}, _} -> gid(p) end)
    {:ok, ids} = PlacementIds.assign(kind, legacy)

    ordered
    |> Enum.zip_with(ids, fn {{p, _, name}, i}, id ->
      {i, Map.merge(p, %{gid: id, move_name: name})}
    end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  @doc false
  @spec index(:warp | :shop, %{by_map: map()}) :: %{by_map: map()}
  def index(kind, index) do
    records = List.flatten(Map.values(index.by_map))
    assigned = assign(kind, SourceNames.annotate(GameMode.mode(), kind, records))
    %{index | by_map: Enum.group_by(assigned, & &1.map)}
  end

  @doc "Stable placement ID, including on projected records."
  @spec gid(SourceNames.placement()) :: non_neg_integer()
  def gid(%Placement{} = p), do: Registry.entity_id(p)
  def gid(%Shop{} = p), do: Shop.Registry.entity_id(p)
  def gid(%Warp{} = p), do: Warp.Registry.entity_id(p)

  @doc "Resolves the exported movement name only, not the display name."
  @spec resolve(String.t()) :: {:ok, t()} | :not_found
  def resolve(name) when name != "" and is_binary(name) do
    scripts = for {_, p} <- Registry.entries(), exported(p) == name, do: {:script, p}

    shops = for {_, ps} <- Shops.all(), p <- ps, exported(p) == name, do: {:shop, p}
    warps = for {_, ps} <- Warps.all(), p <- ps, exported(p) == name, do: {:warp, p}

    case scripts ++ shops ++ warps do
      [{kind, p}] -> {:ok, {kind, gid(p), p.map}}
      [] -> :not_found
      _ -> raise ArgumentError, "missing provenance for #{inspect(name)}"
    end
  end

  def resolve(_), do: :not_found

  defp exported(%{move_name: name}) when is_binary(name), do: name
  defp exported(%Placement{} = p), do: p.unique_name
  defp exported(p), do: p.id

  @doc "Fetches the original placement without consulting live map state."
  @spec base(t()) :: {:ok, SourceNames.placement()} | :error
  def base({:script, id, map}) do
    case Registry.module_for_unit(id) do
      {:ok, {_, %Placement{map: ^map} = p}} -> {:ok, p}
      _ -> :error
    end
  end

  def base({kind, id, map}) do
    catalog = if kind == :warp, do: Warps, else: Shops

    case Enum.find(Map.get(catalog.all(), map, []), &(gid(&1) == id)) do
      nil -> :error
      p -> {:ok, p}
    end
  end
end
