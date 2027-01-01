defmodule Aesir.ZoneServer.Npc.PlacementIds do
  @moduledoc "Assigns collision-free placement IDs in declaration order."
  @ranges %{
    script: 0x5000_0000..0x57FF_FFFF,
    shop: 0x4800_0000..0x4FFF_FFFF,
    warp: 0x4000_0000..0x47FF_FFFF
  }
  @type ids :: [non_neg_integer()]

  @doc "The first occurrence retains its ID. Probes skip even later originals."
  @spec assign(:script | :shop | :warp, ids()) :: {:ok, ids()} | {:error, :exhausted}
  def assign(kind, ids), do: allocate(Map.fetch!(@ranges, kind), ids)

  @doc false
  @spec allocate(Range.t(), ids()) :: {:ok, ids()} | {:error, :exhausted}
  def allocate(range, ids) do
    if length(ids) > Range.size(range) do
      {:error, :exhausted}
    else
      allocate_reserved(range, ids, MapSet.new(ids))
    end
  end

  defp allocate_reserved(range, ids, reserved) do
    {assigned, _} =
      Enum.map_reduce(ids, MapSet.new(), fn id, used ->
        gid = if MapSet.member?(used, id), do: probe(id, range, reserved, used), else: id
        {gid, MapSet.put(used, gid)}
      end)

    {:ok, assigned}
  end

  defp probe(id, first..last//1 = range, reserved, used) do
    next = if id == last, do: first, else: id + 1

    if MapSet.member?(reserved, next) or MapSet.member?(used, next),
      do: probe(next, range, reserved, used),
      else: next
  end
end
