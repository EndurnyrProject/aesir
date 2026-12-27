defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Stop do
  @moduledoc """
  Stop (SC_STOP).

  A transient movement lock that leaves attacks and skills available.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_stop,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:debuff, :remove_on_hermode],
    no_save: true,
    remove_on_map_change: true,
    properties: [:debuff, :prevents_movement],
    icon: :stop

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage

  # Claim this end before releasing the peer so it cannot echo the removal.
  @impl true
  def on_end_request(_target, _entry, _context), do: {:end, fn -> :ok end}

  @impl true
  def on_expire(target, %{state: %{peer: {type, id}}}, _context) do
    case StatusStorage.get_status(type, id, :sc_stop) do
      %{state: %{peer: ^target}} = peer ->
        Interpreter.remove_status_if_current(type, id, :sc_stop, peer)

      _ ->
        :ok
    end

    :ok
  end

  def on_expire(_target, _entry, _context), do: :ok
end
