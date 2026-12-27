defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ModeChange do
  @moduledoc """
  Mode Change (SC_MODECHANGE), a monster's persistent AI mode override.

  The engine applies it directly to a monster with up to three masks: a set
  mask that replaces the first-generation mode bits, an add mask and a remove
  mask. The calculated snapshot applies them in that order and derives the
  monster class from the result. It carries no numeric modifiers, lasts until
  it is replaced, and ends on death.
  """

  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_modechange,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:mode],
    permanent: true,
    remove_on_death: true

  import Bitwise

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @doc "Accumulates mode masks, retiring the override when the request restores the base mode."
  @spec change(MobState.t(), pos_integer(), integer(), integer(), integer()) ::
          :ok | {:error, term()}
  def change(%MobState{instance_id: id, base: base}, level, set, add, remove) do
    {set, add, remove} =
      case StatusStorage.get_status(:mob, id, :sc_modechange) do
        nil ->
          {set, add, remove}

        held ->
          {if(set == 0, do: held.val2, else: set), bor(add, held.val3), bor(remove, held.val4)}
      end

    # The start check adds last, whereas the calculated mode removes last.
    requested = if set == 0, do: base.mode, else: set

    if bor(band(requested, bnot(remove)), add) == base.mode do
      Interpreter.remove_status(:mob, id, :sc_modechange)
    else
      Interpreter.apply_status(:mob, id, :sc_modechange,
        val1: level,
        val2: set,
        val3: add,
        val4: remove,
        source_type: :mob,
        caster_id: id,
        duration: :infinite
      )
    end
  end
end
