defmodule Aesir.ZoneServer.Mmo.Skill.Unit.Registration do
  @moduledoc """
  The placement rules applied when a prepared group is registered: the
  serial reiteration check, per-caster exclusive families, the empty-footprint
  refusal, skill metadata, Land Protector, the element-field refusal over other
  units and the handler's own scheduling, in that order, before the group is
  stored.

  Every function runs inside `Skill.Unit.Manager`, except `family_donor/1`,
  which the casting process calls when it samples its placement time.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.GroupLifecycle
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Handler
  alias Aesir.ZoneServer.Mmo.Skill.Unit.PlacementCheck
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage

  @venom_dust_skill_id 140
  @element_fields [:sa_volcano, :sa_deluge, :sa_violentgale]

  @type rng :: (pos_integer() -> non_neg_integer())

  @typedoc """
  A family placement's time and the caster's oldest member read just before it
  (`family_donor/1`).
  """
  @type family_sample :: {integer(), Group.t() | nil}

  @doc "Applies every placement rule to a group and stores it."
  @spec register(
          Group.t(),
          :prepared | {Ground.placement(), family_sample()},
          (-> integer()),
          rng()
        ) ::
          {:ok, Group.t()} | {:error, term()}
  def register(%Group{} = group, placement, clock, rng) do
    with :ok <- ensure_not_reiterated(group),
         group = prepare(group, placement, clock),
         {:ok, group} <- ensure_cells(group),
         {:ok, group} <- add_venom_dust_metadata(group),
         {:ok, group} <- apply_land_protector(group),
         {:ok, group} <- drop_unit_covered_cells(group),
         {:ok, group} <- schedule(group, rng) do
      GroupLifecycle.register(group)
    end
  end

  # The cast already checked its placement, but another caster may have placed
  # a reiterated unit since; registrations run one at a time here, so the
  # second of two racing placements is refused as the source's serial cast end
  # would refuse it.
  defp ensure_not_reiterated(%Group{} = group) do
    with {:ok, definition} <- Catalog.by_id(group.skill_id),
         true <-
           PlacementCheck.reiteration_blocked?(
             definition,
             group.caster_type,
             group.map_name,
             group.center
           ) do
      {:error, :unit_placement_refused}
    else
      _placeable -> :ok
    end
  end

  defp prepare(group, {placement, {sampled_at, donor}}, clock) do
    remaining = apply_exclusive_family(group, sampled_at, donor)
    Unit.prepare_placement(group, placement, clock.(), remaining || placement.duration)
  end

  # Direct registration supplies the finished footprint and timer base. Sample
  # the donor independently of that caller-supplied stamp here as well.
  defp prepare(group, :prepared, clock) do
    donor = family_donor(group)

    case apply_exclusive_family(group, clock.(), donor) do
      nil -> group
      remaining -> %{group | expires_at: group.created_at + remaining}
    end
  end

  @doc """
  The caster's oldest family member a `:when_held` placement of `group` may
  inherit its time from, or `nil`.

  The casting process reads it just before it samples its placement time, so
  the placement keeps the member's time even when the member expires before the
  registration runs.
  """
  @spec family_donor(Group.t()) :: Group.t() | nil
  def family_donor(%Group{lifecycle_policy: policy} = group) do
    case clear_family(policy) do
      {family, :when_held} ->
        group
        |> caster_groups(&(&1.lifecycle_policy.exclusive_family == family))
        |> List.first()

      _no_donor ->
        nil
    end
  end

  # Per-caster family exclusivity, before any cell refusal so an empty
  # footprint still clears. A :when_held member clears the caster's family
  # members and companions only when it holds a member, and may inherit the
  # sampled donor's remaining duration. An :always member and a companion
  # clear them unconditionally and keep their own duration. Other casters'
  # groups are untouched.
  defp apply_exclusive_family(%Group{lifecycle_policy: policy} = group, sampled_at, donor) do
    case clear_family(policy) do
      nil ->
        nil

      {family, mode} ->
        members = caster_groups(group, &(&1.lifecycle_policy.exclusive_family == family))

        if mode == :when_held and members == [] and is_nil(donor) do
          nil
        else
          remaining = family_duration(group, mode, donor, sampled_at)

          cancel(
            members ++ caster_groups(group, &(&1.lifecycle_policy.family_companion == family))
          )

          remaining
        end
    end
  end

  defp clear_family(%{exclusive_family: nil, family_companion: nil}), do: nil
  defp clear_family(%{exclusive_family: nil, family_companion: family}), do: {family, :always}
  defp clear_family(%{exclusive_family: family, family_clear: mode}), do: {family, mode}

  defp caster_groups(%Group{} = group, filter) do
    group.caster_type
    |> Storage.get_groups_by_caster(group.caster_id)
    |> Enum.filter(&(&1.group_id != group.group_id and filter.(&1)))
    |> Enum.sort_by(&{&1.created_at, &1.group_id})
  end

  defp cancel(groups) do
    Enum.each(
      groups,
      &GroupLifecycle.cleanup_with_reason(&1, :SKILL_UNIT_DESPAWN_REASON_CANCELED)
    )
  end

  # A positive-lifetime field can donate its last millisecond or even zero,
  # unless the trio disabled it at cast end. Land Protector skips that check.
  defp family_duration(
         %Group{} = group,
         :when_held,
         %Group{lifecycle_policy: %{inherit_family_duration: true}} = donor,
         sampled_at
       ) do
    lifetime = donor.expires_at - donor.created_at
    remaining = donor.expires_at - sampled_at

    if lifetime > 0 and remaining >= 0 and not disabled_at_cast_end?(group, donor.expires_at),
      do: remaining
  end

  defp family_duration(%Group{}, _mode, _donor, _sampled_at), do: nil

  defp disabled_at_cast_end?(%Group{lifecycle_policy: %{inherit_family_duration: false}}, _),
    do: false

  defp disabled_at_cast_end?(%Group{cast_ended_at: cast_ended_at}, expires_at)
       when is_integer(cast_ended_at),
       do: expires_at - cast_ended_at <= 0

  defp ensure_cells(%Group{cells: []}), do: {:error, :no_walkable_cells}
  defp ensure_cells(%Group{} = group), do: {:ok, group}

  # Volcano, Deluge and Violent Gale skip every cell another unit covers: one
  # whose reach is its own cell (unit range 0 or less) and that is not the
  # generic placeholder unit. A footprint left empty is a paid refusal.
  defp drop_unit_covered_cells(%Group{skill_name: name} = group) when name in @element_fields do
    case Enum.reject(group.cells, &unit_covered?(group, &1)) do
      [] -> {:error, :no_walkable_cells}
      cells -> {:ok, %{group | cells: cells}}
    end
  end

  defp drop_unit_covered_cells(%Group{} = group), do: {:ok, group}

  defp unit_covered?(%Group{map_name: map_name, group_id: group_id}, {x, y}) do
    map_name
    |> Storage.get_groups_at_cell(x, y)
    |> Enum.any?(&(&1.group_id != group_id and covers_own_cell?(&1)))
  end

  defp covers_own_cell?(%Group{skill_id: skill_id, level: level} = other) do
    {:ok, definition} = Catalog.by_id(skill_id)

    not definition.dummy_unit and
      (Group.zero_unit_range?(other) or Definition.unit_range_at_level(definition, level) <= 0)
  end

  defp add_venom_dust_metadata(%Group{skill_id: @venom_dust_skill_id} = group),
    do: {:ok, %{group | state: Map.put(group.state, :removed_by_fire_rain, true)}}

  defp add_venom_dust_metadata(%Group{} = group), do: {:ok, group}

  # Land Protector's central placement rules: a Land Protector group destroys
  # overlapping foreign cells per cell (mutually with an existing Land
  # Protector), and any other placement drops candidate cells that fall on a
  # Land Protector. A RangedSingleUnit field goes whole only when its centre
  # cell is covered and otherwise keeps its covered cells beside the new Land
  # Protector cell. A group reduced to zero cells fails registration with
  # `:land_protector`.
  defp apply_land_protector(%Group{} = group) do
    cond do
      Group.land_protector?(group) -> sweep_protected_overlap(group)
      Group.ignores_land_protector?(group) -> {:ok, group}
      true -> drop_protected_cells(group)
    end
  end

  defp drop_protected_cells(%Group{} = group) do
    case Enum.reject(group.cells, fn {x, y} -> Storage.land_protected?(group.map_name, x, y) end) do
      [] -> {:error, :land_protector}
      cells -> {:ok, %{group | cells: cells}}
    end
  end

  defp sweep_protected_overlap(%Group{} = group) do
    {kept, removals} =
      Enum.reduce(group.cells, {[], %{}}, fn {x, y} = cell, {kept, removals} ->
        overlapping =
          group.map_name
          |> Storage.get_groups_at_cell(x, y)
          |> Enum.reject(&Group.ignores_land_protector?/1)

        removals = Enum.reduce(overlapping, removals, &mark_removal(&2, &1, cell))

        if Enum.any?(overlapping, &Group.land_protector?/1),
          do: {kept, removals},
          else: {[cell | kept], removals}
      end)

    Enum.each(removals, fn {victim_id, cells} ->
      if victim = Storage.get(victim_id),
        do: GroupLifecycle.remove_cells(victim, MapSet.new(cells))
    end)

    case kept do
      [] -> {:error, :land_protector}
      kept -> {:ok, %{group | cells: Enum.reverse(kept)}}
    end
  end

  defp mark_removal(removals, %Group{} = victim, cell) do
    cond do
      not GroupLifecycle.ranged_single_unit?(victim) ->
        Map.update(removals, victim.group_id, [cell], &[cell | &1])

      GroupLifecycle.centre_unit_in?(victim, MapSet.new([cell])) ->
        Map.put(removals, victim.group_id, victim.cells)

      true ->
        removals
    end
  end

  defp schedule(%Group{} = group, rng) do
    with {:ok, module} <- Handler.for_group(group),
         true <- function_exported?(module, :schedule, 2) do
      case Handler.invoke(module, :schedule, [group, rng]) do
        {:ok, {:ok, %Group{group_id: group_id} = scheduled}} when group_id == group.group_id ->
          {:ok, scheduled}

        {:ok, {:ok, %Group{group_id: group_id}}} ->
          {:error, {:schedule_foreign_group_id, group_id}}

        {:ok, result} ->
          {:error, {:invalid_schedule_return, result}}

        {:error, reason} ->
          {:error, {:schedule_failed, reason}}
      end
    else
      :error -> {:ok, group}
      false -> {:ok, group}
    end
  end
end
