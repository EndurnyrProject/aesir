defmodule Aesir.ZoneServer.Mmo.Skill.ForcedMovement do
  @moduledoc """
  An instant self-move a skill stages before its cast commits, planned with the
  reference's siege gate and path check.

  `checkpath` is false for an unchecked move (`path: :none`), and `then` lists
  the steps the session runs, in order, after the caster lands. A warp fired
  by the landing drops every step and, with `fail_on_warp`, reports the skill
  as failed to the caster; with `run_steps_after_warp` the warp relocates the
  caster at once and the steps still run. A warp fired by a later status end
  drops nothing. An `in_place` directive does not move the caster: the
  session runs only its steps.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @typedoc """
  How the destination must be reached: `:hard` an A* walk around obstacles,
  `:easy` the straight walk (diagonal first, then straight), `:line` every
  cell on the straight line, `:none` no cell or path check.
  """
  @type path :: :hard | :easy | :line | :none

  @typedoc "`:siege` refuses the move on battleground and GvG maps and under Root Twist."
  @type gate :: :none | :siege

  @typedoc "A post-landing step: end a status, or run a module's movement step."
  @type step :: {:end_status, atom()} | {:call, module(), term()}

  typedstruct enforce: true do
    field :map_name, String.t()
    field :x, integer()
    field :y, integer()
    field :checkpath, boolean(), default: true
    field :then, [step()], default: []
    field :fail_on_warp, boolean(), default: false
    field :run_steps_after_warp, boolean(), default: false
    field :in_place, boolean(), default: false
  end

  @doc """
  Plans a self-move of `caster` to `{x, y}`.

  Options: `path:` (required, see `t:path/0`) and `gate:` (default `:none`).
  The gate refuses with `:restricted` before any cell is read; a checked path
  refuses with `:unreachable` when the destination is not passable or the path
  does not reach it.
  """
  @spec plan(PlayerState.t() | MobState.t(), integer(), integer(), keyword()) ::
          {:ok, t()} | {:error, :restricted | :unreachable}
  def plan(%{map_name: map, x: from_x, y: from_y} = caster, x, y, opts) do
    path = Keyword.fetch!(opts, :path)

    with :ok <- gate(caster, Keyword.get(opts, :gate, :none)),
         :ok <- reach(map, {from_x, from_y}, {x, y}, path) do
      {:ok, %__MODULE__{map_name: map, x: x, y: y, checkpath: path != :none}}
    end
  end

  @doc """
  The caster after a refused plan: an unreachable destination still stops its
  walk and its attack, as the move does before checking the path; a restricted
  move is refused before that and leaves the caster as it is.
  """
  @spec refused(caster, :restricted | :unreachable) :: caster
        when caster: PlayerState.t() | MobState.t()
  def refused(%PlayerState{} = caster, :unreachable),
    do: caster |> PlayerState.stop_walking() |> PlayerState.stop_attack()

  def refused(%MobState{} = caster, :unreachable),
    do: caster |> MobState.stop_movement() |> MobState.stop_attack()

  def refused(caster, :restricted), do: caster

  defp gate(_caster, :none), do: :ok

  defp gate(%{map_name: map} = caster, :siege) do
    if MapFlags.get(map, :battleground) or MapFlags.gvg2?(map) or root_twisted?(caster),
      do: {:error, :restricted},
      else: :ok
  end

  defp root_twisted?(%PlayerState{character_id: id}),
    do: StatusStorage.has_status?(:player, id, :sc_sv_roottwist)

  defp root_twisted?(%MobState{instance_id: id}),
    do: StatusStorage.has_status?(:mob, id, :sc_sv_roottwist)

  defp reach(_map, _from, _to, :none), do: :ok

  defp reach(map, from, {x, y} = to, path) do
    if Cell.traversable?(map, x, y) and path_clear?(map, from, to, path),
      do: :ok,
      else: {:error, :unreachable}
  end

  defp path_clear?(map, from, to, :line), do: LineOfSight.passable?(map, from, to)

  defp path_clear?(map, from, to, path) do
    match?(
      {:ok, _cells},
      Pathfinding.find_path(MapCache.get!(map), from, to, easy: path == :easy, cells: :noreach)
    )
  end
end
