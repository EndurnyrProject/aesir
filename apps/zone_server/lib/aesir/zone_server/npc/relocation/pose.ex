defmodule Aesir.ZoneServer.Npc.Relocation.Pose do
  @moduledoc "Coordinate and heading conversions for an instantaneous placement change."
  alias Aesir.ZoneServer.Map.MapData
  @type t :: {integer(), integer(), byte()}

  @doc "Narrow coordinates to signed shorts before bounding them, without a walkability check."
  @spec next(t(), integer(), integer(), integer() | nil, MapData.t()) :: t()
  def next({_, _, dir}, x, y, heading, %MapData{xs: xs, ys: ys}) do
    {coordinate(x, xs), coordinate(y, ys), facing(dir, heading)}
  end

  defp coordinate(value, size) do
    <<short::signed-16>> = <<value::16>>
    short |> max(0) |> min(size - 1)
  end

  @doc "Retain the current heading or store the signed remainder as a byte."
  @spec facing(byte(), integer() | nil) :: byte()
  def facing(dir, nil), do: dir

  def facing(_, heading) do
    <<dir>> = <<rem(heading, 8)>>
    dir
  end
end
