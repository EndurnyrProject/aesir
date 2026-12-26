defmodule Aesir.ZoneServer.Mmo.Skill.Unit.Traps do
  @moduledoc """
  The Hunter-trap operations the manager serializes: spending a trap through
  Claymore, springing, reclaiming and revealing one, and what an armed trap
  does when its own time runs out.

  Every function that changes a trap runs inside `Skill.Unit.Manager`;
  `aim/4` only reads storage.
  """

  require Logger

  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cells
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.GroupLifecycle
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Handler
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Publisher
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapCombat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapTransition
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @trap_item 1065

  @type owner :: {atom(), integer()}
  @type unit_available :: (atom(), integer(), String.t() -> boolean())
  @typedoc "The unit a trap cast at a cell acts on, and its cell there (nil while hidden)."
  @type target :: %{group_id: non_neg_integer(), cell_id: non_neg_integer() | nil}
  @type sprung :: %{group_id: non_neg_integer(), expires_at: integer()}
  @type reclaimed :: %{group_id: non_neg_integer(), item_id: pos_integer() | nil}

  @doc "Whether a group acts on movers: an armed trap or any non-trap group."
  @spec triggerable?(Group.t()) :: boolean()
  def triggerable?(%Group{} = group) do
    case TrapTransition.from_group(group) do
      {:ok, %TrapState{phase: :armed}} ->
        true

      {:ok, %TrapState{}} ->
        false

      {:error, :unsupported_trap} ->
        true

      {:error, :invalid_trap_state} ->
        Logger.error("Skill.Unit.Manager rejected invalid trap state group_id=#{group.group_id}")
        false
    end
  end

  @doc "Moves an exhausted armed trap to its used phase for the sprung lifetime."
  @spec mark_used(Group.t(), integer()) :: {:ok, Group.t()} | {:error, term()}
  def mark_used(%Group{} = group, now) do
    used = TrapTransition.transition(group, :used, now + TrapTransition.sprung_lifetime())

    case TrapTransition.persist(group, used) do
      :ok -> {:ok, used}
      {:error, _reason} = error -> error
    end
  end

  @doc """
  Spends every Claymore-spendable armed trap in the square area around a
  point that the `source` group may act on. If a trap's placer is no longer
  registered, the trap is its own master and neither bans nor immunity apply.
  Each trap is judged and spent as `in_pass` returns it (a unit pass holds
  changes it has not stored yet). Returns the groups it changed, as stored.
  """
  @spec spend_in_area(
          Group.t(),
          String.t(),
          integer(),
          integer(),
          non_neg_integer(),
          integer(),
          (Group.t() -> Group.t())
        ) :: [Group.t()]
  def spend_in_area(%Group{} = source, map_name, x, y, radius, now, in_pass) do
    map_name
    |> groups_in_area(x, y, radius)
    |> Enum.flat_map(&spend(&1, in_pass.(&1), source, now))
  end

  defp spend(stored, %Group{caster_type: type, caster_id: id} = group, source, now) do
    with {:ok, %TrapState{phase: :armed, claymore_spendable?: true}} <-
           TrapTransition.from_group(group),
         true <-
           not UnitRegistry.unit_exists?(type, id) or
             Targeting.unit_permitted?(source, {type, id}) do
      used = TrapTransition.transition(group, :used, sprung_expiry(group, now))

      case TrapTransition.persist(stored, used) do
        :ok ->
          [used]

        {:error, reason} ->
          Logger.error(
            "Skill.Unit.Manager spend_traps failed group_id=#{group.group_id}: #{inspect(reason)}"
          )

          []
      end
    else
      _ineligible -> []
    end
  end

  # A sprung trap lingers as a used trap, never past its own lifetime.
  defp sprung_expiry(%Group{expires_at: expires_at}, now) when is_integer(expires_at),
    do: min(now + TrapTransition.sprung_lifetime(), expires_at)

  defp sprung_expiry(%Group{}, now), do: now + TrapTransition.sprung_lifetime()

  @doc """
  Reaps a group whose expiry passed. An armed trap that becomes used on
  expiry transitions instead of going; an armed or spent trap returns its
  item to a present owner before going.
  """
  @spec expire_naturally(Group.t(), integer(), unit_available()) :: :ok
  def expire_naturally(%Group{} = group, now, unit_available?) do
    case TrapTransition.from_group(group) do
      {:ok, %TrapState{phase: :armed, natural_expiry: :become_used}} ->
        used = TrapTransition.transition(group, :used, now + TrapTransition.sprung_lifetime())

        :ok = log_natural_expiry_callback_failure(run_natural_expiry_callback(group), group)

        case TrapTransition.persist(group, used) do
          :ok ->
            :ok

          {:error, reason} ->
            Logger.error(
              "Skill.Unit.Manager natural trap transition failed group_id=#{group.group_id}: #{inspect(reason)}"
            )

            GroupLifecycle.cleanup(group)
        end

      {:ok, %TrapState{phase: phase} = trap} when phase in [:armed, :spent] ->
        maybe_drop_expired_trap(group, trap, unit_available?)
        GroupLifecycle.cleanup(group)

      {:ok, %TrapState{}} ->
        GroupLifecycle.cleanup(group)

      {:error, :unsupported_trap} ->
        GroupLifecycle.cleanup(group)

      {:error, :invalid_trap_state} ->
        Logger.error("Skill.Unit.Manager expiring invalid trap state group_id=#{group.group_id}")
        GroupLifecycle.cleanup(group)
    end
  end

  defp run_natural_expiry_callback(%Group{} = group) do
    case Handler.for_group(group) do
      {:ok, module} -> invoke_natural_expiry_callback(module, group)
      :error -> :ok
    end
  end

  defp log_natural_expiry_callback_failure(:ok, _group), do: :ok

  defp log_natural_expiry_callback_failure({:error, reason}, group) do
    Handler.log_error(group, :on_natural_expiry, reason)
  end

  defp invoke_natural_expiry_callback(module, group) do
    if function_exported?(module, :on_natural_expiry, 1) do
      case Handler.invoke(module, :on_natural_expiry, [group]) do
        {:ok, :ok} -> :ok
        {:ok, {:error, reason}} -> {:error, {:returned_error, reason}}
        {:ok, result} -> {:error, {:invalid_natural_expiry_return, result}}
        {:error, reason} -> {:error, {:natural_expiry_callback_failed, reason}}
      end
    else
      :ok
    end
  end

  defp maybe_drop_expired_trap(
         %Group{caster_type: :player, caster_id: caster_id} = group,
         %TrapState{return_item_on_expiry?: true, reclaim_item_id: item_id},
         unit_available?
       )
       when is_integer(item_id) and item_id > 0 do
    if owner_present?(caster_id, group.map_name, unit_available?) and TrapCombat.intact?(group) do
      {x, y} = group.center
      Coordinator.drop_items(group.map_name, [{item_id, 1, x, y, true}], x, y)
    end
  end

  defp maybe_drop_expired_trap(_group, _trap, _unit_available?), do: :ok

  # A dead owner still lying on the map counts.
  defp owner_present?(id, map_name, unit_available?) do
    unit_available?.(:player, id, map_name) or
      match?(
        {:ok, {_module, %PlayerState{map_name: ^map_name, action_state: :dead}, _pid}},
        UnitRegistry.get_unit(:player, id)
      )
  end

  @doc """
  The one unit a Spring Trap (`:spring`) or Remove Trap (`{:reclaim, owner}`)
  cast at a cell acts on: the lowest-id trap the action accepts, else the unit
  whose refusal the cast reports. The caster shows its effect on this unit,
  then the manager acts on the same group by id.
  """
  @spec aim(String.t(), integer(), integer(), :spring | {:reclaim, owner()}) ::
          {:ok, target()} | {:error, atom(), target()} | {:error, :not_found}
  def aim(map_name, x, y, action) do
    case select_at(map_name, x, y, eligibility(action)) do
      {:ok, group} -> {:ok, target(group, x, y)}
      {:error, reason, group} -> {:error, reason, target(group, x, y)}
      {:error, :not_found} = error -> error
    end
  end

  defp eligibility(:spring), do: &spring_eligibility/1
  defp eligibility({:reclaim, owner}), do: &reclaim_eligibility(&1, owner)

  @doc """
  The unit a Spring Trap or Remove Trap cast aimed at one skill unit acts on:
  that unit, while it stands on the map, with the action's verdict on its
  group. No other unit on its cell is considered.
  """
  @spec aim_unit(
          non_neg_integer() | {:skill_unit, non_neg_integer()},
          :spring | {:reclaim, owner()}
        ) ::
          {:ok, target()} | {:error, atom(), target()} | {:error, :not_found}
  def aim_unit({:skill_unit, cell_id}, action), do: aim_unit(cell_id, action)

  def aim_unit(cell_id, action) do
    with %{group_id: group_id} = cell <- Storage.get_cell(cell_id),
         true <- TrapCombat.present?(cell),
         %Group{} = group <- Storage.get(group_id) do
      target = %{group_id: group_id, cell_id: cell_id}

      case eligibility(action).(group) do
        :eligible -> {:ok, target}
        {:error, reason} -> {:error, reason, target}
      end
    else
      _gone -> {:error, :not_found}
    end
  end

  defp target(%Group{group_id: group_id}, x, y) do
    cell = group_id |> Storage.get_cells_by_group() |> Enum.find(&({&1.x, &1.y} == {x, y}))
    %{group_id: group_id, cell_id: cell && cell.cell_id}
  end

  @doc "Springs the aimed-at group, only while it is still an armed or failed-catch trap."
  @spec spring_group(non_neg_integer(), integer()) :: {:ok, sprung()} | {:error, atom()}
  def spring_group(group_id, now) do
    with {:ok, group} <- eligible_group(group_id, &spring_eligibility/1),
         do: spring_one(group, now)
  end

  defp spring_one(%Group{} = group, now) do
    expires_at = now + TrapTransition.sprung_lifetime()

    sprung =
      group |> TrapTransition.transition(:sprung, expires_at) |> Map.put(:visibility, :public)

    case TrapTransition.persist(group, sprung) do
      :ok -> {:ok, %{group_id: group.group_id, expires_at: expires_at}}
      {:error, _reason} = error -> error
    end
  end

  @doc "Removes the aimed-at group, only while `owner` may still reclaim it."
  @spec reclaim_group(owner(), non_neg_integer()) :: {:ok, reclaimed()} | {:error, atom()}
  def reclaim_group(owner, group_id) do
    with {:ok, group} <- eligible_group(group_id, &reclaim_eligibility(&1, owner)),
         do: reclaim_one(group)
  end

  defp reclaim_one(%Group{} = group) do
    item_id = reclaim_item(group)
    GroupLifecycle.cleanup_with_reason(group, :SKILL_UNIT_DESPAWN_REASON_CANCELED)
    {:ok, %{group_id: group.group_id, item_id: item_id}}
  end

  # A removed trap hands back the item it was set with, or a Trap when it took
  # none (a monster's trap, a classic Fire Pillar), unless it already went off
  # or holds a target.
  defp reclaim_item(%Group{state: %{trap: %TrapState{phase: phase, reclaim_item_id: item_id}}})
       when phase in [:armed, :spent],
       do: item_id || @trap_item

  defp reclaim_item(%Group{skill_name: :wz_firepillar, state: %{phase: phase}})
       when phase in [:waiting, :active],
       do: @trap_item

  defp reclaim_item(%Group{}), do: nil

  defp eligible_group(group_id, eligibility) do
    with %Group{} = group <- Storage.get(group_id),
         :eligible <- eligibility.(group) do
      {:ok, group}
    else
      nil -> {:error, :not_found}
      {:error, _reason} = error -> error
    end
  end

  @doc """
  Makes every hidden armed trap in the square area public, all or none, and
  announces each to the players who did not track it yet.
  """
  @spec reveal(String.t(), integer(), integer(), non_neg_integer()) ::
          {:ok, [non_neg_integer()]} | {:error, atom()}
  def reveal(map_name, x, y, range) do
    with {:ok, groups} <- hidden_supported_traps(map_name, x, y, range) do
      groups
      |> Enum.reduce_while({:ok, []}, &reveal_step/2)
      |> case do
        {:ok, transitions} -> {:ok, publish_revealed(transitions)}
        error -> error
      end
    end
  end

  defp publish_revealed(transitions) do
    transitions = Enum.reverse(transitions)
    Enum.each(transitions, fn {_original, visible} -> Publisher.spawn_untracked(visible) end)
    Enum.map(transitions, fn {_original, visible} -> visible.group_id end)
  end

  defp reveal_step(group, {:ok, transitions}) do
    case reveal_one(group) do
      {:ok, visible} ->
        {:cont, {:ok, [{group, visible} | transitions]}}

      {:error, _reason} = error ->
        rollback_revealed(transitions)
        {:halt, error}
    end
  end

  defp rollback_revealed(transitions) do
    Enum.each(transitions, fn {original, _visible} ->
      if Group.materialized?(original) do
        Storage.update(original)
      else
        TrapTransition.rollback_materialization(original)
      end
    end)
  end

  defp hidden_supported_traps(map_name, x, y, range) do
    map_name
    |> groups_in_area(x, y, range)
    |> Enum.reduce_while({:ok, []}, fn group, {:ok, groups} = result ->
      if Group.public?(group),
        do: {:cont, result},
        else: classify_hidden(group, groups)
    end)
    |> case do
      {:ok, groups} -> {:ok, Enum.reverse(groups)}
      error -> error
    end
  end

  defp classify_hidden(group, groups) do
    case TrapTransition.from_group(group) do
      {:ok, %TrapState{phase: :armed}} -> {:cont, {:ok, [group | groups]}}
      {:ok, %TrapState{}} -> {:cont, {:ok, groups}}
      {:error, :unsupported_trap} -> {:cont, {:ok, groups}}
      {:error, :invalid_trap_state} = error -> {:halt, error}
    end
  end

  defp groups_in_area(map_name, x, y, range) do
    groups =
      for cell_x <- (x - range)..(x + range),
          cell_y <- (y - range)..(y + range),
          group <- Storage.get_groups_at_cell(map_name, cell_x, cell_y),
          uniq: true,
          do: group

    Enum.sort_by(groups, & &1.group_id)
  end

  defp reveal_one(%Group{} = group) do
    visible = %{group | visibility: :public}

    case Storage.get_cells_by_group(group.group_id) do
      [] ->
        :ok = Storage.update(visible)

        case Cells.materialize_visible(visible, []) do
          {:ok, _cells} ->
            {:ok, visible}

          {:error, _reason} = error ->
            TrapTransition.rollback_materialization(group)
            error
        end

      [_cell | _cells] ->
        :ok = Storage.update(visible)
        {:ok, visible}
    end
  end

  defp select_at(map_name, x, y, eligibility) do
    map_name
    |> Storage.get_groups_at_cell(x, y)
    |> Enum.sort_by(& &1.group_id)
    |> select(eligibility)
  end

  defp select([], _eligibility), do: {:error, :not_found}

  defp select(groups, eligibility) do
    results = Enum.map(groups, &{&1, eligibility.(&1)})

    case Enum.find(results, fn {_group, result} -> result == :eligible end) do
      {group, :eligible} ->
        {:ok, group}

      nil ->
        {group, {:error, reason}} =
          Enum.find(results, fn {_group, result} -> result != {:error, :unsupported_trap} end) ||
            hd(results)

        {:error, reason, group}
    end
  end

  # An Ankle Snare that failed its catch still springs, as an armed trap does.
  defp spring_eligibility(%Group{} = group) do
    case TrapTransition.from_group(group) do
      {:ok, %TrapState{phase: phase}} when phase in [:armed, :spent] -> :eligible
      {:ok, %TrapState{}} -> {:error, :already_spent}
      {:error, _reason} = error -> error
    end
  end

  # Any unit of a skill that is a trap in the current mode is removed, a
  # classic Fire Pillar included, the owner's everywhere and anyone's on a Vs
  # map; a trap past its armed phase is still removed; whether it returns its
  # item is decided by `reclaim_item/1`.
  defp reclaim_eligibility(%Group{} = group, owner) do
    with :ok <- removable_trap(group) do
      if reclaim_allowed?(group, owner), do: :eligible, else: {:error, :not_owner}
    end
  end

  defp removable_trap(%Group{skill_id: skill_id} = group) do
    case {TrapTransition.from_group(group), Catalog.by_id(skill_id)} do
      {{:error, :invalid_trap_state} = error, _definition} -> error
      {_trap, {:ok, %Definition{is_trap: true}}} -> :ok
      _not_a_trap -> {:error, :unsupported_trap}
    end
  end

  defp reclaim_allowed?(%Group{} = group, owner) do
    {group.caster_type, group.caster_id} == owner or MapFlags.versus?(group.map_name)
  end
end
