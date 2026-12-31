defmodule Aesir.ZoneServer.Map.Destination do
  @moduledoc """
  What a warp has to know about the cell it goes to, read on the node that runs
  the destination map.

  A node's shared tables hold only the maps it runs, so a player leaves its old
  map with these answers alone and never reads the destination itself. They
  cover the departure only: what happens on arrival reads the live state of the
  node the player arrives on.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Skill.UseRestrictions
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Rules

  @fallback_radius 5

  typedstruct enforce: true do
    field :map, String.t()
    field :x, integer()
    field :y, integer()
    # The node that answered, which runs the map.
    field :node, node()
    # Whether an open shop may stand on the cell.
    field :vending, UseRestrictions.vending_verdict()
    # Whether the map is a castle of the player's guild.
    field :castle_regen?, boolean()
    field :endure_allowed?, boolean()
  end

  @doc """
  Describes the landing at `{x, y}` of `map` for a player of `guild_id`.

  A blocked cell is replaced by the nearest walkable one, searched ring by ring
  up to `#{@fallback_radius}` cells away (Chebyshev distance): real warp data and
  save points occasionally name a slightly-off cell. With none in reach the
  player still lands on the cell asked for. Every other answer is about the
  cell the player lands on.

  A node that is stopping can still be listed as running the map after its
  tables are gone; it answers `{:error, :map_unavailable}`.
  """
  @spec describe(String.t(), integer(), integer(), non_neg_integer() | nil) ::
          {:ok, t()} | {:error, :map_not_found | :map_unavailable}
  def describe(map, x, y, guild_id) do
    case MapCache.get(map) do
      {:ok, _map_data} ->
        {x, y} = landing_cell(map, x, y)

        {:ok,
         %__MODULE__{
           map: map,
           x: x,
           y: y,
           node: node(),
           vending: UseRestrictions.vending_location(map, x, y),
           castle_regen?: CastleStore.owned_by_guild?(map, guild_id),
           endure_allowed?: Rules.status_allowed?(:sc_endure, map)
         }}

      {:error, :not_found} ->
        {:error, :map_not_found}
    end
  rescue
    error in ArgumentError ->
      # Only a table that is gone; any other argument error is a bug.
      case __STACKTRACE__ do
        [{:ets, _function, _args, _location} | _callers] -> {:error, :map_unavailable}
        stacktrace -> reraise error, stacktrace
      end
  end

  defp landing_cell(map, x, y) do
    0..@fallback_radius
    |> Stream.flat_map(&ring_cells(x, y, &1))
    |> Enum.find({x, y}, fn {cx, cy} -> Cell.traversable?(map, cx, cy) end)
  end

  defp ring_cells(x, y, radius) do
    for dy <- -radius..radius,
        dx <- -radius..radius,
        max(abs(dx), abs(dy)) == radius do
      {x + dx, y + dy}
    end
  end
end
