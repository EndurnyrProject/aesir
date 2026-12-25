defmodule Aesir.ZoneServer.Mmo.MobSkill.Executor do
  @moduledoc """
  Turns a selected mob-skill row into a concrete effect.

  `resolve_target/2` maps the row's rAthena `target` code onto a live target
  (`{:unit, type, id}` or `{:ground, x, y, area}`); `execute/3` then dispatches
  through the real skill catalog: `Skill.Catalog.by_id/1` resolves the row's
  `skill_id` to its `Definition`, `Skill.Catalog.active_module_for/1` resolves
  the definition's name to its `Skill.Active` module. A skill unresolvable at
  either step is a no-op `:ok` — rare once the `Selector` gates on the same
  lookup, but still reachable on a target-invalidation race.

  A resolved module runs its `validate/4` (auto-defaulted to `:ok` by `use
  Skill` when the skill does not define one) against the row's adapted target,
  after a unit target passed the concealment check for the cast `phase`
  (`:cast_begin` for an instant cast, `:cast_end` when a cast bar completes),
  then `mob_cast/5` when the module exports it, otherwise `cast/4`.
  `run_cast/3` also tells whether the cast was refused before its effect ran,
  which decides whether the monster keeps the skill as its current skill.
  `validate/4` and `cast/4` always see the same *adapted* target; `mob_cast/5`
  always sees the *raw*, unadapted one plus the full row — a skill exporting
  both must not expect the two calls to agree on shape.

  A `:ground` skill always resolves to a cell (`mob_skills.yml` routinely gives
  ground skills a `target`/`self`/`friend`/`randomtarget` row - "center the
  ground effect on my target" - e.g. `SA_LANDPROTECTOR`, `PR_SANCTUARY`,
  `WZ_METEOR`), adapted to `{:ground, x, y}`. Unit skills retain a typed
  Homunculus ref while legacy player and mob targets remain bare IDs.

  Packet ownership: the combat primitives a skill's `cast/4`/`mob_cast/5` calls
  (e.g. `Combat.execute_magic_attack/3`) broadcast their own `SkillDamage`
  packets, so this module broadcasts only the mob cast bar — `SkillCasting` via
  `broadcast_casting/2` and its `CastCancel` counterpart via
  `broadcast_cast_cancel/1`.
  """

  require Logger

  alias Aesir.Net.CastCancel
  alias Aesir.Net.SkillCasting
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.MobSkill.Db
  alias Aesir.ZoneServer.Mmo.MobSkill.Selector
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.CastEnd
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Mob, as: MobCaster
  alias Aesir.ZoneServer.Mmo.Skill.CastExecution
  alias Aesir.ZoneServer.Mmo.Skill.Catalog, as: SkillCatalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.PlacementCheck
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @around_self [:around, :around1, :around2, :around3, :around4]
  @around_target [:around5, :around6, :around7, :around8]
  @around_radius %{
    around1: 1,
    around2: 2,
    around3: 3,
    around4: 4,
    around: 4,
    around5: 1,
    around6: 2,
    around7: 3,
    around8: 4
  }
  @mob_scope %{invocation: :mob, autocast_flag?: false}
  @friend_range 8
  @max_random_targets 30
  @max_cast_range 14
  @self_skill_range 9
  @area_size 14

  @typedoc "A resolved cast target: a concrete unit or a ground cell."
  @type target ::
          {:unit, :player | :mob | :homunculus | :skill_unit, integer()}
          | {:ground, integer(), integer(), atom()}

  @doc """
  Resolves the row's `target` code against the live world.

  A cast already begun keeps the target its start pinned (`cast_target/2`): a
  unit while it stays living and placed on the caster's map (a unit on another
  map, or detached from every map by a warp, ends the cast), a ground cell as
  pinned. Otherwise the row's anchor is chosen as the monster skill AI chooses
  it:

    * `randomtarget` rolls one of the first 30 living, visible enemies within
      the skill's cast range (`skill_cast_range/1`), in the map's block order.
    * `target` is the current target; a targeted skill of a monster that
      cannot attack falls back to its last attacker.
    * `master` is the living master; a monster without one anchors on itself,
      one whose master is gone falls back as `friend` does.
    * `friend` is the friend the row's `friendhpltmaxrate`/`friendhpinrate`
      (`hp_rate_friend/3`) or `friendstatuson`/`friendstatusoff`
      (`status_friend/3`) condition finds, otherwise the caster itself.
    * `self` and `around`/`around1..4` anchor on the caster; `around5..8`
      anchor on the current target for a ground skill and on the caster for
      a targeted one.

  A targeted skill takes the anchor itself, which must stand on the caster's
  map. A ground skill takes the anchor's cell on the caster's map; an `aroundN`
  row (`around` is `around4`) moves it to a random free cell within N cells
  the caster can walk straight to (the anchor's cell when none is found).
  """
  @spec resolve_target(MobState.t(), Db.row()) ::
          {:ok, target()}
          | {:error, :no_target | :unknown_skill | {:unsupported_target, atom()}}
  def resolve_target(
        %MobState{casting: %{row: row, unit_target: {:unit, type, id} = target}} = state,
        row
      ) do
    if {type, id} == self_ref(state) or present_unit?(state, type, id),
      do: {:ok, target},
      else: {:error, :no_target}
  end

  def resolve_target(%MobState{casting: %{row: row, ground_target: cell}}, row), do: {:ok, cell}

  def resolve_target(%MobState{} = state, row) do
    with {:ok, _anchor_cell, target} <- select_target(state, row),
         do: combo_target(state, row, target)
  end

  @doc """
  Chooses the target a cast starts against (`resolve_target/2`) and gates it
  as the cast start does: the anchor, and a ground skill's chosen cell, must
  lie within the skill's cast range (`skill_cast_range/1`, Chebyshev) with a
  clear projectile line beyond one cell and within 14 cells, and a skill that
  cannot target its caster refuses the caster. A refused row starts nothing.
  """
  @spec cast_target(MobState.t(), Db.row()) ::
          {:ok, target()}
          | {:error,
             :no_target
             | :unknown_skill
             | :out_of_range
             | :no_target_self
             | {:unsupported_target, atom()}}
  def cast_target(%MobState{} = state, row) do
    with {:ok, definition} <- definition(row),
         {:ok, anchor_cell, target} <- select_target(state, row),
         :ok <- check_cast_range(state, row, anchor_cell, target),
         {:ok, target} <- combo_target(state, row, target) do
      check_self_target(state, definition, target)
    end
  end

  # The row's anchor must pass its own range check before a combo redirects it.
  # An ongoing attack waives only the second range check, not placement.
  defp combo_target(%MobState{taekwon_combo: nil}, _row, target), do: {:ok, target}

  defp combo_target(state, row, target) do
    now = System.monotonic_time(:millisecond)

    with {type, id} = attacker <- TaekwonCombo.tumble_target(state, row.skill_id, now),
         true <- living_ref?(attacker),
         {:ok, cell} <- anchor_cell(state, attacker),
         {:ok, range} <- skill_cast_range(row) do
      if MobState.attacking?(state) or in_cast_range?(state, cell, range),
        do: {:ok, {:unit, type, id}},
        else: {:error, :out_of_range}
    else
      nil -> {:ok, target}
      _ -> {:error, :no_target}
    end
  end

  defp definition(row) do
    case SkillCatalog.by_id(row.skill_id) do
      {:ok, definition} -> {:ok, definition}
      :error -> {:error, :unknown_skill}
    end
  end

  defp select_target(state, row) do
    ground? = match?({:ok, %{target_type: :ground}}, SkillCatalog.by_id(row.skill_id))

    with {:ok, anchor} <- anchor(state, row, ground?),
         {:ok, anchor_cell} <- anchor_cell(state, anchor) do
      {:ok, anchor_cell, pin(state, row, ground?, anchor, anchor_cell)}
    end
  end

  defp anchor(state, %{target: :randomtarget} = row, _ground?) do
    with {:ok, range} <- skill_cast_range(row),
         [_ | _] = targets <- random_targets(state, range) do
      {:ok, Enum.at(targets, :rand.uniform(length(targets)) - 1)}
    else
      [] -> {:error, :no_target}
      :error -> {:error, :unknown_skill}
    end
  end

  defp anchor(state, %{target: :target}, ground?), do: target_anchor(state, ground?)

  defp anchor(state, %{target: area}, true) when area in @around_target,
    do: target_anchor(state, true)

  defp anchor(%MobState{master_id: nil} = state, %{target: :master}, _ground?),
    do: {:ok, self_ref(state)}

  defp anchor(%MobState{master_id: master_id} = state, %{target: :master} = row, _ground?) do
    if living_unit?(:mob, master_id),
      do: {:ok, {:mob, master_id}},
      else: {:ok, friend_or_self(state, row)}
  end

  defp anchor(state, %{target: :friend} = row, _ground?), do: {:ok, friend_or_self(state, row)}

  defp anchor(state, %{target: target}, _ground?)
       when target == :self or target in @around_self or target in @around_target,
       do: {:ok, self_ref(state)}

  defp anchor(_state, %{target: other}, _ground?), do: {:error, {:unsupported_target, other}}

  defp target_anchor(
         %MobState{target_ref: target_ref, attacked_ref: attacked_ref} = state,
         ground?
       ) do
    cond do
      living_ref?(target_ref) ->
        {:ok, target_ref}

      not ground? and not MobState.mode?(state, :can_attack) and living_ref?(attacked_ref) ->
        {:ok, attacked_ref}

      true ->
        {:error, :no_target}
    end
  end

  defp living_ref?({unit_type, unit_id}), do: living_unit?(unit_type, unit_id)
  defp living_ref?(nil), do: false

  defp friend_or_self(state, row) do
    condition_friend(state, Map.get(row, :condition)) || self_ref(state)
  end

  defp self_ref(%MobState{instance_id: id}), do: {:mob, id}

  # The anchor's cell, which must lie on the caster's map: a unit on another
  # map, or detached from every map by a warp, is no anchor.
  defp anchor_cell(%MobState{instance_id: id, x: x, y: y}, {:mob, id}), do: {:ok, {x, y}}

  defp anchor_cell(%MobState{map_name: map}, {unit_type, unit_id}) do
    case unit_position(unit_type, unit_id) do
      {:ok, {x, y, ^map}} -> {:ok, {x, y}}
      _elsewhere -> {:error, :no_target}
    end
  end

  defp pin(_state, _row, false, {unit_type, unit_id}, _anchor_cell),
    do: {:unit, unit_type, unit_id}

  defp pin(state, %{target: area}, true, _anchor, anchor_cell) do
    {x, y} =
      case Map.fetch(@around_radius, area) do
        {:ok, radius} ->
          Cell.random_traversable_near(
            state.map_name,
            anchor_cell,
            radius,
            &walkable_to?(state, &1)
          )

        :error ->
          anchor_cell
      end

    {:ground, x, y, area}
  end

  # The caster can walk the straight path onto the cell.
  defp walkable_to?(%MobState{x: x, y: y}, {x, y}), do: true

  defp walkable_to?(%MobState{map_name: map_name, x: x, y: y}, cell) do
    with {:ok, map_data} <- MapCache.get(map_name),
         {:ok, _path} <-
           Pathfinding.find_path(map_data, {x, y}, cell, easy: true, cells: :noreach) do
      true
    else
      _unreachable -> false
    end
  end

  defp check_cast_range(state, row, anchor_cell, target) do
    {:ok, range} = skill_cast_range(row)

    cells =
      case target do
        {:ground, x, y, _area} -> [anchor_cell, {x, y}]
        {:unit, _type, _id} -> [anchor_cell]
      end

    if Enum.all?(cells, &in_cast_range?(state, &1, range)),
      do: :ok,
      else: {:error, :out_of_range}
  end

  # Within range on the caster's map; beyond one cell the projectile line must
  # be clear, and nothing past the 14-cell sight is reachable.
  defp in_cast_range?(%MobState{map_name: map_name, x: x, y: y}, {tx, ty}, range) do
    distance = Geometry.chebyshev_distance(x, y, tx, ty)

    distance <= range and
      (distance < 2 or
         (distance <= @area_size and LineOfSight.clear?(map_name, {x, y}, {tx, ty})))
  end

  defp check_self_target(state, %Definition{no_target_self: true}, {:unit, :mob, id} = target) do
    if {:mob, id} == self_ref(state), do: {:error, :no_target_self}, else: {:ok, target}
  end

  defp check_self_target(_state, _definition, target), do: {:ok, target}

  @doc """
  Shows the row's emotion, then resolves its target and dispatches to its skill
  module. The emotion shows even when the cast then fails. At `:cast_end` (a
  timed cast completing) the mob's own state is checked before the skill runs
  (`Targeting.validate_cast_completion/3`).

  A cast refused before its effect runs (a target gone or off the caster's
  map, a caster that can no longer complete the cast, a failed `validate/4` or
  any other cast-end check) is `{:refused, reason}`. A pinned player who died
  on the map passes those checks and only skips the effect:
  `{:ran, {:error, :no_target}}`. The target's defense element can likewise
  skip the effect: `{:ran, {:error, :element_blocked}}`. Otherwise, `{:ran, result}`
  carries what it returned, `:ok`, `{:ok, mob_state}` when it changed its
  caster, or `{:error, reason}`. A skill unresolvable in the catalog ran as a
  no-op `:ok`.
  """
  @spec run_cast(MobState.t(), Db.row(), Targeting.skill_use_phase()) ::
          {:refused, term()} | {:ran, :ok | {:ok, MobState.t()} | {:error, term()}}
  def run_cast(%MobState{} = state, row, phase) do
    maybe_emote(state, row)

    case cast_end_target(state, row) do
      {:ok, target} -> dispatch(state, target, row, phase)
      {:error, reason} -> {:refused, reason}
    end
  end

  # A pinned player who died on the caster's map is still the cast's target:
  # the cast-end checks run on them and only the effect is skipped. A dead
  # monster or Homunculus has left the map.
  defp cast_end_target(
         %MobState{casting: %{row: row, unit_target: {:unit, :player, id} = target}} = state,
         row
       ) do
    if match?({:ok, _unit}, UnitRegistry.get_unit(:player, id)) and
         on_caster_map?(state, :player, id),
       do: {:ok, target},
       else: {:error, :no_target}
  end

  defp cast_end_target(state, row), do: resolve_target(state, row)

  @doc """
  Runs the cast as `run_cast/3` does. A refusal and an effect error both
  surface as `{:error, reason}`, a clean abort, never a crash; otherwise the
  effect's `:ok` or `{:ok, mob_state}`.
  """
  @spec execute(MobState.t(), Db.row(), Targeting.skill_use_phase()) ::
          :ok | {:ok, MobState.t()} | {:error, term()}
  def execute(%MobState{} = state, row, phase \\ :cast_begin) do
    case run_cast(state, row, phase) do
      {:refused, reason} -> {:error, reason}
      {:ran, result} -> result
    end
  end

  @doc """
  Checks that the row's resolved unit target is not concealed from the mob at
  `phase` (`Targeting.validate_skill_use/4`); a ground target or ground skill
  (checked without a target), a target that cannot be resolved or a skill
  missing from the catalog passes, since `execute/3` reports those itself.
  """
  @spec check_target(MobState.t(), Db.row(), Targeting.skill_use_phase()) ::
          :ok | {:error, :caster_restricted | :target_restricted | :target_concealed}
  def check_target(%MobState{} = state, row, phase) do
    with {:ok, target} <- resolve_target(state, row),
         {:ok, definition} <- SkillCatalog.by_id(row.skill_id) do
      check_concealment(state, target, definition, phase)
    else
      _unresolved -> :ok
    end
  end

  @doc """
  Broadcasts the `SkillCasting` cast bar from the caster's cell.

  `property` carries the skill's element id when the catalog defines one (the
  client colors the bar by it); the unit-target/x-y convention mirrors the
  player cast bar (`target_id` for unit casts, zeroed coordinates).
  """
  @spec broadcast_casting(MobState.t(), Db.row()) :: :ok
  def broadcast_casting(%MobState{} = state, row) do
    packet = %SkillCasting{
      src_id: state.instance_id,
      target_id: casting_target_id(state),
      x: 0,
      y: 0,
      skill_id: row.skill_id,
      property: property(row.skill_id),
      cast_time: row.cast_time
    }

    Broadcast.to_in_range(state.map_name, state.x, state.y, Config.view_range(), packet)
  end

  @doc """
  Broadcasts the `CastCancel` that clears the cast bar `broadcast_casting/2` put up.

  Every mob cast abort routes here (status effects that interrupt skill use
  and the forced `MobSession.interrupt_cast/1`), so an aborted cast never leaves the bar
  running on the client. Unlike the player cancel there is no separate
  self-directed send: a mob has no session of its own to notify.
  """
  @spec broadcast_cast_cancel(MobState.t()) :: :ok
  def broadcast_cast_cancel(%MobState{} = state) do
    packet = %CastCancel{gid: state.instance_id}

    Broadcast.to_in_range(state.map_name, state.x, state.y, Config.view_range(), packet)
  end

  defp casting_target_id(%MobState{casting: %{unit_target: {:unit, _type, id}}}), do: id
  defp casting_target_id(state), do: target_id(state.target_ref)

  defp target_id(nil), do: 0
  defp target_id({_type, id}), do: id

  defp maybe_emote(%MobState{instance_id: instance_id}, row) do
    case Map.get(row, :emotion) do
      nil -> :ok
      emotion -> Emote.show({:mob, instance_id}, emotion)
    end
  end

  defp dispatch(state, target, row, phase) do
    with {:ok, definition} <- SkillCatalog.by_id(row.skill_id),
         {:ok, module} <- SkillCatalog.active_module_for(definition.name) do
      run(module, state, target, row, definition, phase)
    else
      :error ->
        Logger.debug("MobSkill: #{row.skill} (#{row.skill_id}) has no active module, skipping")
        {:ran, :ok}
    end
  end

  defp run(module, state, target, row, definition, phase) do
    with :ok <- check_support_status(state, definition),
         :ok <- check_completion_caster(state, definition, phase),
         :ok <- check_concealment(state, target, definition, phase),
         {:ok, adapted_target} <- adapt_target(target, definition, state),
         :ok <- check_placement(state, definition, adapted_target),
         :ok <-
           CastConditions.validate_skill(module, state, adapted_target, row.level, definition),
         :ok <- check_castend_target(state, target, definition),
         :ok <- check_walk_path(state, definition, target) do
      cond do
        CastConditions.dead_target_skip?(definition, target) ->
          {:ran, {:error, :no_target}}

        CastConditions.element_blocked?(definition, state, target) ->
          {:ran, {:error, :element_blocked}}

        true ->
          {:ran, invoke(module, state, target, adapted_target, row, definition)}
      end
    else
      {:error, reason} -> {:refused, reason}
    end
  end

  defp check_support_status(state, %{target_type: type})
       when type in [:target_ally, :target_any] do
    if StatusInterpreter.support_blocked?(:mob, state.instance_id),
      do: {:error, :status_blocked},
      else: :ok
  end

  defp check_support_status(_state, _definition), do: :ok

  defp check_completion_caster(state, definition, :cast_end),
    do: Targeting.validate_cast_completion(concealment_caster(state), definition)

  defp check_completion_caster(_state, _definition, _phase), do: :ok

  defp check_concealment(_state, _target, %{target_type: :ground}, _phase), do: :ok

  defp check_concealment(state, {:unit, type, id}, definition, phase) do
    Targeting.validate_skill_use(
      concealment_caster(state),
      %{unit_type: type, unit_id: id},
      definition,
      phase
    )
  end

  defp check_concealment(_state, _target, _definition, _phase), do: :ok

  defp concealment_caster(%MobState{instance_id: id} = state) do
    %{
      unit_type: :mob,
      unit_id: id,
      class: MobState.monster_class(state),
      detector: MobState.detector?(state)
    }
  end

  # The reference path-searches the cast line for every damage cast before its
  # implementation: a blocked line aborts the cast with no effect and no pacing.
  defp check_walk_path(state, definition, adapted_target) do
    if Definition.cast_type(definition) == :damage and walk_line_blocked?(state, adapted_target),
      do: {:error, :projectile_blocked},
      else: :ok
  end

  defp walk_line_blocked?(state, {:unit, type, id}) when is_atom(type) do
    case unit_position(type, id) do
      {:ok, {tx, ty, map_name}} -> blocked_line?(state, map_name, {tx, ty})
      {:error, _reason} -> false
    end
  end

  defp walk_line_blocked?(_state, _target), do: false

  defp blocked_line?(state, map_name, {tx, ty}) do
    map_name == state.map_name and {state.x, state.y} != {tx, ty} and
      not LineOfSight.clear?(map_name, {state.x, state.y}, {tx, ty})
  end

  # A ground cast end checks the unit placement as a monster: only a unit
  # already reiterated in the area refuses it.
  defp check_placement(%MobState{} = state, definition, {:ground, x, y}),
    do: PlacementCheck.check(definition, {:mob, state.instance_id}, state.map_name, {x, y}, :mob)

  defp check_placement(_state, _definition, _target), do: :ok

  # A skill-unit cell is judged as a player's cast at one is.
  defp check_castend_target(state, {:unit, :skill_unit, id}, definition),
    do: CastConditions.check_castend_target(state, {:unit, id}, definition)

  defp check_castend_target(
         %MobState{instance_id: caster_id} = state,
         {:unit, type, id},
         definition
       ) do
    cond do
      Targeting.castend_immune?({:mob, caster_id}, {:unit, {type, id}}, definition) ->
        {:error, {:not_ok, :silent}}

      reason = Targeting.castend_refusal({:mob, caster_id}, {:unit, {type, id}}, definition) ->
        {:error, reason}

      not castend_relation?(state, {type, id}, definition) ->
        {:error, :invalid_target}

      Targeting.fogged_out?({:unit, {type, id}}, definition) ->
        {:error, :fogged_out}

      true ->
        :ok
    end
  end

  defp check_castend_target(_state, _target, _definition), do: :ok

  # Dispell is an attack that also reaches the caster's party and guild, not neutral units.
  defp castend_relation?(state, {type, id} = ref, %Definition{target_type: kind, name: name})
       when kind == :target_enemy or name == :sa_dispell do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, unit, _pid}} ->
        allowed_relation?(state, ref, unit, name)

      {:error, :not_found} ->
        false
    end
  end

  defp castend_relation?(state, ref, definition),
    do: Targeting.mob_support_allowed?(state, ref, definition)

  defp allowed_relation?(state, {type, id} = ref, unit, name) do
    cond do
      name == :pr_lexdivina and StatusStorage.has_status?(type, id, :sc_silence) -> true
      ref == self_ref(state) -> false
      name == :sa_dispell -> Targeting.enemy?(state, unit) or Targeting.ally?(state, unit)
      true -> Targeting.enemy?(state, unit)
    end
  end

  defp invoke(module, state, raw_target, adapted_target, row, definition) do
    Origin.with_skill(definition.name, {:mob, state.instance_id}, @mob_scope, fn ->
      result =
        settle_attack(state, definition, fn ->
          run_effect(module, state, raw_target, adapted_target, row, definition)
        end)

      unless match?({:error, _reason}, result),
        do: CastEnd.complete_unit({:mob, state.instance_id}, definition, raw_target)

      result
    end)
  end

  defp settle_attack(%MobState{taekwon_combo: nil}, _definition, effect), do: effect.()

  defp settle_attack(state, definition, effect) do
    case Origin.collect_skill_attacks(effect) do
      {:ok, true} -> {:ok, MobCaster.on_skill_attack(state, state, definition)}
      {{:ok, changed}, true} -> {:ok, MobCaster.on_skill_attack(changed, state, definition)}
      {result, _attacked?} -> result
    end
  end

  defp run_effect(module, state, raw_target, adapted_target, row, definition) do
    cond do
      CastConditions.support_at_skill_unit?(definition, adapted_target) ->
        module
        |> CastExecution.cast_at_skill_unit(state, adapted_target, row.level, definition)
        |> collapse(state)

      function_exported?(module, :mob_cast, 5) ->
        state |> module.mob_cast(raw_target, row.level, definition, row) |> mob_cast_result()

      function_exported?(module, :cast_with_origin, 5) ->
        state
        |> module.cast_with_origin(adapted_target, row.level, definition, :mob)
        |> collapse(state)

      true ->
        state |> module.cast(adapted_target, row.level, definition) |> collapse(state)
    end
  end

  defp mob_cast_result(:ok), do: :ok
  defp mob_cast_result({:ok, %MobState{}} = changed), do: changed
  defp mob_cast_result({:error, _reason} = error), do: error

  defp adapt_target({:unit, :homunculus, id}, _definition, _state),
    do: {:ok, {:unit, {:homunculus, id}}}

  defp adapt_target({:unit, _unit_type, id}, _definition, _state), do: {:ok, {:unit, id}}
  defp adapt_target({:ground, x, y, _area}, _definition, _state), do: {:ok, {:ground, x, y}}

  defp collapse({:ok, state}, state), do: :ok
  defp collapse({:ok, %MobState{}} = changed, _state), do: changed
  defp collapse({:ok, state, :no_consume}, previous), do: collapse({:ok, state}, previous)
  defp collapse(:ok, _state), do: :ok
  defp collapse({:failed, caster, _reason}, previous), do: collapse({:ok, caster}, previous)

  defp collapse({:failed, caster, _reason, _variant}, previous),
    do: collapse({:ok, caster}, previous)

  defp collapse({:skipped, _caster, _reason}, _state), do: :ok
  defp collapse({:error, _reason} = error, _state), do: error

  defp property(skill_id) do
    case SkillCatalog.by_id(skill_id) do
      {:ok, definition} -> ElementModifiers.id(definition.element)
      :error -> 0
    end
  end

  defp condition_friend(state, %{type: :friendhpltmaxrate, value: max_rate}),
    do: hp_rate_friend(state, 0, max_rate)

  defp condition_friend(state, %{type: :friendhpinrate, value: min_rate, val1: max_rate}),
    do: hp_rate_friend(state, min_rate, max_rate)

  defp condition_friend(state, %{type: type, value: status})
       when type in [:friendstatuson, :friendstatusoff],
       do: status_friend(state, type == :friendstatuson, status)

  defp condition_friend(_state, _condition), do: nil

  @doc """
  The friend a `friendhpltmaxrate`/`friendhpinrate` row finds: within 8 cells
  of the caster in the map's block order, the first unit other than the caster
  that is not its enemy and whose HP rate (`100 * (hp / max_hp)` as a
  double, truncated) lies in `min_rate..max_rate`. A player-owned summon looks
  among players and respects its owner's allegiance on versus maps; other
  monsters look among monsters. A dead player still counts (at 0%); a dead
  monster has left the map. `nil` when none qualifies.
  """
  @spec hp_rate_friend(MobState.t(), integer(), integer()) :: {:player | :mob, integer()} | nil
  def hp_rate_friend(%MobState{} = state, min_rate, max_rate) do
    unit_type = if state.owner_player_id, do: :player, else: :mob

    state.map_name
    |> SpatialIndex.units_in_area(
      state.x - @friend_range,
      state.y - @friend_range,
      state.x + @friend_range,
      state.y + @friend_range
    )
    |> Enum.find(fn {type, _id} = ref ->
      type == unit_type and ref != {:mob, state.instance_id} and
        friend_in_rate?(state, ref, min_rate, max_rate)
    end)
  end

  defp friend_in_rate?(caster, {unit_type, unit_id}, min_rate, max_rate) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, unit, _pid}} ->
        on_map?(unit) and not Targeting.enemy?(caster, unit) and
          rate_within?(hp_rate(unit), min_rate, max_rate)

      {:error, :not_found} ->
        false
    end
  end

  defp on_map?(%MobState{} = mob), do: Unit.living?(mob)
  defp on_map?(%PlayerState{}), do: true

  defp hp_rate(%MobState{hp: hp, calculated: calculated}), do: percentage(hp, calculated.max_hp)

  defp hp_rate(%PlayerState{stats: stats}),
    do: percentage(stats.current_state.hp, stats.derived_stats.max_hp)

  defp percentage(_hp, max_hp) when max_hp <= 0, do: nil
  defp percentage(hp, max_hp), do: trunc(100 * (hp / max_hp))

  defp rate_within?(nil, _min_rate, _max_rate), do: false
  defp rate_within?(rate, min_rate, max_rate), do: rate >= min_rate and rate <= max_rate

  @doc """
  The cast range a mob skill row searches and casts at: the skill's declared
  range for the row's level, a negative one taken as its magnitude, capped at
  14, and 9 for a self-ranged skill. `:error` for a skill missing from the
  catalog.
  """
  @spec skill_cast_range(Db.row()) :: {:ok, pos_integer()} | :error
  def skill_cast_range(%{skill_id: skill_id, level: level}) do
    with {:ok, definition} <- SkillCatalog.by_id(skill_id) do
      range = definition |> Definition.range_at_level(level) |> abs() |> min(@max_cast_range)
      {:ok, if(range == 0, do: @self_skill_range, else: range)}
    end
  end

  # The enemies the random roll indexes: living units in the square of `range`
  # cells around the mob it can see and may attack (not invincible, not
  # immune), in the map's block order,
  # at most the first 30.
  defp random_targets(%MobState{} = state, range) do
    viewer = concealment_caster(state)

    state.map_name
    |> SpatialIndex.units_in_area(
      state.x - range,
      state.y - range,
      state.x + range,
      state.y + range
    )
    |> Enum.reject(&(&1 == {:mob, state.instance_id}))
    |> Enum.filter(&random_target?(state, viewer, &1))
    |> Enum.take(@max_random_targets)
  end

  defp random_target?(caster, viewer, {unit_type, unit_id} = ref) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, unit, _pid}} ->
        Unit.living?(unit) and visible?(viewer, ref) and not Invincibility.active?(unit) and
          Targeting.enemy?(caster, unit)

      {:error, :not_found} ->
        false
    end
  end

  defp visible?(viewer, {:player, id}),
    do: Targeting.attack_visible?(viewer, %{unit_type: :player, unit_id: id})

  defp visible?(_viewer, _ref), do: true

  @doc """
  The friend a `friendstatuson`/`friendstatusoff` row finds: within 8 cells of
  the caster in the map's block order, the last monster other than the caster
  that is not its enemy and has (`on?`) or lacks the status
  (`Selector.status_matches?/3`). `nil` when none qualifies.
  """
  @spec status_friend(MobState.t(), boolean(), atom() | integer()) :: {:mob, integer()} | nil
  def status_friend(%MobState{} = state, on?, status) do
    state.map_name
    |> SpatialIndex.units_in_area(
      state.x - @friend_range,
      state.y - @friend_range,
      state.x + @friend_range,
      state.y + @friend_range
    )
    |> Enum.filter(fn {type, id} = ref ->
      type == :mob and ref != {:mob, state.instance_id} and
        friend_with_status?(state, id, on?, status)
    end)
    |> List.last()
  end

  defp friend_with_status?(caster, id, on?, status) do
    case UnitRegistry.get_unit(:mob, id) do
      {:ok, {_module, unit, _pid}} ->
        Unit.living?(unit) and not Targeting.enemy?(caster, unit) and
          :mob
          |> StatusStorage.get_unit_statuses(id)
          |> Enum.map(& &1.type)
          |> Selector.status_matches?(on?, status)

      {:error, :not_found} ->
        false
    end
  end

  @doc """
  Reads the active-attack counter on `ref`, never chase or idle intent.
  The eight-bit counter loses excess increments at saturation; departures
  decrement its stored value rather than reconstructing a fresh count.
  """
  @spec count_targeting({atom(), integer()}) :: non_neg_integer()
  defdelegate count_targeting(ref), to: UnitRegistry, as: :target_count

  @doc "Counts the monsters within the square visual area of the mob, itself included."
  @spec count_nearby_mobs(MobState.t()) :: non_neg_integer()
  def count_nearby_mobs(%MobState{} = state) do
    :mob
    |> SpatialIndex.get_units_in_area(
      state.map_name,
      state.x - @area_size,
      state.y - @area_size,
      state.x + @area_size,
      state.y + @area_size
    )
    |> length()
  end

  defp living_unit?(:skill_unit, cell_id), do: match?({:ok, _cell}, CombatTarget.present(cell_id))

  defp living_unit?(unit_type, unit_id) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, state, _pid}} -> Unit.living?(state)
      _ -> false
    end
  end

  # A row's unit target must be living and placed on the caster's map: a unit
  # on another map, or detached from every map by a warp, refuses the cast.
  defp present_unit?(state, unit_type, unit_id),
    do: living_unit?(unit_type, unit_id) and on_caster_map?(state, unit_type, unit_id)

  defp on_caster_map?(%MobState{map_name: map}, unit_type, unit_id),
    do: match?({:ok, {_x, _y, ^map}}, unit_position(unit_type, unit_id))

  # A skill-unit cell stands where it is stored, indexed or not.
  defp unit_position(:skill_unit, cell_id) do
    with {:ok, :skill_unit, position} <- CombatTarget.present_position(cell_id),
         do: {:ok, position}
  end

  defp unit_position(unit_type, unit_id), do: SpatialIndex.get_unit_position(unit_type, unit_id)
end
