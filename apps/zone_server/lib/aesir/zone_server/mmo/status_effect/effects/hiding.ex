defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Hiding do
  @moduledoc """
  Hiding (SC_HIDING).

  Conceals the character underground. Broken by active damage. Movement while
  hidden requires Tunnel Drive.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_hiding,
    no_dispel: true,
    no_clear_buff: false,
    properties: [:buff, :conceals, :prevents_movement],
    calc_flags: [:speed],
    flags: [
      :hide,
      :no_move,
      :no_pick_item,
      :no_consume_item,
      :stop_attacking,
      :remove_on_damaged,
      :no_banishing_buster,
      :no_clearance,
      :on_touch
    ],
    end_on_start: [:sc_closeconfine, :sc_closeconfine2],
    tick_interval: 1_000,
    no_save: false,
    remove_on_map_change: true,
    icon: :hiding,
    option: :hide

  import Aesir.ZoneServer.Mmo.StatusEffect.Helpers

  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @impl true
  def resolve_duration(instance, duration) do
    seconds = max(1, div(duration, 1_000))
    {seconds * 1_000, %{instance | val2: seconds, val3: 0, val4: instance.val1 + 3}}
  end

  @doc "Advances the countdown by one second and indicates whether to charge SP."
  @spec second(integer(), pos_integer()) :: {:continue, pos_integer(), boolean()} | :end
  def second(seconds, interval) when seconds > 1 do
    remaining = seconds - 1
    {:continue, remaining, rem(remaining, interval) == 0}
  end

  def second(_seconds, _interval), do: :end

  @impl true
  def on_tick({:player, id}, instance, _context) do
    with {:continue, remaining, charge?} <- second(instance.val2, instance.val4),
         :ok <- charge(id, charge?) do
      continue({:player, id}, instance, remaining)
    else
      _ -> :remove
    end
  end

  def on_tick({:mob, id}, instance, _context) do
    case second(instance.val2, instance.val4) do
      {:continue, remaining, _charge?} -> continue({:mob, id}, instance, remaining)
      :end -> :remove
    end
  end

  defp continue({type, id}, instance, remaining) do
    expires_at = System.monotonic_time(:millisecond) + remaining * 1_000 + 1_000
    reanchor(type, id, instance, expires_at)
    {:ok, %{instance | val2: remaining, expires_at: expires_at}}
  end

  defp reanchor(type, id, instance, expires_at) do
    updated = %{instance | expires_at: expires_at}

    unless StatusStorage.replace_status_if_current(type, id, :sc_hiding, instance, updated) do
      case StatusStorage.get_status(type, id, :sc_hiding) do
        %{generation: generation} = current when generation == instance.generation ->
          reanchor(type, id, current, expires_at)

        _ ->
          :ok
      end
    end
  end

  defp charge(_id, false), do: :ok

  defp charge(id, true) do
    with {:ok, {_module, _state, pid}} when is_pid(pid) <- UnitRegistry.get_unit(:player, id),
         :ok <- PlayerSession.try_consume_sp(pid, 1) do
      :ok
    else
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def modifiers(_instance, _context), do: %{hiding: true}

  @impl true
  def on_apply(_target, instance, _context) do
    {:ok, put_state(instance, :hidden, true)}
  end
end
