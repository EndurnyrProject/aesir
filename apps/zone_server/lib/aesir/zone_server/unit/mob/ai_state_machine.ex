defmodule Aesir.ZoneServer.Unit.Mob.AIStateMachine do
  @moduledoc """
  The monster's hard AI think (`process_ai/3`), run in its session by
  `AiHandler`: target validity, the attacked event's target change, the
  target search, random walks, the attack order, the chase and the immobile
  fallback, each moving the mob's skill state (`MobState.set_state/2`).
  """

  import Bitwise

  require Logger

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackPositioning
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.Relationship
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.Assist
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.Looting
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Slaves
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @rude_attacked_count 1
  @area_size 14
  @reach_blocking_statuses [
    :sc_spiderweb,
    :sc_bite,
    :sc_vacuum_extreme,
    :sc_thornstrap,
    :sc__manhole
  ]

  @doc """
  The AI's target-change step for a pending attacked event (`attacked_ref`),
  run after skill selection and before the state's own step. Returns the
  updated state and whether the rude-attacked event skill use fires.

  A mob without attack mode keeps the event pending. When the attacker is the
  current (valid) target and the mob can neither hit it from where it stands
  nor reach it within its chase range, it counts a rude attack. Otherwise,
  when the mob has no valid target or may change it (`can_change_target?/2`),
  an attacker it cannot fight back (off its map, beyond the visual area, not an
  enemy, or out of range and unreachable) counts a rude attack, unless the hit
  was self-inflicted. A visible attacker is adopted only if the mob can attack,
  taking one rude attack back off the count. A count above 1 fires the event.
  The event is consumed either way.
  """
  @spec process_attacked(MobState.t()) :: {MobState.t(), boolean()}
  def process_attacked(%MobState{attacked_ref: nil} = state), do: {state, false}

  def process_attacked(%MobState{} = state) do
    if MobState.mode?(state, :can_attack) do
      {state, rude?} = change_target(state, valid_target(state))
      {MobState.clear_attacked(state), rude?}
    else
      {state, false}
    end
  end

  defp valid_target(%MobState{target_ref: nil}), do: nil

  defp valid_target(%MobState{target_ref: target_ref} = state) do
    if can_keep?(state, target_ref), do: target_ref, else: nil
  end

  defp change_target(%MobState{attacked_ref: attacker} = state, attacker) do
    if not target_in_attack_range?(state, attacker) and
         not reachable?(state, attacker, MobState.get_chase_range(state)),
       do: count_rude_attack(state),
       else: {state, false}
  end

  defp change_target(%MobState{attacked_ref: attacker} = state, current) do
    cond do
      not (is_nil(current) or can_change_target?(state, attacker)) ->
        {state, false}

      attacker == {:mob, state.instance_id} ->
        {state, false}

      not can_fight_back?(state, attacker) ->
        count_rude_attack(state)

      not can_attack?(state) or not attack_visible?(state, attacker) ->
        {state, false}

      true ->
        {adopt_attacker(state, attacker), false}
    end
  end

  defp count_rude_attack(%MobState{attacked_count: count} = state) do
    count = count + 1
    {%{state | attacked_count: count}, count > @rude_attacked_count}
  end

  defp adopt_attacker(%MobState{} = state, attacker),
    do: %{state | target_ref: attacker, attacked_count: max(state.attacked_count - 1, 0)}

  @doc """
  Whether a mob may switch its target to `attacker` in its skill state: in its
  attack state only with `change_target_melee` and only for the norm attacker;
  in rush only with `change_target_chase`; always in follow, angry, idle and
  walk.
  """
  @spec can_change_target?(MobState.t(), Ref.t()) :: boolean()
  def can_change_target?(%MobState{} = state, attacker) do
    modes = MobState.modes(state)

    case MobState.skill_state(state) do
      :berserk -> :change_target_melee in modes and state.norm_attacked_ref == attacker
      :rush -> :change_target_chase in modes
      _other -> true
    end
  end

  defp can_fight_back?(state, {type, id} = attacker) do
    case SpatialIndex.get_unit_position(type, id) do
      {:ok, {x, y, map_name}} when map_name == state.map_name ->
        distance = Geometry.chebyshev_distance(state.x, state.y, x, y)

        distance <= @area_size and enemy?(state, attacker) and not immune?(state, attacker) and
          (in_attack_range?(state, {x, y}, distance) or
             reachable?(state, attacker, distance + MobState.get_chase_range(state)))

      _other ->
        false
    end
  end

  # Whether the mob can reach a cell next to `target` within `range`: an
  # immobile mob held in place by a reach-blocking status, once its walk delay
  # has passed, cannot, nor can a mob
  # with no walk path to that cell, or with a long one around an obstacle.
  defp reachable?(state, target, range) do
    with true <- not reach_blocked?(state),
         {:ok, {x, y, map_name}} when map_name == state.map_name <- target_position(target) do
      reachable_cell?(state, {x, y}, range)
    else
      _ -> false
    end
  end

  defp reach_blocked?(state) do
    not can_move?(state, System.monotonic_time(:millisecond)) and
      not MobState.walk_delayed?(state, System.monotonic_time(:millisecond)) and
      (state.walk_fail_count > 0 or
         Enum.any?(
           @reach_blocking_statuses,
           &StatusStorage.has_status?(:mob, state.instance_id, &1)
         ))
  end

  @doc """
  Whether the mob can move at monotonic `mono` (ms): it has the move mode, no
  status blocks its movement and its walk delay has passed.
  """
  @spec can_move?(MobState.t(), integer()) :: boolean()
  def can_move?(%MobState{} = state, mono) do
    MobState.mode?(state, :can_move) and
      Interpreter.can_move?(:mob, state.instance_id) and
      not MobState.walk_delayed?(state, mono)
  end

  @doc "Whether a cell can be adjoined within the mob's reach and obstacle path limits."
  @spec reachable_cell?(MobState.t(), {integer(), integer()}, non_neg_integer()) :: boolean()
  def reachable_cell?(%MobState{x: x, y: y}, {x, y}, _range), do: true

  def reachable_cell?(state, {tx, ty}, range) do
    with true <- Geometry.chebyshev_distance(state.x, state.y, tx, ty) <= range,
         {:ok, cell} <- adjoining_cell(state, {tx, ty}),
         {:ok, map_data} <- MapCache.get(state.map_name),
         {:ok, path} <-
           Pathfinding.find_path(map_data, {state.x, state.y}, cell, cells: :noreach) do
      length(path) <= @area_size or
        LineOfSight.passable?(state.map_name, {state.x, state.y}, cell)
    else
      _ -> false
    end
  end

  @dirs [{0, 1}, {-1, 1}, {-1, 0}, {-1, -1}, {0, -1}, {1, -1}, {1, 0}, {1, 1}]

  defp adjoining_cell(state, {tx, ty}) do
    toward = {tx - sign(tx - state.x), ty - sign(ty - state.y)}

    [toward | Enum.map(@dirs, fn {dx, dy} -> {tx - dx, ty - dy} end)]
    |> Enum.find(fn {x, y} -> Cell.traversable?(state.map_name, x, y) end)
    |> case do
      nil -> :error
      cell -> {:ok, cell}
    end
  end

  defp sign(n) when n > 0, do: 1
  defp sign(n) when n < 0, do: -1
  defp sign(_n), do: 0

  defp chase_destination(%MobState{} = state, target) do
    walkable? = &Cell.traversable?(state.map_name, &1, &2)
    AttackPositioning.adjacent_attack_cell({state.x, state.y}, target, walkable?)
  end

  # A guild's guardian fights nothing off active siege ground. The kept target
  # (the attacked event's current target, a taunt's lock) is checked without
  # the relation: group bans and attack immunity are left to the attack order.
  defp can_keep?(%MobState{guild_id: guild_id, map_name: map_name} = state, target_ref)
       when guild_id > 0,
       do: Rules.active?(map_name) and keep_allowed?(state, target_ref)

  defp can_keep?(%MobState{} = state, target_ref), do: keep_allowed?(state, target_ref)

  # A target the mob may select is one it may keep that is also its enemy.
  defp can_target?(state, target_ref),
    do: can_keep?(state, target_ref) and related_enemy?(state, target_ref)

  defp keep_allowed?(%MobState{} = state, {type, _target_id} = target_ref)
       when type in [:player, :mob] do
    kept_enemy?(state, target_ref) and not gangster_protected?(state, target_ref) and
      attack_visible?(state, target_ref)
  end

  defp keep_allowed?(state, target_ref), do: kept_enemy?(state, target_ref)

  defp guild_friendly?(%MobState{guild_id: 0}, _combatant), do: false

  defp guild_friendly?(state, combatant),
    do: Relations.friendly?(state.guild_id, owner_guild_id(combatant))

  # Whether the mob may keep `target_ref` as its target: a living unit outside
  # its guild's friends, and a player that is not invincible.
  defp kept_enemy?(%MobState{} = state, {:player, target_id}) do
    case UnitRegistry.get_unit(:player, target_id) do
      {:ok, {_module, target, pid}} ->
        session_alive?(pid) and Unit.living?(target) and
          not Relations.friendly?(state.guild_id, target.guild_id) and
          not Invincibility.active?(target)

      {:error, :not_found} ->
        false
    end
  end

  defp kept_enemy?(state, {:homunculus, id}) do
    case UnitRegistry.get_unit(:homunculus, id) do
      {:ok, {module, target, pid}} ->
        session_alive?(pid) and Unit.living?(target) and
          not guild_friendly?(state, module.to_combatant(target))

      {:error, :not_found} ->
        false
    end
  end

  # A monster target is kept while its session still runs, alive on the mob's map.
  defp kept_enemy?(%MobState{} = state, {:mob, id}) do
    with {:ok, {_module, target, pid}} when is_pid(pid) <- UnitRegistry.get_unit(:mob, id),
         true <- Process.alive?(pid) and Unit.living?(target),
         {:ok, {_x, _y, map_name}} <- SpatialIndex.get_unit_position(:mob, id) do
      map_name == state.map_name
    else
      _gone -> false
    end
  end

  # A skill-unit cell is kept while it stands on the mob's map.
  defp kept_enemy?(%MobState{map_name: map_name}, {:skill_unit, _id} = target_ref),
    do: match?({:ok, {_x, _y, ^map_name}}, target_position(target_ref))

  defp kept_enemy?(_state, _target_ref), do: false

  # Whether the mob may fight `target_ref` at all: a target it may keep that
  # the relation also makes its enemy.
  defp enemy?(state, target_ref),
    do: kept_enemy?(state, target_ref) and related_enemy?(state, target_ref)

  # The relation decides a summon's every enemy and any monster's Homunculus
  # or monster enemy; group bans and the owner's attack immunity spare them.
  # A skill-unit cell is an enemy by its kind and the mob's current skill.
  defp related_enemy?(state, {:skill_unit, _id} = target_ref),
    do:
      Targeting.skill_unit_enemy?(
        MobState.to_combatant(state),
        target_ref,
        state.last_skill_id
      )

  defp related_enemy?(%MobState{owner_player_id: owner} = state, target_ref)
       when is_integer(owner),
       do: relation_enemy?(state, target_ref)

  defp related_enemy?(state, {type, _id} = target_ref) when type in [:homunculus, :mob],
    do: relation_enemy?(state, target_ref)

  defp related_enemy?(_state, _target_ref), do: true

  defp relation_enemy?(state, {type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, target, _pid}} ->
        Targeting.enemy?(state, target)

      {:error, :not_found} ->
        false
    end
  end

  # Attack immunity refuses only the enemy checks (search, chase change,
  # retaliation, random pick, attack order), never the kept target's validity
  # or a taunt's lock: a chased immune player is dropped at the next attack.
  # A skill-unit cell's enemy rule already weighs its placer's immunity.
  defp immune?(_state, {:skill_unit, _id}), do: false

  defp immune?(%MobState{owner_player_id: owner}, target_ref) when is_integer(owner),
    do: CombatPermissions.immune?({:player, owner}, target_ref)

  defp immune?(%MobState{instance_id: id}, target_ref),
    do: CombatPermissions.immune?({:mob, id}, target_ref)

  # Whether the mob can act on an enemy it may fight: the enemy is targetable
  # and visible to it. A charm does not hide its charmer: the charmed mob may
  # target and chase it, only its attack order is refused.
  defp attack_visible?(%MobState{} = state, {type, target_id}) when type in [:player, :mob] do
    Interpreter.targetable?(type, target_id) and
      Targeting.attack_visible?(attack_viewer(state), %{unit_type: type, unit_id: target_id})
  end

  defp attack_visible?(_state, _target_ref), do: true

  defp attack_viewer(state) do
    %{
      class: MobState.monster_class(state),
      detector: MobState.detector?(state)
    }
  end

  defp owner_guild_id(combatant) do
    with {:player, owner_id} <- Relationship.social_root(combatant),
         {:ok, {_module, owner, _pid}} <- UnitRegistry.get_unit(:player, owner_id) do
      owner.guild_id
    else
      _ -> 0
    end
  end

  defp target_in_attack_range?(state, target_ref) do
    case target_position(target_ref) do
      {:ok, {x, y, map}} when map == state.map_name ->
        distance = Geometry.chebyshev_distance(state.x, state.y, x, y)
        in_attack_range?(state, {x, y}, distance)

      _ ->
        false
    end
  end

  defp in_attack_range?(state, cell, distance) do
    distance <= min(MobState.get_attack_range(state), @area_size) and
      (distance < 2 or LineOfSight.clear?(state.map_name, {state.x, state.y}, cell))
  end

  defp target_position({:skill_unit, _id} = target) do
    with {:ok, :skill_unit, position} <- CombatTarget.present_position(target),
         do: {:ok, position}
  end

  defp target_position({type, id}), do: SpatialIndex.get_unit_position(type, id)

  @unlock_time 2000
  @random_walk_interval 4000
  @random_walk_span 7
  @random_walk_side @random_walk_span * 2 + 1

  @doc """
  One hard AI think at `now` (ms) after skill selection: target validity,
  the attacked event (`process_attacked/1`, with `opts[:on_rude]` run on a rude
  attack), target search, random walk when there is no target, else the
  attack, the chase or the immobile fallback. Returns the updated state.
  """
  @spec process_ai(MobState.t(), integer(), keyword()) :: MobState.t()
  def process_ai(%MobState{} = state, now, opts \\ []) do
    mono = System.monotonic_time(:millisecond)

    view_range =
      if StatusStorage.has_status?(:mob, state.instance_id, :sc_blind),
        do: 1,
        else: state.view_range

    can_move = can_move?(state, mono)
    state = if can_move, do: %{state | last_canmove: now}, else: state

    case check_target(state, now) do
      {:halt, state} ->
        state

      {:cont, state} ->
        {state, rude?} = process_attacked(state)
        state = if rude?, do: Keyword.get(opts, :on_rude, & &1).(state), else: state

        case Slaves.process(state, now) do
          {:halt, state} ->
            state

          {:cont, state} ->
            process_target(state, view_range, can_move, now, mono)
        end
    end
  end

  defp process_target(state, view_range, can_move, now, mono) do
    state = state |> Looting.search(can_move, now) |> search(view_range)

    cond do
      state.target_ref != nil ->
        engage(%{state | loot_target_id: nil}, state.target_ref, can_move, now, mono)

      state.loot_target_id != nil ->
        Looting.step(state, can_move, now)

      true ->
        idle_step(state, now, mono)
    end
  end

  # A walk never exceeds the chase refresh distance, so a walking mob keeps
  # walking before dropping a target that became invalid; a target gone from
  # the world is dropped at once.
  defp check_target(%MobState{target_ref: nil, loot_target_id: id} = state, now) when id != nil,
    do: Looting.validate_target(state, now)

  defp check_target(%MobState{target_ref: nil} = state, _now), do: {:cont, state}

  defp check_target(%MobState{target_ref: target} = state, now) do
    cond do
      valid_target?(state, target) ->
        if MobState.chasing?(state) and not walking?(state) and
             not target_in_attack_range?(state, target) and not chase_visible?(state, target),
           do: {:halt, unlock_target(state, now)},
           else: {:cont, state}

      walking?(state) and in_world?(target) ->
        {:halt, state}

      true ->
        {:cont, unlock_target(state, now)}
    end
  end

  defp in_world?({:skill_unit, _id} = target), do: target_living?(target)

  defp in_world?({type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, _unit, nil}} -> type != :mob
      {:ok, {_module, _unit, pid}} -> session_alive?(pid)
      _gone -> false
    end
  end

  defp session_alive?(nil), do: true
  defp session_alive?(pid), do: Process.alive?(pid)

  defp valid_target?(state, target) do
    kept_on_map?(state, target) and
      (MobState.attacking?(state) or (can_attack?(state) and attack_visible?(state, target)))
  end

  defp kept_on_map?(state, {:skill_unit, _id} = target), do: kept_enemy?(state, target)

  defp kept_on_map?(state, {type, id} = target) do
    case SpatialIndex.get_unit_position(type, id) do
      {:ok, {_x, _y, map_name}} when map_name == state.map_name ->
        kept_enemy?(state, target) and not gangster_protected?(state, target)

      _other ->
        false
    end
  end

  defp chase_visible?(state, target) do
    case target_position(target) do
      {:ok, position} -> walk_visible?(state, target, position)
      _gone -> false
    end
  end

  defp visible?(state, {:player, target_id}),
    do: Targeting.attack_visible?(attack_viewer(state), %{unit_type: :player, unit_id: target_id})

  # A boss sees through a concealed monster.
  defp visible?(state, {:mob, target_id}),
    do:
      MobState.monster_class(state) == :boss or
        Targeting.attack_visible?(attack_viewer(state), %{unit_type: :mob, unit_id: target_id})

  defp visible?(_state, _target), do: true

  defp gangster_protected?(state, {:player, id}),
    do:
      StatusStorage.has_status?(:player, id, :sc_gangsterparadise) and
        not MobState.status_immune?(state)

  defp gangster_protected?(_state, _target), do: false

  defp walking?(%MobState{movement_state: :moving}), do: true
  defp walking?(_state), do: false

  defp search(%MobState{} = state, view_range) do
    modes = MobState.modes(state)

    cond do
      (:aggressive in modes and
         (no_target?(state) or not is_nil(state.master_id) or
            not is_nil(state.owner_player_id))) or
          state.skill_state == :follow ->
        state |> active_search(view_range) |> rush_new_target_in_range(state.target_ref)

      :change_chase in modes and MobState.chasing?(state) ->
        change_chase(state, min(view_range, MobState.get_attack_range(state)))

      true ->
        state
    end
  end

  defp no_target?(state), do: state.target_ref == nil and state.loot_target_id == nil

  # A new target found already in attack range puts the mob straight into
  # rush, out of its aggressive mode.
  defp rush_new_target_in_range(%MobState{target_ref: nil} = state, _previous), do: state
  defp rush_new_target_in_range(%MobState{target_ref: same} = state, same), do: state

  defp rush_new_target_in_range(%MobState{target_ref: target} = state, _previous) do
    if target_in_attack_range?(state, target),
      do: MobState.set_state(%{state | aggressive: false}, :rush),
      else: state
  end

  defp search_candidates(state, range),
    do: if(can_attack?(state), do: units_in_range(state, range), else: [])

  # Takes the closest enemy in view the mob can see, attack and path to; the
  # current target is kept unless a candidate is strictly closer.
  defp active_search(state, view_range) do
    current = state.target_ref
    current_distance = current && target_distance(state, current)

    {target, _distance} =
      state
      |> search_candidates(view_range)
      |> Enum.reject(&(&1 == current))
      |> Enum.filter(&search_candidate?(state, &1))
      |> Enum.reduce({current, current_distance}, fn candidate, {best, best_distance} ->
        distance = target_distance(state, candidate)

        if not homunculus_kept?(best, candidate) and distance != nil and
             (best == nil or best_distance > distance) and
             in_sight?(state, candidate, view_range) and
             path_within?(state, candidate, search_path_limit(state, view_range)) do
          {candidate, distance}
        else
          {best, best_distance}
        end
      end)

    MobState.set_target(state, target)
  end

  defp search_candidate?(state, candidate),
    do:
      can_target?(state, candidate) and not immune?(state, candidate) and
        not too_strong?(state, candidate)

  # A homunculus pick is never replaced by a unit of another kind.
  defp homunculus_kept?({:homunculus, _id}, {type, _candidate}), do: type != :homunculus
  defp homunculus_kept?(_best, _candidate), do: false

  # A standing mob paths within its view range, a walking one within its chase range.
  defp search_path_limit(state, view_range),
    do: if(walking?(state), do: MobState.get_chase_range(state), else: view_range)

  defp too_strong?(state, {type, id}) do
    MobState.mode?(state, :target_weak) and
      case UnitRegistry.get_unit(type, id) do
        {:ok, {module, unit, _pid}} ->
          module.get_stats(unit).base_level >= state.mob_data.level - 5

        {:error, :not_found} ->
          true
      end
  end

  defp in_sight?(state, {type, id}, range) do
    case SpatialIndex.get_unit_position(type, id) do
      {:ok, {x, y, map_name}} when map_name == state.map_name ->
        Geometry.chebyshev_distance(state.x, state.y, x, y) <= range and
          LineOfSight.passable?(state.map_name, {state.x, state.y}, {x, y})

      _other ->
        false
    end
  end

  # The search's reach check paths around walls only.
  defp path_within?(state, {type, id}, max_cells) do
    with {:ok, {x, y, _map}} <- SpatialIndex.get_unit_position(type, id),
         {:ok, map_data} <- MapCache.get(state.map_name),
         {:ok, path} <- Pathfinding.find_path(map_data, {state.x, state.y}, {x, y}, cells: :walls) do
      length(path) <= max_cells
    else
      _ -> false
    end
  end

  # A chasing mob takes an enemy it can attack from where it stands, the last
  # such in block order.
  defp change_chase(state, range) do
    state
    |> search_candidates(range)
    |> Enum.filter(fn candidate ->
      candidate != state.target_ref and can_target?(state, candidate) and
        not immune?(state, candidate) and
        target_in_attack_range?(state, candidate)
    end)
    |> List.last()
    |> case do
      nil -> state
      candidate -> MobState.set_target(state, candidate)
    end
  end

  # The players and homunculi in the square of `range` cells around the mob,
  # in the map's block order; a player's summon also sees the other monsters.
  defp units_in_range(state, range) do
    types = search_types(state)
    self_ref = {:mob, state.instance_id}

    state.map_name
    |> SpatialIndex.units_in_area(
      state.x - range,
      state.y - range,
      state.x + range,
      state.y + range
    )
    |> Enum.filter(&(elem(&1, 0) in types and &1 != self_ref))
  end

  defp search_types(%MobState{owner_player_id: owner}) when is_integer(owner),
    do: [:player, :homunculus, :mob]

  defp search_types(_state), do: [:player, :homunculus]

  defp target_distance(state, target) do
    case target_position(target) do
      {:ok, {x, y, map_name}} when map_name == state.map_name ->
        Geometry.chebyshev_distance(state.x, state.y, x, y)

      _other ->
        nil
    end
  end

  # No target: unlock, then a random walk when due (slaves never wander); a
  # walk that fails is retried after the walk delay or within a second.
  defp idle_step(state, now, mono) do
    state = unlock_target(state, now)

    if is_nil(state.master_id) and state.next_walktime != nil and state.next_walktime <= now do
      case random_walk(state, now, mono) do
        {:ok, state} -> state
        {:error, state} -> delay_failed_walk(state, now, mono)
      end
    else
      state
    end
  end

  # A failed walk is booked for the walk delay's end when that is later than
  # the walk time, past or not, else within a second.
  defp delay_failed_walk(%MobState{walk_delay_until: 0} = state, now, _mono),
    do: %{state | next_walktime: now + :rand.uniform(1000) - 1}

  defp delay_failed_walk(state, now, mono) do
    canmove = now + (state.walk_delay_until - mono)

    if state.next_walktime < canmove,
      do: %{state | next_walktime: canmove},
      else: %{state | next_walktime: now + :rand.uniform(1000) - 1}
  end

  defp engage(state, target, can_move, now, mono) do
    cond do
      target_in_attack_range?(state, target) ->
        case attack_in_range(state, target, now) do
          {state, :stop} -> stop_walk(state)
          {state, :continue} -> state
        end

      walking?(state) and MobState.chasing?(state) ->
        state

      immobile?(state, can_move, mono) ->
        immobile_step(state, now)

      true ->
        follow_up(state, target, now, mono)
    end
  end

  # A mob that cannot chase: no move mode, or unable to move for a reason other
  # than a running walk delay.
  defp immobile?(state, can_move, mono) do
    not MobState.mode?(state, :can_move) or
      (not can_move and
         (not Interpreter.can_move?(:mob, state.instance_id) or
            not MobState.walk_delayed?(state, mono)))
  end

  defp follow_up(state, target, now, mono) do
    cond do
      walking?(state) and chase_target?(state, target) ->
        state

      state.skill_state == :angry and
          not reachable?(state, target, MobState.get_chase_range(state)) ->
        unlock_target(state, now)

      true ->
        chase(state, target, now, mono)
    end
  end

  # The target is in attack range: the walk stops unless the attack order was
  # refused, in which case the mob keeps walking.
  defp attack_in_range(state, target, now) do
    cond do
      StatusStorage.has_status?(:mob, state.instance_id, :sc_hiding) ->
        {MobState.set_state(state, :berserk), :stop}

      state.attack_target != target or not MobState.attacking?(state) ->
        order_attack(state, target, now)

      true ->
        {state, :stop}
    end
  end

  # The attack order: a mob that cannot attack, or is charmed by the target,
  # drops it and keeps walking; an armed attack timer only switches the target;
  # otherwise the swing fires now when the attack delay has ended, else the
  # attack timer is armed for its end, and the state becomes the attack state
  # either way.
  defp order_attack(state, target, now, continuity \\ :continuous) do
    case attack_target(state, target) do
      nil -> {state, :continue}
      chosen -> order_selected_attack(state, chosen, now, continuity)
    end
  end

  defp attack_target(state, target) do
    if MobState.mode?(state, :random_target) do
      range = min(MobState.get_attack_range(state), MobState.get_chase_range(state))

      candidates =
        state
        |> units_in_range(range)
        |> Enum.filter(&(enemy?(state, &1) and not immune?(state, &1) and visible?(state, &1)))
        |> Enum.take(30)

      pick_attack_target(state, candidates)
    else
      target
    end
  end

  defp pick_attack_target(_state, []), do: nil

  defp pick_attack_target(state, candidates) do
    chosen = Enum.random(candidates)
    if target_in_attack_range?(state, chosen), do: chosen
  end

  defp order_selected_attack(state, target, now, continuity) do
    cond do
      not target_living?(target) ->
        {unlock_target(state, now), :stop}

      not Interpreter.can_attack?(:mob, state.instance_id) or charmed_by?(state, target) ->
        {MobState.stop_attack(state), :continue}

      not attack_target_valid?(state, target) ->
        {unlock_target(state, now), :stop}

      MobState.attacking?(state) ->
        {record_attack(state, target, continuity), :stop}

      true ->
        state = state |> record_attack(target, continuity) |> swing_if_able(target, now)
        {MobState.set_state(state, :berserk), :stop}
    end
  end

  defp record_attack(state, target, :continuous), do: MobState.set_attack_target(state, target)

  defp record_attack(state, target, :single),
    do: %{MobState.set_attack_target(state, target) | single_attack: true}

  # A mob without the attack mode keeps its order and its attack state but never
  # swings.
  defp swing_if_able(%MobState{} = state, target, now) do
    if MobState.mode?(state, :can_attack) do
      if attack_delay_over?(state, now),
        do: execute_mob_attack(state, target, now),
        else: MobState.arm_attack_timer(state, attack_ready_at(state))
    else
      state
    end
  end

  defp target_living?({:skill_unit, _id} = target_ref),
    do: match?({:ok, _cell}, CombatTarget.present(target_ref))

  defp target_living?({type, id}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, unit, _pid}} -> Unit.living?(unit)
      _missing -> false
    end
  end

  defp attack_target_valid?(state, target) do
    enemy?(state, target) and not immune?(state, target) and attack_visible?(state, target)
  end

  defp charmed_by?(state, {:player, target_id}),
    do: Interpreter.charmed_against?(:mob, state.instance_id, target_id)

  defp charmed_by?(_state, _target), do: false

  @doc """
  Whether the target of the mob's attack order is still in the world, on the
  mob's map and visible to it.
  """
  @spec attack_target_visible?(MobState.t()) :: boolean()
  def attack_target_visible?(%MobState{attack_target: nil}), do: false

  def attack_target_visible?(%MobState{attack_target: target} = state) do
    case target_position(target) do
      {:ok, {_x, _y, map_name}} when map_name == state.map_name -> visible?(state, target)
      _other -> false
    end
  end

  @doc "Checks a chase attack after a completed walk cell, without running another AI think."
  @spec walk_chase(MobState.t(), boolean(), boolean()) ::
          {:continue | :stop | {:repath, {integer(), integer()}}, MobState.t()}
  def walk_chase(
        %MobState{chase_target: nil} = state,
        _progressed?,
        _fullcheck?
      ),
      do: {:continue, state}

  def walk_chase(state, progressed?, fullcheck?) do
    target = state.chase_target
    now = System.system_time(:millisecond)

    case walk_target_position(state, target) do
      {:ok, position} ->
        update_walk_chase(state, target, position, progressed?, fullcheck?, now)

      {:error, _missing} ->
        {:continue, unlock_target(state, now)}
    end
  end

  defp update_walk_chase(state, target, position, progressed?, fullcheck?, now) do
    cond do
      progressed? and walk_attack_in_range?(state, target, position) ->
        walk_attack(state, target, now)

      fullcheck? and not walk_visible?(state, target, position) ->
        {:continue, unlock_target(state, now)}

      fullcheck? and progressed? ->
        refresh_walk_chase(state, target, position)

      true ->
        {:continue, state}
    end
  end

  # A walk reaching its target attacks it only while the mob's attack continues;
  # after a single swing the walk stops and drops the chase instead.
  defp walk_attack(%MobState{single_attack: true} = state, _target, _now), do: {:stop, state}

  defp walk_attack(state, target, now) do
    {state, action} = order_attack(state, target, now)
    {action, state}
  end

  defp walk_attack_in_range?(_state, {:item, _id}, _position), do: false

  defp walk_attack_in_range?(state, _target, {x, y, map}) do
    map == state.map_name and
      Geometry.in_tile_range?(state.x, state.y, x, y, MobState.get_attack_range(state))
  end

  defp refresh_walk_chase(state, target, {x, y, _map}) do
    destination = if elem(target, 0) == :item, do: {x, y}, else: chase_destination(state, {x, y})

    cond do
      MobState.walk_delayed?(state, System.monotonic_time(:millisecond)) ->
        {:continue, state}

      not reachable_cell?(state, {x, y}, Geometry.chebyshev_distance(state.x, state.y, x, y) + 1) ->
        {:continue, %{state | chase_target: nil}}

      (destination && destination != {state.x, state.y}) and
          can_move?(state, System.monotonic_time(:millisecond)) ->
        {{:repath, destination}, state}

      true ->
        {:continue, state}
    end
  end

  defp walk_target_position(state, {:item, id}) do
    case GroundItemStore.get(state.map_name, id) do
      {:ok, item} -> {:ok, {item.x, item.y, state.map_name}}
      error -> error
    end
  end

  defp walk_target_position(_state, target), do: target_position(target)

  defp walk_visible?(state, target, {x, y, map}) do
    range =
      if StatusStorage.has_status?(:mob, state.instance_id, :sc_blind),
        do: 1,
        else: MobState.get_chase_range(state)

    map == state.map_name and Geometry.in_tile_range?(state.x, state.y, x, y, range) and
      visible?(state, target)
  end

  @doc "Whether the mob's attack delay has ended at `now` (ms)."
  @spec attack_delay_over?(MobState.t(), integer()) :: boolean()
  def attack_delay_over?(%MobState{attack_delay_until: until}, now) when is_integer(until),
    do: now >= until

  def attack_delay_over?(%MobState{last_attack_time: nil}, _now), do: true

  def attack_delay_over?(%MobState{} = state, now), do: now >= attack_ready_at(state)

  defp attack_ready_at(%MobState{attack_delay_until: until}) when is_integer(until), do: until

  defp attack_ready_at(%MobState{last_attack_time: last} = state),
    do: last + MobState.get_attack_delay(state)

  defp immobile_step(state, now) do
    cond do
      MobState.attacking?(state) -> state
      now - (state.last_canmove || now) > @unlock_time -> unlock_target(state, now)
      true -> MobState.set_state(state, :idle)
    end
  end

  defp chase_target?(%MobState{chase_target: chase_target}, target), do: chase_target == target

  # The chase walk: a walk-delayed mob keeps the chase target and resumes the
  # walk one millisecond after its delay ends (`resume_chase/1`); a walk that
  # cannot start drops the target.
  defp chase(state, target, now, mono) do
    with {:ok, {target_x, target_y, map_name}} when map_name == state.map_name <-
           target_position(target),
         {dest_x, dest_y} <- chase_destination(state, {target_x, target_y}) do
      state = state |> MobState.stop_attack() |> Map.put(:chase_target, target)

      if MobState.walk_delayed?(state, mono),
        do: %{state | chase_resume_at: state.walk_delay_until + 1},
        else: chase_walk(state, dest_x, dest_y, now)
    else
      _unavailable -> unlock_target(state, now)
    end
  end

  @doc """
  Resumes a chase walk held by the walk delay: a standing mob still chasing
  its target walks to it once the delay has passed and it may move; a delay
  still running books the resume again at its end.
  """
  @spec resume_chase(MobState.t()) :: MobState.t()
  def resume_chase(%MobState{chase_target: nil} = state), do: %{state | chase_resume_at: nil}

  def resume_chase(%MobState{chase_target: target} = state) do
    mono = System.monotonic_time(:millisecond)
    state = %{state | chase_resume_at: nil}

    cond do
      walking?(state) ->
        state

      MobState.walk_delayed?(state, mono) ->
        %{state | chase_resume_at: state.walk_delay_until + 1}

      can_move?(state, mono) ->
        resume_chase_walk(state, target)

      true ->
        state
    end
  end

  defp chase_walk(state, x, y, now) do
    case start_walk(state, x, y, chase: true) do
      {:ok, state} -> state
      {:error, state} -> unlock_target(state, now)
    end
  end

  defp resume_chase_walk(state, target) do
    with {:ok, {x, y, map_name}} when map_name == state.map_name <- target_position(target),
         {dest_x, dest_y} <- chase_destination(state, {x, y}),
         {:ok, walking} <- start_walk(state, dest_x, dest_y, chase: true) do
      walking
    else
      {:error, state} -> state
      _other -> state
    end
  end

  @doc """
  Locks the mob's target onto `target_ref` for a taunt (`provoke?` for a
  provoke, which also stamps the provoke flag): a current target is kept
  unless the skill state allows the change (`can_change_target?/2`), and a
  unit the mob cannot attack is not taken. A lock onto a unit other than the
  provoker clears the provoke flag; a provoked aggressive mob leaves its
  aggressive mode.
  """
  @spec lock_target(MobState.t(), Ref.t(), boolean()) :: MobState.t()
  def lock_target(%MobState{} = state, target_ref, provoke?) do
    state = if provoke?, do: %{state | provoke_flag: target_ref}, else: state

    if (is_nil(state.target_ref) or can_change_target?(state, target_ref)) and
         can_attack?(state) and can_keep?(state, target_ref),
       do: state |> MobState.set_target(target_ref) |> settle_provoke(target_ref),
       else: state
  end

  @doc """
  Whether the mob may take a target for its normal attack: it is alive, has
  the attack mode and holds no status that blocks attacking.
  """
  @spec can_attack?(MobState.t()) :: boolean()
  def can_attack?(%MobState{} = state) do
    not state.is_dead and MobState.mode?(state, :can_attack) and
      Interpreter.can_attack?(:mob, state.instance_id)
  end

  defp settle_provoke(%MobState{provoke_flag: nil} = state, _target_ref), do: state

  defp settle_provoke(%MobState{provoke_flag: flag} = state, target_ref) when flag != target_ref,
    do: %{state | provoke_flag: nil}

  defp settle_provoke(%MobState{} = state, _target_ref), do: %{state | aggressive: false}

  @doc """
  Drops the mob's target: an attack or chase state stops the attack, goes idle
  and sets the next random walk 4-5 s away; a finished walk goes idle; an idle
  or ongoing walk keeps its state. The chase target is cleared too.
  """
  @spec unlock_target(MobState.t(), integer()) :: MobState.t()
  def unlock_target(%MobState{} = state, now) do
    state =
      case state.skill_state do
        :walk ->
          if walking?(state), do: state, else: MobState.set_state(state, :idle)

        :idle ->
          state

        :loot ->
          state
          |> MovementHandler.stop_soon()
          |> MobState.stop_attack()
          |> MobState.set_state(:idle)
          |> Map.put(:next_walktime, next_walktime(now))

        _other ->
          state
          |> MobState.stop_attack()
          |> MobState.set_state(:idle)
          |> Map.put(:next_walktime, next_walktime(now))
      end

    %{state | target_ref: nil, chase_target: nil, loot_target_id: nil}
  end

  @doc "The next random walk time from `now`: 4000-4999 ms away."
  @spec next_walktime(integer()) :: integer()
  def next_walktime(now), do: now + :rand.uniform(1000) - 1 + @random_walk_interval

  @doc """
  Starts a random walk when one is due and the mob may move and has no
  `no_random_walk` mode: up to 225 cells of the 15x15 square around the mob
  are tried from a random start, stepping 7 cells in a random direction order,
  until one is passable and reachable. Returns `{:ok, state}` in the walk
  state with the next walk time set past the walk, else `{:error, state}`.
  """
  @spec random_walk(MobState.t(), integer(), integer()) ::
          {:ok, MobState.t()} | {:error, MobState.t()}
  def random_walk(%MobState{} = state, now, mono) do
    modes = MobState.modes(state)

    if state.next_walktime > now or :no_random_walk in modes or not can_move?(state, mono) do
      {:error, state}
    else
      state = %{state | chase_target: nil}
      r = :rand.uniform(1 <<< 31) - 1
      rdir = :rand.uniform(4) - 1
      dx = rem(r, @random_walk_side) - @random_walk_span
      dy = rem(div(r, @random_walk_side), @random_walk_side) - @random_walk_span

      case try_random_cells(state, dx, dy, rdir, @random_walk_side * @random_walk_side) do
        {:ok, state} ->
          {:ok,
           %{
             MobState.set_state(state, :walk)
             | next_walktime: next_walktime(now) + walk_path_time(state)
           }}

        :error ->
          {:error, state}
      end
    end
  end

  defp try_random_cells(_state, _dx, _dy, _rdir, 0), do: :error

  defp try_random_cells(state, dx, dy, rdir, tries) do
    x = state.x + dx
    y = state.y + dy

    with true <- {x, y} != {state.x, state.y} and Cell.traversable?(state.map_name, x, y),
         {:ok, state} <- start_walk(state, x, y) do
      {:ok, state}
    else
      _ ->
        {dx, dy} = next_random_cell(dx, dy, rdir)
        try_random_cells(state, dx, dy, rdir, tries - 1)
    end
  end

  defp next_random_cell(dx, dy, 0), do: wrap_major(dx + @random_walk_span, dy, 1)
  defp next_random_cell(dx, dy, 1), do: wrap_major(dx - @random_walk_span, dy, -1)
  defp next_random_cell(dx, dy, 2), do: swap(wrap_major(dy + @random_walk_span, dx, 1))
  defp next_random_cell(dx, dy, 3), do: swap(wrap_major(dy - @random_walk_span, dx, -1))

  defp wrap_major(major, minor, sign) do
    if sign * major > @random_walk_span do
      minor = minor + sign * @random_walk_span

      minor =
        if sign * minor > @random_walk_span, do: minor - sign * @random_walk_side, else: minor

      {major - sign * @random_walk_side, minor}
    else
      {major, minor}
    end
  end

  defp swap({a, b}), do: {b, a}

  # The time to walk the current path: the walk speed per step, 14/10 of it
  # for a diagonal step.
  defp walk_path_time(%MobState{walk_path: path, calculated: calculated} = state) do
    speed = calculated.speed

    [{state.x, state.y} | path]
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.reduce(0, fn [{x1, y1}, {x2, y2}], acc ->
      if x1 != x2 and y1 != y2, do: acc + div(speed * 14, 10), else: acc + speed
    end)
  end

  # Starts a walk to `{x, y}` in the session (the think runs there); `{:ok,
  # state}` when the mob is walking afterwards.
  defp start_walk(%MobState{} = state, x, y, opts \\ []) do
    {:noreply, state} = MovementHandler.handle_move_to(state, x, y, opts)
    if walking?(state), do: {:ok, state}, else: {:error, state}
  end

  defp stop_walk(%MobState{movement_state: :moving} = state) do
    HitStop.cancel(state.pending_step)
    state = MobState.stop_movement(%{state | chase_target: nil})
    Movement.set_position(:mob, state.instance_id, state, state.map_name)
    state
  end

  defp stop_walk(state), do: %{state | chase_target: nil}

  @doc """
  Attacks `target_ref` once if it is in attack range, without changing the
  mob's target (an attack order such as Poison React's counter); the mob
  enters its attack state. An immediate swing stops the walk without releasing
  the chase target. A delayed order lets the walk continue, but reaching the
  chase target stops the walk without attacking it. The mob's slaves follow
  neither the single attack nor its chase, and the swing re-arms no attack timer.
  """
  @spec attack_once(MobState.t(), Ref.t()) :: MobState.t()
  def attack_once(%MobState{} = state, target_ref) do
    if target_in_attack_range?(state, target_ref),
      do: state |> order_attack(target_ref, System.system_time(:millisecond), :single) |> elem(0),
      else: state
  end

  # Swings at the target: an intercepted swing (a target status caught it,
  # dealing no damage) still advances the attack cadence, rests the AI for the
  # attack motion and, for a continuing attack, re-arms the attack timer; a
  # refused one drops the timer.
  defp execute_mob_attack(state, target_ref, now) do
    stop_walk? = state.single_attack and walking?(state)
    assist? = Assist.ready?(state, now)

    on_swing = fn mob ->
      mob = if stop_walk?, do: elem(MovementHandler.handle_force_stop(mob), 1), else: mob
      if assist?, do: Assist.call(mob, target_ref, now), else: mob
    end

    {result, state} =
      if stop_walk? or assist? do
        Combat.execute_mob_attack(state, target_ref, on_swing)
      else
        {Combat.execute_mob_attack(state, target_ref), state}
      end

    case result do
      result when result in [:ok, :intercepted] ->
        state =
          %{state | last_skill_id: nil} |> MobState.start_attack_delay(now) |> MobState.rest(now)

        if state.single_attack,
          do: state,
          else: MobState.arm_attack_timer(state, attack_ready_at(state))

      {:error, reason} ->
        Logger.debug("Mob #{state.instance_id} attack failed: #{inspect(reason)}")
        %{state | attack_timer_at: nil}
    end
  end
end
