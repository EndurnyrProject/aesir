defmodule Aesir.ZoneServer.Mmo.StatusEffect.Helpers do
  @moduledoc """
  Helper functions for status effect implementations.

  Meant to be imported by modules using `Aesir.ZoneServer.Mmo.StatusEffect.Definition`,
  providing the common operations status effects perform in their callbacks:
  removing other statuses, dealing damage, and manipulating instance state.
  """

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @doc """
  Removes a status effect from the target, running its on_expire callback.
  """
  @spec remove_status(Definition.target(), atom()) :: :ok
  def remove_status({unit_type, unit_id}, status_id) do
    Interpreter.remove_status(unit_type, unit_id, status_id)
  end

  @doc """
  Removes several status effects from the target.
  """
  @spec remove_statuses(Definition.target(), [atom()]) :: :ok
  def remove_statuses({unit_type, unit_id}, status_ids) do
    Interpreter.remove_statuses(unit_type, unit_id, status_ids)
  end

  @doc """
  Checks whether the target currently has the given status.
  """
  @spec has_status?(Definition.target(), atom()) :: boolean()
  def has_status?({unit_type, unit_id}, status_id) do
    StatusStorage.has_status?(unit_type, unit_id, status_id)
  end

  @doc "Returns an end action only for the High Spirit variant of a held soul link."
  @spec high_spirit_end_actions(Definition.target()) :: [{:end_status, atom()}]
  def high_spirit_end_actions({unit_type, unit_id}) do
    case StatusStorage.get_status(unit_type, unit_id, :sc_spirit) do
      %{val2: 494} -> [{:end_status, :sc_spirit}]
      _other_link_or_absent -> []
    end
  end

  @doc """
  Deals damage to the target through the combat system.

  Aggregate-local delivery is not supported through this fire-and-forget seam.
  """
  @spec deal_damage(Definition.target(), number(), atom()) :: :ok | {:error, term()}
  def deal_damage(target, amount, element \\ :neutral) do
    Combat.deal_damage(target, trunc(amount), element, :status_effect)
  end

  @doc """
  Applies passive, nonlethal HP loss to a player, mob or Homunculus through its
  owning session (a Homunculus through its owner's), fire-and-forget. The loss
  stops at 1 HP and is not an attack: no damage notification, cast interruption
  or death follows.
  """
  @spec apply_passive_hp_loss(Definition.target(), pos_integer()) :: :ok
  def apply_passive_hp_loss({unit_type, unit_id}, amount)
      when unit_type in [:player, :mob, :homunculus] do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        deliver_passive_hp_loss(unit_type, unit_id, pid, amount)

      _missing ->
        :ok
    end
  end

  def apply_passive_hp_loss(_target, _amount), do: :ok

  defp deliver_passive_hp_loss(:player, _id, pid, amount),
    do: PlayerSession.apply_passive_hp_loss(pid, amount)

  defp deliver_passive_hp_loss(:mob, _id, pid, amount),
    do: MobSession.apply_passive_hp_loss(pid, amount)

  defp deliver_passive_hp_loss(:homunculus, gid, owner_pid, amount),
    do: GenServer.cast(owner_pid, {:homunculus, {:apply_passive_hp_loss, gid, amount}})

  @doc """
  Drains SP from a player target, fire-and-forget.

  Resolves the player's session and casts the SP deduction, mirroring
  `deal_damage/3` for HP. Non-player targets are a no-op (mobs do not track SP
  for status purposes).
  """
  @spec consume_sp(Definition.target(), non_neg_integer()) :: :ok
  def consume_sp({:player, unit_id}, amount) when amount > 0 do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.consume_sp(pid, amount)
      {:error, :not_found} -> :ok
    end
  end

  def consume_sp(_target, _amount), do: :ok

  @doc """
  Gives a player or mob target a skill's walk delay of `duration` ms in its own
  session, fire-and-forget. Other targets, or one no longer registered, are a
  no-op.
  """
  @spec walk_delay(Definition.target(), pos_integer()) :: :ok
  def walk_delay({:player, unit_id}, duration) do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.walk_delay(pid, duration)
      {:error, :not_found} -> :ok
    end
  end

  def walk_delay({:mob, unit_id}, duration) do
    case UnitRegistry.get_unit(:mob, unit_id) do
      {:ok, {_module, _state, pid}} -> MobSession.walk_delay(pid, duration)
      {:error, :not_found} -> :ok
    end
  end

  def walk_delay(_target, _duration), do: :ok

  @doc """
  Halts a player, mob or Homunculus target where it stands in its own session
  (a Homunculus in its owner's), fire-and-forget, whether or not it is walking.
  Callers rule out `Knockback.stop_immune?/1` targets first. Other targets, or
  one no longer registered, are a no-op.
  """
  @spec force_stop_walking(Definition.target()) :: :ok
  def force_stop_walking({unit_type, unit_id})
      when unit_type in [:player, :mob, :homunculus] do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, _state, pid}} -> request_force_stop(unit_type, unit_id, pid)
      {:error, :not_found} -> :ok
    end
  end

  def force_stop_walking(_target), do: :ok

  defp request_force_stop(:player, _unit_id, pid), do: PlayerSession.force_stop(pid)
  defp request_force_stop(:mob, _unit_id, pid), do: MobSession.force_stop_movement(pid)

  defp request_force_stop(:homunculus, unit_id, owner_pid),
    do: PlayerSession.force_stop_homunculus(owner_pid, unit_id)

  @doc """
  Stands a seated player target up in its own session, whatever keeps it
  seated, fire-and-forget. Other targets are a no-op.
  """
  @spec force_stand(Definition.target()) :: :ok
  def force_stand({:player, unit_id}) do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, %{action_state: :sitting}, pid}} -> PlayerSession.force_stand(pid)
      _standing_or_gone -> :ok
    end
  end

  def force_stand(_target), do: :ok

  @doc """
  Arms a parry's attack and skill delays on a player target in its own
  session, fire-and-forget. Other targets are a no-op.
  """
  @spec parry_delay(Definition.target()) :: :ok
  def parry_delay({:player, unit_id}) do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.parry(pid)
      {:error, :not_found} -> :ok
    end
  end

  def parry_delay(_target), do: :ok

  @doc """
  Shows a player target's saved clothes colour again in its own session,
  fire-and-forget, when a look-redrawing status ends. Other targets are a
  no-op.
  """
  @spec redraw_palette(Definition.target()) :: :ok
  def redraw_palette({:player, unit_id}) do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.redraw_palette(pid)
      {:error, :not_found} -> :ok
    end
  end

  def redraw_palette(_target), do: :ok

  @doc """
  Restores SP to a player target, fire-and-forget.

  The mirror of `consume_sp/2`: resolves the player's session and casts the SP
  gain, clamped at max SP by the session. Non-player targets are a no-op.
  """
  @spec restore_sp(Definition.target(), non_neg_integer()) :: :ok
  def restore_sp({:player, unit_id}, amount) when amount > 0 do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.restore_sp(pid, amount)
      {:error, :not_found} -> :ok
    end
  end

  def restore_sp(_target, _amount), do: :ok

  @doc """
  Sets a player's HP/SP in their owning session, fire-and-forget.

  Non-player and missing player targets are ignored.
  """
  @spec set_vitals(Definition.target(), keyword()) :: :ok
  def set_vitals({:player, unit_id}, opts) do
    case UnitRegistry.get_unit(:player, unit_id) do
      {:ok, {_module, _state, pid}} -> PlayerSession.set_vitals(pid, opts)
      {:error, :not_found} -> :ok
    end
  end

  def set_vitals(_target, _opts), do: :ok

  @doc """
  Returns true when the target is a player.
  """
  @spec player?(Definition.target()) :: boolean()
  def player?({:player, _unit_id}), do: true
  def player?({_unit_type, _unit_id}), do: false

  @doc """
  Puts a value in the instance state.
  """
  @spec put_state(StatusEntry.t(), atom(), term()) :: StatusEntry.t()
  def put_state(%StatusEntry{} = instance, key, value) do
    %{instance | state: Map.put(instance.state || %{}, key, value)}
  end

  @doc """
  Puts several values in the instance state.
  """
  @spec put_state(StatusEntry.t(), Enumerable.t()) :: StatusEntry.t()
  def put_state(%StatusEntry{} = instance, entries) do
    %{instance | state: Enum.into(entries, instance.state || %{})}
  end

  @doc """
  Milliseconds elapsed since the status was applied.
  """
  @spec elapsed_ms(StatusEntry.t()) :: integer()
  def elapsed_ms(%StatusEntry{started_at: started_at}) do
    System.monotonic_time(:millisecond) - started_at
  end
end
