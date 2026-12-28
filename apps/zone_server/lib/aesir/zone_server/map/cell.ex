defmodule Aesir.ZoneServer.Map.Cell do
  @moduledoc "Read facade for immutable GAT terrain and dynamic source contributions."

  import Aesir.ZoneServer.EtsTable, only: [table_for: 1]

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.Owner

  @uint32_max 0xFFFF_FFFF

  defmodule WaterSource do
    @moduledoc "A Water Ball source and whether it is permanent terrain or a consumable cell."

    use TypedStruct

    @typedoc """
    `cell_id` is nil for permanent `:base` water; `cell_ids` lists every
    consumable skill-unit cell (Deluge, Hidden Water) on the coordinate, and
    `terrain` tells whether map water lies beneath them.
    """
    typedstruct do
      field :origin, :base | :skill_unit | :water_ball, enforce: true
      field :cell_id, non_neg_integer() | nil, enforce: true
      field :cell_ids, [non_neg_integer()], default: []
      field :terrain, boolean(), default: false
    end
  end

  @type contribution :: %{
          optional(:blocks_movement) => boolean(),
          optional(:blocks_projectiles) => boolean(),
          optional(:consumable_water) => non_neg_integer() | {:water_ball, non_neg_integer()},
          optional(:exclusive) => boolean(),
          optional(:icewall) => boolean()
        }

  @doc "Adds or replaces one source-owned terrain contribution."
  @spec put(String.t(), integer(), integer(), atom(), non_neg_integer(), keyword()) :: :ok
  def put(map_name, x, y, source_kind, source_id, traits)
      when is_binary(map_name) and is_integer(x) and x >= 0 and is_integer(y) and y >= 0 and
             is_atom(source_kind) and is_integer(source_id) and source_id >= 0 do
    map_name = owned_map_name(map_name)
    contribution = Map.new(traits)
    validate_contribution!(contribution)
    key = {map_name, x, y, source_kind, source_id}

    transaction(fn ->
      write_contribution(key, source_kind, source_id, map_name, x, y, contribution)
      :ok
    end)
  end

  @doc "Merges traits into a source-owned terrain contribution."
  @spec put_traits(String.t(), integer(), integer(), atom(), non_neg_integer(), keyword()) :: :ok
  def put_traits(map_name, x, y, source_kind, source_id, traits)
      when is_binary(map_name) and is_integer(x) and x >= 0 and is_integer(y) and y >= 0 and
             is_atom(source_kind) and is_integer(source_id) and source_id >= 0 do
    map_name = owned_map_name(map_name)
    key = {map_name, x, y, source_kind, source_id}

    transaction(fn ->
      merged = Map.merge(current_contribution(key), Map.new(traits))
      validate_contribution!(merged)
      write_contribution(key, source_kind, source_id, map_name, x, y, merged)
      :ok
    end)
  end

  @doc "Removes trait keys from a source-owned contribution, deleting it when it empties."
  @spec remove_traits(String.t(), integer(), integer(), atom(), non_neg_integer(), [atom()]) ::
          :ok
  def remove_traits(map_name, x, y, source_kind, source_id, keys)
      when is_binary(map_name) and is_integer(x) and x >= 0 and is_integer(y) and y >= 0 and
             is_atom(source_kind) and is_integer(source_id) and source_id >= 0 do
    map_name = owned_map_name(map_name)
    key = {map_name, x, y, source_kind, source_id}

    transaction(fn ->
      apply_traits_removal(
        key,
        current_contribution(key),
        keys,
        source_kind,
        source_id,
        map_name,
        x,
        y
      )

      :ok
    end)
  end

  defp apply_traits_removal(key, contribution, keys, source_kind, source_id, map_name, x, y) do
    case Map.drop(contribution, keys) do
      remaining when map_size(remaining) == 0 ->
        delete_contribution(key, source_kind, source_id, map_name, x, y)

      remaining ->
        write_contribution(key, source_kind, source_id, map_name, x, y, remaining)
    end
  end

  @doc "Removes one contribution without changing the immutable base GAT cell."
  @spec delete(String.t(), integer(), integer(), atom(), non_neg_integer()) :: :ok
  def delete(map_name, x, y, source_kind, source_id) do
    map_name
    |> owned_map_name()
    |> delete_at(x, y, source_kind, source_id)
  end

  @doc "Removes every contribution owned by one source."
  @spec delete_source(atom(), non_neg_integer()) :: :ok
  def delete_source(source_kind, source_id) do
    transaction(fn -> delete_source_now(source_kind, source_id) end)
  end

  @doc "Clears runtime terrain before manager reconciliation after a restart."
  @spec clear() :: :ok
  def clear do
    transaction(fn ->
      :ets.delete_all_objects(table_for(:dynamic_cell_contributions))
      :ets.delete_all_objects(table_for(:dynamic_cell_source_index))
      :ets.delete_all_objects(table_for(:dynamic_cell_coordinate_index))
      :ok
    end)
  end

  @doc "Removes every contribution on one map."
  @spec clear_map(String.t()) :: :ok
  def clear_map(map_name) do
    map_name = canonical_map_name(map_name)

    transaction(fn ->
      table_for(:dynamic_cell_contributions)
      |> :ets.match_object({{map_name, :_, :_, :_, :_}, :_})
      |> Enum.each(fn {{^map_name, x, y, source_kind, source_id} = key, _contribution} ->
        delete_contribution(key, source_kind, source_id, map_name, x, y)
      end)

      :ok
    end)
  end

  @doc "Removes sources of a kind that are absent from the authoritative source IDs."
  @spec prune_source_kind(atom(), [non_neg_integer()]) :: :ok
  def prune_source_kind(source_kind, source_ids) do
    retained = MapSet.new(source_ids)

    transaction(fn ->
      table_for(:dynamic_cell_source_index)
      |> :ets.match_object({{source_kind, :_}, :_})
      |> Enum.map(fn {{^source_kind, source_id}, _key} -> source_id end)
      |> Enum.uniq()
      |> Enum.reject(&MapSet.member?(retained, &1))
      |> Enum.each(&delete_source_now(source_kind, &1))

      :ok
    end)
  end

  @doc "Returns whether a cell permits traversal after all contributions are applied."
  @spec traversable?(String.t(), integer(), integer()) :: boolean()
  def traversable?(map_name, x, y) do
    map_name = owned_map_name(map_name)

    base?(map_name, x, y, &MapData.walkable?/3) and
      not Enum.any?(contributions(map_name, x, y), &Map.get(&1, :blocks_movement, false))
  end

  @doc "Returns whether base terrain or any contribution blocks projectiles."
  @spec blocks_projectiles?(String.t(), integer(), integer()) :: boolean()
  def blocks_projectiles?(map_name, x, y) do
    map_name = owned_map_name(map_name)

    case MapCache.get(map_name) do
      {:ok, %MapData{xs: xs, ys: ys}} when x < 0 or y < 0 or x >= xs - 1 or y >= ys - 1 ->
        false

      {:ok, %MapData{} = map} ->
        MapData.blocks_projectile?(map, x, y) or
          Enum.any?(contributions(map_name, x, y), &Map.get(&1, :blocks_projectiles, false))

      _ ->
        true
    end
  end

  @doc """
  Returns whether a single-cell step from `from` to `to` is traversable.

  A diagonal step additionally requires both orthogonal side cells to be
  traversable: a unit may not slip between two diagonally-adjacent blocked
  cells (e.g. a diagonal Ice Wall).
  """
  @spec step_traversable?(String.t(), {integer(), integer()}, {integer(), integer()}) ::
          boolean()
  def step_traversable?(map_name, {from_x, from_y}, {to_x, to_y}) do
    dx = to_x - from_x
    dy = to_y - from_y

    traversable?(map_name, to_x, to_y) and
      (dx == 0 or dy == 0 or
         (traversable?(map_name, from_x + dx, from_y) and
            traversable?(map_name, from_x, from_y + dy)))
  end

  @doc "Returns whether a skill-unit may be placed on base terrain."
  @spec placeable?(String.t(), integer(), integer()) :: boolean()
  def placeable?(map_name, x, y) do
    map_name
    |> owned_map_name()
    |> base?(x, y, &MapData.walkable?/3)
  end

  @doc "Returns a random traversable cell within the map's bounds."
  @spec random_traversable(String.t(), integer()) ::
          {:ok, {non_neg_integer(), non_neg_integer()}} | {:error, :no_walkable_cell | :not_found}
  def random_traversable(map_name, max_attempts \\ 100)

  def random_traversable(_map_name, max_attempts)
      when not is_integer(max_attempts) or max_attempts <= 0,
      do: {:error, :no_walkable_cell}

  def random_traversable(map_name, max_attempts) do
    map_name = owned_map_name(map_name)

    with {:ok, %MapData{xs: xs, ys: ys}} <- MapCache.get(map_name) do
      random_traversable(map_name, xs, ys, max_attempts)
    end
  end

  @doc """
  Tries 50 random inland cells, returning `:error` when none is traversable
  or the map is not loaded. Small maps sample a reversed 15-cell edge range.
  """
  @spec random_traversable_inland(String.t()) :: {:ok, {integer(), integer()}} | :error
  def random_traversable_inland(map_name) do
    map_name = owned_map_name(map_name)

    case MapCache.get(map_name) do
      {:ok, %MapData{xs: xs, ys: ys}} ->
        Enum.find_value(1..50, :error, fn _try -> inland_cell(map_name, xs, ys) end)

      _missing ->
        :error
    end
  end

  defp inland_cell(map_name, xs, ys) do
    {x, y} =
      {Enum.random(min(15, xs - 16)..max(15, xs - 16)),
       Enum.random(min(15, ys - 16)..max(15, ys - 16))}

    if x >= 5 and x <= xs - 5 and y >= 5 and y <= ys - 5 and
         traversable?(map_name, x, y),
       do: {:ok, {x, y}}
  end

  @doc """
  Returns a random traversable cell within `range` cells of `center` on each
  axis, other than `center` itself and at least five cells inside the map
  edge, trying 50 times; `center` when none was found. A cell `accept?`
  refuses spends its try like any other rejected cell.
  """
  @spec random_traversable_near(
          String.t(),
          {integer(), integer()},
          pos_integer(),
          ({integer(), integer()} -> boolean())
        ) :: {integer(), integer()}
  def random_traversable_near(map_name, center, range, accept? \\ fn _cell -> true end) do
    map_name = owned_map_name(map_name)

    case MapCache.get(map_name) do
      {:ok, %MapData{xs: xs, ys: ys}} ->
        random_near(map_name, center, range, {xs, ys}, accept?, 50)

      _missing ->
        center
    end
  end

  defp random_near(_map_name, center, _range, _size, _accept?, 0), do: center

  defp random_near(map_name, {cx, cy} = center, range, {xs, ys} = size, accept?, tries) do
    x = cx - range - 1 + :rand.uniform(2 * range + 1)
    y = cy - range - 1 + :rand.uniform(2 * range + 1)

    cond do
      {x, y} == center ->
        random_near(map_name, center, range, size, accept?, tries - 1)

      x < 5 or x > xs - 5 or y < 5 or y > ys - 5 ->
        random_near(map_name, center, range, size, accept?, tries - 1)

      traversable?(map_name, x, y) and accept?.({x, y}) ->
        {x, y}

      true ->
        random_near(map_name, center, range, size, accept?, tries - 1)
    end
  end

  @doc "Returns whether an active terrain contribution blocks movement at a cell."
  @spec dynamically_blocked?(String.t(), integer(), integer()) :: boolean()
  def dynamically_blocked?(map_name, x, y) do
    map_name
    |> owned_map_name()
    |> contributions(x, y)
    |> Enum.any?(&Map.get(&1, :blocks_movement, false))
  end

  @doc "Returns whether an active terrain contribution marks the cell as an icewall fence."
  @spec icewall?(String.t(), integer(), integer()) :: boolean()
  def icewall?(map_name, x, y) do
    map_name
    |> owned_map_name()
    |> contributions(x, y)
    |> Enum.any?(&Map.get(&1, :icewall, false))
  end

  @doc "Returns a permanent, temporary, or Water Ball token source at the cell."
  @spec water_source(String.t(), integer(), integer()) :: WaterSource.t() | nil
  def water_source(map_name, x, y) do
    map_name = owned_map_name(map_name)

    case base_map(map_name, x, y) do
      nil ->
        nil

      map ->
        water_source_for_map(map_name, x, y, map)
    end
  end

  @doc "Returns whether an exclusive terrain contribution owns the coordinate."
  @spec exclusive_contribution?(String.t(), integer(), integer()) :: boolean()
  def exclusive_contribution?(map_name, x, y) do
    map_name = owned_map_name(map_name)

    Enum.any?(contributions(map_name, x, y), &Map.get(&1, :exclusive, false))
  end

  defp contributions(map_name, x, y) do
    contribution_table = table_for(:dynamic_cell_contributions)

    :ets.lookup(table_for(:dynamic_cell_coordinate_index), {map_name, x, y})
    |> Enum.flat_map(fn {_coordinate, key} ->
      case :ets.lookup(contribution_table, key) do
        [{^key, contribution}] -> [contribution]
        [] -> []
      end
    end)
  end

  defp random_traversable(_map_name, _xs, _ys, 0), do: {:error, :no_walkable_cell}

  defp random_traversable(map_name, xs, ys, attempts) do
    x = :rand.uniform(xs) - 1
    y = :rand.uniform(ys) - 1

    if traversable?(map_name, x, y) do
      {:ok, {x, y}}
    else
      random_traversable(map_name, xs, ys, attempts - 1)
    end
  end

  defp base?(map_name, x, y, predicate, fallback \\ false) do
    case MapCache.get(map_name) do
      {:ok, %MapData{} = map} -> predicate.(map, x, y)
      _ -> fallback
    end
  end

  defp water_source_for_map(map_name, x, y, map) do
    sources = contributions(map_name, x, y) |> Enum.map(&Map.get(&1, :consumable_water))
    cell_ids = Enum.filter(sources, &is_integer/1)
    token = Enum.find(sources, &match?({:water_ball, _}, &1))

    cond do
      cell_ids != [] ->
        %WaterSource{
          origin: :skill_unit,
          cell_id: hd(cell_ids),
          cell_ids: cell_ids,
          terrain: MapData.water?(map, x, y)
        }

      MapData.water?(map, x, y) ->
        %WaterSource{origin: :base, cell_id: nil}

      token ->
        %WaterSource{origin: :water_ball, cell_id: elem(token, 1)}

      true ->
        nil
    end
  end

  defp delete_at(map_name, x, y, source_kind, source_id) do
    key = {map_name, x, y, source_kind, source_id}

    transaction(fn ->
      delete_contribution(key, source_kind, source_id, map_name, x, y)
      :ok
    end)
  end

  defp delete_source_now(source_kind, source_id) do
    table_for(:dynamic_cell_source_index)
    |> :ets.lookup({source_kind, source_id})
    |> Enum.each(fn {{^source_kind, ^source_id}, key} ->
      :ets.delete(table_for(:dynamic_cell_contributions), key)
      :ets.delete_object(table_for(:dynamic_cell_source_index), {{source_kind, source_id}, key})
      {map_name, x, y, ^source_kind, ^source_id} = key
      :ets.delete_object(table_for(:dynamic_cell_coordinate_index), {{map_name, x, y}, key})
    end)

    :ok
  end

  defp current_contribution(key) do
    case :ets.lookup(table_for(:dynamic_cell_contributions), key) do
      [{^key, contribution}] -> contribution
      [] -> %{}
    end
  end

  defp write_contribution(key, source_kind, source_id, map_name, x, y, contribution) do
    :ets.insert(table_for(:dynamic_cell_contributions), {key, contribution})
    :ets.insert(table_for(:dynamic_cell_source_index), {{source_kind, source_id}, key})
    :ets.insert(table_for(:dynamic_cell_coordinate_index), {{map_name, x, y}, key})
    :ok
  end

  defp delete_contribution(key, source_kind, source_id, map_name, x, y) do
    :ets.delete(table_for(:dynamic_cell_contributions), key)
    :ets.delete_object(table_for(:dynamic_cell_source_index), {{source_kind, source_id}, key})
    :ets.delete_object(table_for(:dynamic_cell_coordinate_index), {{map_name, x, y}, key})
    :ok
  end

  defp base_map(map_name, x, y) do
    with {:ok, %MapData{} = map} <- MapCache.get(map_name),
         cell when not is_nil(cell) <- MapData.get_cell(map, x, y) do
      map
    else
      _ -> nil
    end
  end

  defp canonical_map_name(map_name), do: String.replace_suffix(map_name, ".gat", "")

  # The name of a map whose cells are read or written: it must run on this node.
  defp owned_map_name(map_name) do
    :ok = Owner.ensure_local!(map_name)
    canonical_map_name(map_name)
  end

  defp transaction(fun) do
    :global.trans({__MODULE__, table_for(:dynamic_cell_contributions)}, fun, [node()])
  end

  defp validate_contribution!(contribution) do
    unless Map.keys(contribution) --
             [:blocks_movement, :blocks_projectiles, :consumable_water, :exclusive, :icewall] ==
             [] and
             is_boolean(Map.get(contribution, :blocks_movement, false)) and
             is_boolean(Map.get(contribution, :blocks_projectiles, false)) and
             is_boolean(Map.get(contribution, :exclusive, false)) and
             is_boolean(Map.get(contribution, :icewall, false)) and
             valid_consumable_water?(Map.get(contribution, :consumable_water)) do
      raise ArgumentError, "invalid dynamic terrain contribution"
    end
  end

  defp valid_consumable_water?(nil), do: true
  defp valid_consumable_water?(cell_id) when cell_id in 1..@uint32_max, do: true
  defp valid_consumable_water?({:water_ball, cell_id}) when cell_id in 1..@uint32_max, do: true
  defp valid_consumable_water?(_value), do: false
end
