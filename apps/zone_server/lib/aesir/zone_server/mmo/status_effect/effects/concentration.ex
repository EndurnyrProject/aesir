defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Concentration do
  @moduledoc """
  Concentration (SC_CONCENTRATION).

  Both modes grant `10 × level` HIT and level-one Endure. Renewal raises ATK
  and reduces hard DEF by `(5 + 2 × level)%`; pre-renewal uses `5 × level%`
  and also reduces soft DEF.
  Expiry removes finite Endure, leaving an independent infinite Endure active.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_concentration,
    no_save: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:hit, :def],
    icon: :lkconcentration

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @impl true
  def defense_step(:def2, _entry, value, %{mode: :renewal}), do: value
  def defense_step(_channel, entry, value, _context), do: value - div(value * entry.val4, 100)

  @impl true
  def modifiers(instance, _context) do
    %{atk_rate: rate(instance.val1), hit: 10 * instance.val1}
  end

  @impl true
  def on_apply({:mob, _unit_id}, instance, %{loaded: true}), do: {:ok, instance}

  def on_apply({:mob, _unit_id} = target, instance, %{duration: duration}) do
    start_endure(target, instance, duration)
    {:ok, instance}
  end

  def on_apply(target, instance, context) do
    instance =
      if Map.get(context, :loaded, false),
        do: instance,
        else: %{instance | val4: rate(instance.val1)}

    duration =
      if instance.expires_at,
        do: max(instance.expires_at - System.monotonic_time(:millisecond), 1),
        else: nil

    start_endure(target, instance, duration)
    {:ok, instance}
  end

  defp rate(level), do: if(GameMode.mode() == :renewal, do: 5 + 2 * level, else: 5 * level)

  defp start_endure({unit_type, unit_id}, instance, duration) do
    case StatusStorage.get_status(unit_type, unit_id, :sc_endure) do
      %StatusEntry{val4: val4} when val4 != 0 ->
        :ok

      _ ->
        Interpreter.apply_status(unit_type, unit_id, :sc_endure,
          caster_id: instance.source_id,
          source_type: instance.source_type || unit_type,
          val1: 1,
          duration: duration
        )
    end
  end

  @impl true
  def on_expire({unit_type, unit_id}, _instance, _context) do
    case StatusStorage.get_status(unit_type, unit_id, :sc_endure) do
      %StatusEntry{val4: 0} -> Interpreter.remove_status(unit_type, unit_id, :sc_endure)
      _ -> :ok
    end
  end
end
