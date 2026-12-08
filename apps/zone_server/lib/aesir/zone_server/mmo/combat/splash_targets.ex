defmodule Aesir.ZoneServer.Mmo.Combat.SplashTargets do
  @moduledoc """
  Selects the valid offensive targets for a center+radius splash/footprint.

  Shared by the splash attack paths and ground skill-unit behaviours (e.g.
  Storm Gust) so the target filter — including the dead-mob guard — lives in
  one place.
  """

  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell, as: SkillUnitCell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombatTarget
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Returns the `{unit_type, unit_id}` units that are in the square of `radius`
  cells around `{cx, cy}`, are living enemies of the caster, and are alive, in
  the map's block order.

  `hits_caster` (default `false`) is the Grand Cross exception: when `true`
  the caster is not excluded from its own selection on the caster-identity
  check alone. `target_skill_units: true` additionally admits only live,
  targetable trap cells; `hits_ice_wall: true` admits live Ice Wall cells as
  enemies of any caster, whoever placed them. All other skill units remain
  excluded.
  `shoot_range_los: true` skips a target behind a wall from `{cx, cy}`, as a
  range search does; `area_los: true` skips one behind a wall from the middle
  of the square clipped to the map's bounds, as an area search does.
  `authorize: fun` replaces the living-enemy relation with `fun.(caster,
  target)` for a skill whose reference target set is not just the caster's
  enemies (Self Destruction); geometry, liveness and line of sight still apply.
  """
  @spec select(
          String.t(),
          {integer(), integer()},
          non_neg_integer(),
          integer() | map(),
          boolean(),
          keyword()
        ) :: [Ref.t()]
  def select(map_name, center, radius, caster, hits_caster \\ false, opts \\ [])

  def select(map_name, center, radius, caster, hits_caster, opts) do
    select_with(
      map_name,
      center,
      radius,
      caster,
      hits_caster,
      opts,
      selection_authorization(Keyword.get(opts, :authorize))
    )
  end

  defp selection_authorization(nil), do: &splash_hittable?/4

  defp selection_authorization(authorize) when is_function(authorize, 2),
    do: fn caster, target, _target_ref, _caster_ref -> authorize.(caster, target) end

  @doc """
  Counts the enemy characters (players, monsters, homunculi) in the square of
  `radius` cells around `{cx, cy}`, the divisor of a skill that splits its
  damage among its targets.

  Unlike `select/6` it checks no line of sight and never counts a skill unit
  (trap or Ice Wall). A hidden enemy counts, and so does a dead player, who
  stays on the map; the caster and an invincible or GM-invisible player do not.
  """
  @spec count_enemies(String.t(), {integer(), integer()}, non_neg_integer(), Combatant.t()) ::
          non_neg_integer()
  def count_enemies(map_name, {cx, cy}, radius, %Combatant{} = caster) do
    caster_ref = {caster.unit_type, caster.unit_id}

    map_name
    |> SpatialIndex.get_all_units_in_range(cx, cy, radius)
    |> Enum.count(fn target_ref ->
      CombatTarget.combat_unit?(target_ref) and target_ref != caster_ref and
        countable_enemy?(caster, target_ref)
    end)
  end

  defp countable_enemy?(caster, {unit_type, unit_id}) do
    with {:ok, _pid, target_state, _target_type} <- TargetResolver.resolve(unit_type, unit_id),
         {:ok, target} <- splash_target_combatant(target_state) do
      Targeting.targetable?(target) and
        Targeting.validate_counted_enemy(caster, target) == :ok
    else
      _unavailable -> false
    end
  end

  @doc """
  Keeps the `refs` that `select/6` would accept regardless of where they stand:
  living enemies of the caster (living targetable trap cells too with
  `target_skill_units: true`, and Ice Wall cells with `hits_ice_wall: true`), excluding the caster itself. Order is kept.

  `field: group` authorizes as `select_field/4` does instead, including its
  own caster when the field's target category permits it.
  """
  @spec eligible([Ref.t()], integer() | map(), keyword()) :: [Ref.t()]
  def eligible(refs, caster, opts \\ []) do
    caster = resolve_splash_caster(caster)
    caster_ref = {caster.unit_type, caster.unit_id}
    field = Keyword.get(opts, :field)
    authorized? = authorization(field)

    Enum.filter(refs, fn target_ref ->
      selectable_target?(target_ref, opts) and
        not CombatTarget.own_caster?(target_ref, caster_ref, not is_nil(field)) and
        match?(
          {:ok, _target},
          authorized_target(caster, target_ref, caster_ref, authorized?)
        )
    end)
  end

  defp authorization(nil), do: &splash_hittable?/4
  defp authorization(%Group{} = group), do: field_authorization(group)

  defp field_authorization(group) do
    fn field_caster, target, _target_ref, _caster_ref ->
      Targeting.validate_field_target(group, field_caster, target) == :ok
    end
  end

  @doc """
  Returns living targets selected by a supported player-owned field.

  Geometry and liveness match `select/6`, but target authorization is tied to
  the group's exact caster, map, skill identity, and saved target category.
  """
  @spec select_field(Group.t(), {integer(), integer()}, non_neg_integer(), Combatant.t()) ::
          [Ref.t()]
  def select_field(%Group{} = group, center, radius, caster) do
    select_field(group, center, radius, caster, [])
  end

  @doc "Same as `select_field/4`, with the existing projectile line-of-sight option."
  @spec select_field(
          Group.t(),
          {integer(), integer()},
          non_neg_integer(),
          Combatant.t(),
          keyword()
        ) :: [Ref.t()]
  def select_field(%Group{} = group, center, radius, caster, opts) do
    selection_opts = Keyword.take(opts, [:shoot_range_los])

    select_with(
      group.map_name,
      center,
      radius,
      caster,
      true,
      selection_opts,
      field_authorization(group)
    )
  end

  defp select_with(map_name, {cx, cy}, radius, caster, hits_caster, opts, target_authorized?) do
    caster = resolve_splash_caster(caster)
    caster_ref = {caster.unit_type, caster.unit_id}

    case wall_check_origin(map_name, {cx, cy}, radius, opts) do
      {:ok, wall_origin} ->
        map_name
        |> SpatialIndex.get_all_units_in_range(cx, cy, radius)
        |> Enum.filter(fn target_ref ->
          selectable_target?(target_ref, opts) and
            not CombatTarget.own_caster?(target_ref, caster_ref, hits_caster) and
            offensive_target?(caster, target_ref, caster_ref, wall_origin, target_authorized?)
        end)

      {:error, :not_found} ->
        []
    end
  end

  defp wall_check_origin(map_name, center, radius, opts) do
    cond do
      Keyword.get(opts, :area_los, false) -> area_midpoint(map_name, center, radius)
      Keyword.get(opts, :shoot_range_los, false) -> {:ok, center}
      true -> {:ok, nil}
    end
  end

  defp area_midpoint(map_name, {cx, cy}, radius) do
    with {:ok, %MapData{xs: xs, ys: ys}} <- MapCache.get(map_name) do
      {:ok, {clipped_midpoint(cx, radius, xs), clipped_midpoint(cy, radius, ys)}}
    end
  end

  defp clipped_midpoint(center, radius, size) do
    low = max(center - radius, 0)
    high = min(center + radius, size - 1)
    low + div(high - low, 2)
  end

  defp selectable_target?(target_ref, opts) do
    CombatTarget.combat_unit?(target_ref) or
      (Keyword.get(opts, :target_skill_units, false) and TrapCombatTarget.targetable?(target_ref)) or
      (Keyword.get(opts, :hits_ice_wall, false) and CombatTarget.ice_wall?(target_ref))
  end

  defp offensive_target?(caster, target_ref, caster_ref, wall_origin, target_authorized?) do
    case authorized_target(caster, target_ref, caster_ref, target_authorized?) do
      {:ok, target} -> splash_visible?(caster.map_name, wall_origin, target.position)
      :error -> false
    end
  end

  defp authorized_target(caster, {unit_type, target_id} = target_ref, caster_ref, authorized?) do
    with {:ok, _pid, target_state, _target_type} <-
           TargetResolver.resolve(unit_type, target_id),
         {:ok, target} <- splash_target_combatant(target_state),
         true <- target_living?(target_ref, target_state),
         true <- authorized?.(caster, target, target_ref, caster_ref) do
      {:ok, target}
    else
      _unavailable -> :error
    end
  end

  defp splash_target_combatant(%SkillUnitCell{} = cell) do
    if SkillUnitCell.flag?(cell, :icewall),
      do: {:ok, CombatTarget.to_combatant(cell)},
      else: TrapCombatTarget.to_combatant(cell)
  end

  defp splash_target_combatant(target_state),
    do: {:ok, target_state.__struct__.to_combatant(target_state)}

  defp splash_visible?(_map_name, nil, _target), do: true
  defp splash_visible?(map_name, origin, target), do: LineOfSight.clear?(map_name, origin, target)

  defp target_living?({:skill_unit, _cell_id}, _target_state), do: true
  defp target_living?(_target_ref, target_state), do: Unit.living?(target_state)

  # Hits its own caster only reaches here when the skill allowed it (Grand
  # Cross), past the identity exclusion above; the general enemy check would
  # otherwise reject the caster as its own target.
  defp splash_hittable?(_caster, _target, target_ref, target_ref), do: true

  defp splash_hittable?(caster, %{unit_type: :skill_unit} = target, _target_ref, _caster_ref),
    do: skill_unit_permitted?(caster, target)

  defp splash_hittable?(caster, target, _target_ref, _caster_ref),
    do: splash_enemy?(caster, target)

  @doc """
  Whether a skill-unit cell admitted as an enemy of any caster (a trap, an Ice
  Wall) may still be struck: the caster's master is not banned from the cell's
  placer, and the placer is not immune to the caster's attacks.
  """
  @spec skill_unit_permitted?(Combatant.t() | Ref.t() | map(), Combatant.t() | Ref.t()) ::
          boolean()
  def skill_unit_permitted?(%{relation_unavailable: true, unit_id: id}, target),
    do: skill_unit_permitted?({:player, id}, target)

  def skill_unit_permitted?(caster, target) do
    not CombatPermissions.blocked?(caster, target) and
      not CombatPermissions.immune?(caster, target)
  end

  defp resolve_splash_caster(%{unit_type: _unit_type} = caster), do: caster

  defp resolve_splash_caster(caster_id) do
    case UnitRegistry.get_unit(:player, caster_id) do
      {:ok, {module, state, _pid}} -> module.to_combatant(state)
      _ -> %{unit_type: :player, unit_id: caster_id, relation_unavailable: true}
    end
  end

  # If the caster's relation snapshot is unavailable, retain the old safe PvE
  # fallback: mobs remain targetable, but players are not.
  defp splash_enemy?(%{relation_unavailable: true}, %{unit_type: :player}), do: false
  defp splash_enemy?(caster, target), do: Targeting.validate_enemy(caster, target) == :ok
end
