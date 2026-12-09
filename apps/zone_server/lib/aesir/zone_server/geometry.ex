defmodule Aesir.ZoneServer.Geometry do
  @moduledoc """
  Utility module for spatial calculations and grid operations.
  Pure functions for geometry, direction, and cell calculations.
  """

  @doc """
  Calculates direction from one point to another.
  Returns a direction value from 0-7 representing the RO network direction
  convention (`enum directions` in rAthena's `path.hpp`):
  - 0: North
  - 1: Northwest
  - 2: West
  - 3: Southwest
  - 4: South
  - 5: Southeast
  - 6: East
  - 7: Northeast

  This is the value carried by the wire `dir` field, so it matches NPC facing
  (raw rAthena script values) without conversion.
  """
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  def calculate_direction(from_x, from_y, to_x, to_y) do
    dx = to_x - from_x
    dy = to_y - from_y

    cond do
      dx == 0 and dy < 0 -> 4
      dx > 0 and dy < 0 -> 5
      dx > 0 and dy == 0 -> 6
      dx > 0 and dy > 0 -> 7
      dx == 0 and dy > 0 -> 0
      dx < 0 and dy > 0 -> 1
      dx < 0 and dy == 0 -> 2
      dx < 0 and dy < 0 -> 3
      true -> 0
    end
  end

  @facing_delta %{
    0 => {0, 1},
    1 => {-1, 1},
    2 => {-1, 0},
    3 => {-1, -1},
    4 => {0, -1},
    5 => {1, -1},
    6 => {1, 0},
    7 => {1, 1}
  }

  @doc """
  The unit `{dx, dy}` step a unit facing `dir` looks toward, the inverse of
  `calculate_direction/4`.
  """
  @spec facing_delta(0..7) :: {-1..1, -1..1}
  def facing_delta(dir), do: Map.fetch!(@facing_delta, dir)

  @doc """
  The 8-way unit step toward `{dx, dy}` uses rAthena's directional sectors:
  a cardinal direction covers every offset within a 1:3 slope of its axis, a
  diagonal the rest. A zero offset is east, the default for leftward knockback.

  `y` grows northward.
  """
  @spec sector_step(integer(), integer()) :: {-1..1, -1..1}
  def sector_step(0, 0), do: {1, 0}

  def sector_step(dx, dy) when dx >= 0 and dy >= 0 do
    cond do
      dx >= dy * 3 -> {1, 0}
      dx * 3 < dy -> {0, 1}
      true -> {1, 1}
    end
  end

  def sector_step(dx, dy) when dx >= 0 and dy <= 0 do
    cond do
      dx >= -dy * 3 -> {1, 0}
      dx * 3 < -dy -> {0, -1}
      true -> {1, -1}
    end
  end

  def sector_step(dx, dy) when dx <= 0 and dy <= 0 do
    cond do
      dx * 3 >= dy -> {0, -1}
      dx < dy * 3 -> {-1, 0}
      true -> {-1, -1}
    end
  end

  def sector_step(dx, dy) do
    cond do
      -dx * 3 <= dy -> {0, 1}
      -dx > dy * 3 -> {-1, 0}
      true -> {-1, 1}
    end
  end

  @doc """
  The direction a unit at `from` faces toward `to`, by the `sector_step/2`
  sectors; the same cell faces east.
  """
  @spec facing({integer(), integer()}, {integer(), integer()}) :: 0..7
  def facing({from_x, from_y}, {to_x, to_y}) do
    {dx, dy} = sector_step(to_x - from_x, to_y - from_y)
    calculate_direction(0, 0, dx, dy)
  end

  @doc """
  Circular distance, in 45-degree dir-steps, between two 8-way directions.

  Both directions use the 0-7 RO network convention from
  `calculate_direction/4`. The result is `0..4`: `0` when the two face the same
  way, `4` when they are diametrically opposite. Wrapping across the 0/7 seam is
  handled, so directions `0` and `7` differ by one step, not seven.
  """
  @spec direction_difference(0..7, 0..7) :: 0..4
  def direction_difference(dir_a, dir_b) do
    diff = abs(dir_a - dir_b)
    min(diff, 8 - diff)
  end

  @doc """
  Reports whether `attacker` is within the target's three-direction rear arc.

  The approach direction is calculated from the target to the attacker, then
  compared with the direction opposite the target's facing. The rear arc
  includes the directly opposite direction and its adjacent diagonals.

  `attacker` must expose integer `:x`/`:y`; `target` must additionally expose an
  integer `:dir` (0..7). Typed loosely as `map()` so live unit structs
  (`PlayerState`/`MobState`) resolved generically as `struct()` are accepted.
  """
  @spec behind?(map(), map()) :: boolean()
  def behind?(
        %{x: attacker_x, y: attacker_y},
        %{x: target_x, y: target_y, dir: target_dir}
      ) do
    approach_direction = calculate_direction(target_x, target_y, attacker_x, attacker_y)
    rear_direction = rem(target_dir + 4, 8)

    direction_difference(approach_direction, rear_direction) <= 1
  end

  @doc """
  Calculates Chebyshev distance between two points.
  This is the correct distance for tile-based games like Ragnarok Online,
  where diagonal movement is allowed and counts as 1 cell distance.

  Also known as "chess king distance" or "maximum metric".
  """
  def chebyshev_distance(x1, y1, x2, y2) do
    max(abs(x2 - x1), abs(y2 - y1))
  end

  @doc """
  The circular distance the client measures a player's reach with: the
  straight-line length less a tenth of a cell, truncated (so a straight line of
  `n` cells counts `n - 1`). Never negative.
  """
  @spec client_distance(integer(), integer(), integer(), integer()) :: non_neg_integer()
  def client_distance(x1, y1, x2, y2) do
    dx = x2 - x1
    dy = y2 - y1
    trunc(max(:math.sqrt(dx * dx + dy * dy) - 0.1, 0.0))
  end

  @doc """
  Checks if a point is within tile-based range using Chebyshev distance.
  This is the correct range check for Ragnarok Online tile-based movement.
  """
  def in_tile_range?(x1, y1, x2, y2, range) do
    chebyshev_distance(x1, y1, x2, y2) <= range
  end

  @doc """
  Returns every grid cell on the straight line from `{x1, y1}` to `{x2, y2}`,
  inclusive of both endpoints, ordered from start to end.

  Uses Bresenham's line algorithm, so diagonal lines step one cell at a time
  with no gaps. Useful for skills that pierce through every enemy standing
  between the caster and a target cell.

  This rasterization intentionally does not match `Map.LineOfSight`'s weighted
  walk: on shallow slopes the two visit different cells. This one selects hit
  targets; `LineOfSight` answers obstruction queries. Do not assume "on the
  line" means the same set of cells in both.
  """
  @spec line_cells(integer(), integer(), integer(), integer()) :: [{integer(), integer()}]
  def line_cells(x1, y1, x2, y2) do
    dx = abs(x2 - x1)
    dy = abs(y2 - y1)
    sx = if x1 < x2, do: 1, else: -1
    sy = if y1 < y2, do: 1, else: -1

    line_cells({x1, y1}, {x2, y2}, {dx, dy}, {sx, sy}, dx - dy, [])
  end

  @doc """
  Cells in an eight-direction lane of `length` rows and half-width `width`,
  starting `offset` rows out from the origin toward `{tx, ty}`.

  The direction is the nearest of the eight, with the reference's uneven
  boundaries on the western half; aiming at the origin's own cell faces east.
  A diagonal lane counts its rows in half-tiles, so consecutive offsets tile
  the lane without gaps or overlap.
  """
  @spec path_cells(
          {integer(), integer()},
          {integer(), integer()},
          pos_integer(),
          non_neg_integer(),
          non_neg_integer()
        ) ::
          MapSet.t({integer(), integer()})
  def path_cells({ox, oy}, {tx, ty}, length, width, offset \\ 0)
      when length > 0 and width >= 0 and offset >= 0 do
    step = lane_step(tx - ox, ty - oy)

    step
    |> lane_offsets(length, width, offset)
    |> MapSet.new(fn {x, y} -> {ox + x, oy + y} end)
  end

  defp lane_step(0, 0), do: {1, 0}

  defp lane_step(dx, dy) when dx >= 0 and dy >= 0 do
    cond do
      dx >= dy * 3 -> {1, 0}
      dx * 3 < dy -> {0, 1}
      true -> {1, 1}
    end
  end

  defp lane_step(dx, dy) when dx >= 0 do
    cond do
      dx >= -dy * 3 -> {1, 0}
      dx * 3 < -dy -> {0, -1}
      true -> {1, -1}
    end
  end

  defp lane_step(dx, dy) when dy <= 0 do
    cond do
      dx * 3 >= dy -> {0, -1}
      dx < dy * 3 -> {-1, 0}
      true -> {-1, -1}
    end
  end

  defp lane_step(dx, dy) do
    cond do
      -dx * 3 <= dy -> {0, 1}
      -dx > dy * 3 -> {-1, 0}
      true -> {-1, 1}
    end
  end

  defp lane_offsets({sx, sy}, length, width, offset) when sx == 0 or sy == 0 do
    for along <- offset..(offset + length - 1), across <- -width..width do
      {along * sx - across * sy, along * sy + across * sx}
    end
  end

  defp lane_offsets({sx, sy}, length, width, offset) do
    {offset, length} = if offset > 0, do: {2 * offset - 1, length + 1}, else: {0, length}
    first = div(offset, 2)
    last = first + length - 1

    for rx <- (first - width)..(last + width),
        ry <- (first - width)..(last + width),
        rx + ry >= offset,
        rx + ry <= 2 * last,
        abs(rx - ry) <= 2 * width do
      {rx * sx, ry * sy}
    end
  end

  defp line_cells({x, y}, {x2, y2}, _delta, _step, _err, acc) when x == x2 and y == y2 do
    Enum.reverse([{x, y} | acc])
  end

  defp line_cells({x, y}, {x2, y2}, {dx, dy} = delta, {sx, sy} = step, err, acc) do
    acc = [{x, y} | acc]
    e2 = 2 * err
    {x, err} = if e2 > -dy, do: {x + sx, err - dy}, else: {x, err}
    {y, err} = if e2 < dx, do: {y + sy, err + dx}, else: {y, err}

    line_cells({x, y}, {x2, y2}, delta, step, err, acc)
  end
end
