defmodule Aesir.ZoneServer.Mmo.Combat.Knockback do
  @moduledoc """
  Collision-aware, session-owned combat displacement.

  This module computes a landing cell from the current spatial snapshot. The
  target session validates that snapshot and owns movement commitment and
  publication.
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.Survival
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell, as: SkillUnitCell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @type result :: :ok | {:ok, {integer(), integer()}} | {:error, atom()}

  @type skill_result :: %{
          hit?: boolean(),
          target_survives?: boolean(),
          coma?: boolean()
        }

  @type target_type :: :player | :mob | :homunculus | :skill_unit

  @type skill_options :: [
          base_distance: non_neg_integer(),
          origin: {integer(), integer()} | nil,
          native_enabled: boolean(),
          native_target_types: [target_type()],
          native_requires_survival: boolean(),
          equipment_blow: boolean(),
          knockback_direction: 0..7
        ]

  @doc """
  Combines a landed named skill's native and equipment knockback distances.

  Native conditions gate only `base_distance`. The final signed sum is floored
  at zero before one collision-aware, target-owned displacement request.
  `equipment_blow: false` drops the equipment distance too, for a skill whose
  hit carries no knockback at all.
  """
  @spec skill(Combatant.t(), Combatant.t(), pos_integer(), skill_result(), skill_options()) ::
          result()
  def skill(attacker, target, skill_id, skill_result, opts \\ []) do
    distance =
      max(
        0,
        native_distance(target, skill_result, opts) +
          equipment_distance(attacker, skill_id, opts)
      )

    case {target.unit_type, opts[:observer]} do
      {:mob, {_, _}} ->
        from = displacement_origin(attacker, opts)

        request_blow(
          :mob,
          target.unit_id,
          from,
          distance,
          Keyword.take(opts, [:stamp, :observer])
        )

      _ ->
        request_skill_displacement(skill_result, attacker, target, distance, opts)
    end
  end

  @doc """
  Requests collision-aware movement away from `{from_x, from_y}`.

  `offensive: false` marks a self-push, which bypasses siege and battleground
  restrictions. Only a self-push can also set `ignore_knockback_gear: true`
  to bypass the player's no-knockback equipment.

  `opts[:source_boss?]` marks the push as coming from a boss: a pre-renewal
  Basilica caster resists every other source. `opts[:position]` names the cell
  the unit stands on when the caller already requested an earlier push of it in
  the same synchronous sequence that has not landed yet (the target session
  applies queued pushes in order, each validated against its expected cell).
  `opts[:direction]` fixes the 0..7 direction the unit moves toward, whichever
  side of `{from_x, from_y}` it stands on.

  `skill_unit_landing: :confirmed` waits for the owning manager to finish moving
  a skill unit and returns its live cell before the caller scans for collisions.
  Character pushes always return the requested landing without waiting.

  A push of at least one cell that the unit does not resist reaches its
  session even when a wall leaves it no cell to move to: the session then only
  stops its walk. A skill unit a wall holds is left alone.
  """
  @spec knockback(atom(), integer(), integer(), integer(), non_neg_integer(), keyword()) ::
          result()
  def knockback(unit_type, unit_id, from_x, from_y, distance, opts \\ [])

  def knockback(unit_type, unit_id, from_x, from_y, distance, opts) do
    with {:ok, {x, y, map_name}} <- current_position(unit_type, unit_id, opts),
         {:ok, {module, state, pid}} <- displacement_owner(unit_type, unit_id),
         :ok <- ensure_living(state),
         {:ok, _map} <- MapCache.get(map_name) do
      if distance == 0 or blown_immune?({unit_type, unit_id}, map_name, module, state, opts) do
        {:ok, {x, y}}
      else
        {dx, dy} = push_step(opts, {x, y}, {from_x, from_y})
        destination = blow_path(map_name, x, y, dx, dy, distance)
        request_knockback(unit_type, unit_id, pid, {x, y, map_name}, destination, opts)
      end
    end
  end

  @doc """
  Asks the unit's own session to push it `distance` cells away from `from`,
  with `knockback/6`'s direction, collision and immunity rules
  (`opts[:source_boss?]`), starting from the cell the unit stands on when its
  session handles the request. Pushes several hits queue therefore land one
  after the other, each from the previous landing. The request carries the
  map and `deferred_epoch` the unit had when it was made: the session drops it
  once the unit warped, teleported within the map or died since.
  `opts[:stamp]` names that `{map_name, deferred_epoch}` when the caller
  already selected the unit from a state it read.

  `opts[:then]`, a `{module, payload}` whose `module` implements
  `deferred/2`, is the rest of the step the push belongs to: a monster's
  session runs `module.deferred(payload, unit_state)` on the state the push
  settled into, landed or resisted, in the same callback, so no other action
  of the monster comes between them. A stale request skips this step.

  A monster push may also name an `:observer` in the same form. It runs last,
  receiving the settled state or `:gone` if the stamp was stale. An unavailable
  owner returns an error immediately instead of calling the observer.

  Any other unit type (a homunculus) is pushed with `knockback/6` from its
  indexed cell. `:stamp` applies to players and monsters, `:then` to monsters
  only.
  """
  @spec request_blow(
          atom(),
          integer(),
          {integer(), integer()},
          non_neg_integer(),
          keyword()
        ) :: result()
  def request_blow(unit_type, unit_id, from, distance, opts) when unit_type in [:player, :mob] do
    with {:ok, {_module, %{map_name: map_name, deferred_epoch: epoch}, pid}} <-
           displacement_owner(unit_type, unit_id) do
      {stamp, opts} = Keyword.pop(opts, :stamp, {map_name, epoch})
      GenServer.cast(pid, {:movement, {:blow, stamp, from, distance, opts}})
    end
  end

  def request_blow(unit_type, unit_id, {from_x, from_y}, distance, opts),
    do: knockback(unit_type, unit_id, from_x, from_y, distance, opts)

  @doc """
  Runs a `request_blow/5` push's `:then` step on `unit_state`, the state the
  monster's own session settled the push into.
  """
  @spec after_blow(keyword(), struct() | :gone) :: :ok
  def after_blow(opts, unit_state) do
    if unit_state != :gone, do: notify(opts[:then], unit_state)
    notify(opts[:observer], unit_state)
  end

  defp notify(nil, _state), do: :ok

  defp notify({module, payload}, state) do
    _ = module.deferred(payload, state)
    :ok
  end

  @doc """
  The cell a unit's own session lands it on for a `request_blow/5` push from
  `position` (`{x, y, map_name}`, read from its live state): `position` itself
  when the unit resists being blown away. `offensive: false` marks a push the
  unit makes on itself, which siege ground and a monster's knockback immunity
  do not resist.
  """
  @spec blow_landing(
          {:player | :mob, integer()},
          module(),
          struct(),
          {integer(), integer(), String.t()},
          {integer(), integer()},
          non_neg_integer(),
          keyword()
        ) :: {integer(), integer()}
  def blow_landing(unit, module, state, {x, y, map_name}, from, distance, opts) do
    if blown_immune?(unit, map_name, module, state, opts) do
      {x, y}
    else
      blown_cell({x, y, map_name}, from, distance)
    end
  end

  @doc """
  The cell a push of `distance` cells away from `from` takes a unit to from
  `position` when it does not resist it (`blow_resisted?/4`). It reads the
  map's terrain and nothing of the unit, so the node running the map can answer
  for a unit whose session is on another.
  """
  @spec blown_cell(
          {integer(), integer(), String.t()},
          {integer(), integer()},
          non_neg_integer()
        ) :: {integer(), integer()}
  def blown_cell({x, y, map_name}, from, distance) do
    {dx, dy} = push_direction({x, y}, from)
    blow_path(map_name, x, y, dx, dy, distance)
  end

  @doc """
  Whether the unit resists a `request_blow/5` push outright (`blow_landing/7`'s
  immunity), unlike a knockable unit a wall keeps in place, which a push
  still stops.
  """
  @spec blow_resisted?({:player | :mob, integer()}, module(), struct(), keyword()) :: boolean()
  def blow_resisted?(unit, module, state, opts),
    do: blown_immune?(unit, state.map_name, module, state, opts)

  @doc """
  Whether `ref` resists an offensive forced stop, which halts a unit where it
  stands: it is on siege or battleground ground, a knockback-immune monster, a
  `no_knockback` player or a pre-renewal Basilica caster. A Homunculus resists
  only on that ground. A unit no longer registered has nothing to stop.
  """
  @spec stop_immune?(Unit.Ref.t()) :: boolean()
  def stop_immune?({unit_type, unit_id} = ref) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {module, state, _pid}} -> blown_immune?(ref, state.map_name, module, state, [])
      {:error, :not_found} -> false
    end
  end

  @doc """
  Requests collision-aware movement toward `{target_x, target_y}`.

  Without options the pull moves any unit, a boss included (Spider Web's
  catch). `blown_immunity: true` applies the same resistance as a knockback (a siege map, a knockback-immune monster,
  no-knockback gear, a pre-renewal Basilica caster). `unchecked_movepos: true`
  marks a player's pull as an unchecked movepos (Ankle Snare), which
  also runs the owner's pet check. A pull that is not resisted moves the unit
  even onto its own cell, so it ends the remove-on-move statuses there.
  """
  @spec pull_to(atom(), integer(), integer(), integer(), keyword()) :: result()
  def pull_to(unit_type, unit_id, target_x, target_y, opts \\ [])

  def pull_to(:skill_unit, _unit_id, _target_x, _target_y, _opts), do: :ok

  def pull_to(unit_type, unit_id, target_x, target_y, opts) do
    with {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(unit_type, unit_id),
         {:ok, {module, state, pid}} <- displacement_owner(unit_type, unit_id),
         :ok <- ensure_living(state),
         {:ok, map_data} <- MapCache.get(map_name) do
      immune? =
        Keyword.get(opts, :blown_immunity, false) and
          blown_immune?({unit_type, unit_id}, map_name, module, state, [])

      if immune? do
        {:ok, {x, y}}
      else
        destination = pull_path(map_data, {x, y}, {target_x, target_y})
        :ok = end_moved_in_place(unit_type, unit_id, {x, y}, destination)
        kind = displacement_kind(opts)
        request_displacement(unit_type, unit_id, pid, {x, y, map_name}, destination, kind)
      end
    end
  end

  defp current_position(unit_type, unit_id, opts) do
    with {:ok, {_x, _y, map_name}} = indexed <- SpatialIndex.get_unit_position(unit_type, unit_id) do
      case Keyword.get(opts, :position) do
        {x, y} -> {:ok, {x, y, map_name}}
        nil -> indexed
      end
    end
  end

  defp blown_immune?({unit_type, unit_id}, map_name, module, state, opts) do
    offensive? = Keyword.get(opts, :offensive, true)
    check_gear? = unit_type == :player and not Keyword.get(opts, :ignore_knockback_gear, false)

    (offensive? and Rules.ground?(map_name)) or
      ((offensive? or check_gear?) and knockback_immune?(module, state)) or
      anchored_by_basilica?(unit_type, unit_id, opts)
  end

  # A player carrying the `:no_knockback` equipment flag or a knockback-immune
  # monster resists being blown away. Unit types without the optional
  # `knockback_immune?/1` callback are never immune. Pull effects are not gated
  # here.
  @spec knockback_immune?(module(), any()) :: boolean()
  defp knockback_immune?(_module, %SkillUnitCell{} = cell),
    do: SkillUnitCell.knockback_immune?(cell)

  defp knockback_immune?(module, state) do
    function_exported?(module, :knockback_immune?, 1) and module.knockback_immune?(state)
  end

  defp anchored_by_basilica?(unit_type, unit_id, opts) do
    not Keyword.get(opts, :source_boss?, false) and
      StatusStorage.has_status?(unit_type, unit_id, :sc_basilica_caster)
  end

  defp displacement_owner(unit_type, unit_id) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {module, state, pid}} when is_pid(pid) ->
        if Process.alive?(pid),
          do: {:ok, {module, state, pid}},
          else: {:error, :owner_unavailable}

      _ ->
        {:error, :owner_unavailable}
    end
  end

  defp ensure_living(%SkillUnitCell{} = cell),
    do: if(SkillUnitCell.flag?(cell, :targetable), do: :ok, else: {:error, :target_dead})

  defp ensure_living(state),
    do: if(Survival.reachable?(state), do: :ok, else: {:error, :target_dead})

  defp equipment_distance(attacker, skill_id, opts) do
    if Keyword.get(opts, :equipment_blow, true),
      do: EquipmentBonuses.add_skill_blow(attacker, skill_id),
      else: 0
  end

  defp native_distance(target, skill_result, opts) do
    if native_distance_enabled?(target, skill_result, opts),
      do: Keyword.get(opts, :base_distance, 0),
      else: 0
  end

  defp native_distance_enabled?(target, skill_result, opts) do
    Keyword.get(opts, :native_enabled, true) and
      target.unit_type in Keyword.get(opts, :native_target_types, [
        :player,
        :mob,
        :homunculus,
        :skill_unit
      ]) and
      (not Keyword.get(opts, :native_requires_survival, false) or
         skill_result.target_survives? or skill_result.coma?)
  end

  defp request_skill_displacement(%{hit?: true}, attacker, target, distance, opts)
       when distance > 0 do
    {from_x, from_y} = displacement_origin(attacker, opts)

    knockback(
      target.unit_type,
      target.unit_id,
      from_x,
      from_y,
      distance,
      [source_boss?: attacker.class == :boss] ++
        Enum.map(Keyword.take(opts, [:knockback_direction]), fn {_, dir} -> {:direction, dir} end)
    )
  end

  defp request_skill_displacement(_skill_result, _attacker, _target, _distance, _opts), do: :ok

  defp displacement_origin(attacker, opts) do
    case Keyword.get(opts, :origin) do
      nil -> attacker.position
      origin -> origin
    end
  end

  defp request_knockback(:skill_unit, _unit_id, _pid, {x, y, _map_name}, {x, y}, _opts),
    do: {:ok, {x, y}}

  defp request_knockback(:skill_unit, unit_id, pid, expected, destination, opts) do
    GenServer.cast(pid, {:displace_cell, unit_id, expected, destination})

    if opts[:skill_unit_landing] == :confirmed do
      # Call the same pid after the cast: the registry entry disappears during the move.
      with {:ok, cell} <- SkillUnitManager.targetable_cell(pid, unit_id),
           do: {:ok, {cell.x, cell.y}}
    else
      {:ok, destination}
    end
  end

  defp request_knockback(:homunculus, unit_id, pid, {x, y, map_name}, {dst_x, dst_y}, _opts) do
    PlayerSession.knockback_homunculus(pid, unit_id, x, y, map_name, dst_x, dst_y)
    {:ok, {dst_x, dst_y}}
  end

  defp request_knockback(_unit_type, _unit_id, pid, {x, y, map_name}, {dst_x, dst_y}, _opts) do
    GenServer.cast(pid, {:movement, {:knockback, x, y, map_name, dst_x, dst_y}})
    {:ok, {dst_x, dst_y}}
  end

  defp end_moved_in_place(unit_type, unit_id, position, position),
    do: StatusInterpreter.remove_on_move(unit_type, unit_id)

  defp end_moved_in_place(_unit_type, _unit_id, _position, _destination), do: :ok

  defp displacement_kind(opts),
    do: if(Keyword.get(opts, :unchecked_movepos, false), do: :movepos, else: :displace)

  # An unchecked player move runs the pet check even when the move covers zero distance.
  defp request_displacement(unit_type, _unit_id, _pid, {x, y, _map_name}, {x, y}, kind)
       when unit_type != :player or kind != :movepos,
       do: {:ok, {x, y}}

  defp request_displacement(
         :homunculus,
         unit_id,
         pid,
         {x, y, map_name},
         {dst_x, dst_y},
         _kind
       ) do
    PlayerSession.displace_homunculus(pid, unit_id, x, y, map_name, dst_x, dst_y)
    {:ok, {dst_x, dst_y}}
  end

  defp request_displacement(:player, _unit_id, pid, {x, y, map_name}, {dst_x, dst_y}, kind) do
    GenServer.cast(pid, {:movement, {kind, x, y, map_name, dst_x, dst_y}})
    {:ok, {dst_x, dst_y}}
  end

  defp request_displacement(_unit_type, _unit_id, pid, {x, y, map_name}, {dst_x, dst_y}, _kind) do
    GenServer.cast(pid, {:movement, {:displace, x, y, map_name, dst_x, dst_y}})
    {:ok, {dst_x, dst_y}}
  end

  defp push_step(opts, position, from) do
    case Keyword.fetch(opts, :direction) do
      {:ok, direction} -> Geometry.facing_delta(direction)
      :error -> push_direction(position, from)
    end
  end

  # The step away from the source: the eight-sector direction from the target
  # toward the source, reversed. A target on the source's own cell faces east
  # toward it, so it is pushed west.
  defp push_direction({x, y}, {from_x, from_y}) do
    {toward_x, toward_y} = Geometry.sector_step(from_x - x, from_y - y)
    {-toward_x, -toward_y}
  end

  defp blow_path(_map_name, x, y, 0, 0, _distance), do: {x, y}
  defp blow_path(_map_name, x, y, _dx, _dy, 0), do: {x, y}

  defp blow_path(map_name, x, y, dx, dy, distance) do
    Enum.reduce_while(1..min(distance, 25), {x, y}, fn _step, {cx, cy} ->
      next = {cx + dx, cy + dy}

      if Cell.traversable?(map_name, cx + dx, cy + dy) do
        {:cont, next}
      else
        {:halt, {cx, cy}}
      end
    end)
  end

  defp pull_path(_map_data, position, position), do: position

  defp pull_path(map_data, position, target) do
    case Pathfinding.find_path(map_data, position, target) do
      {:ok, [_ | _] = path} -> List.last(path)
      {:error, _reason} -> position
    end
  end
end
