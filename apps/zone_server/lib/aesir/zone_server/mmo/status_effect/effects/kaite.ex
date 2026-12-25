defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaite do
  @moduledoc """
  Kaite (SC_KAITE), the mirror Kaite (SL_KAITE) gives its target.

  `val2` is the spells it still sends back: one for levels 1 to 4, two for
  levels 5 to 7. Each hit of a spell that would still damage the holder, after
  everything else the holder has against it, spends a charge and goes back to
  its caster; the last charge ends the status. The caster must be a player, or
  anything else up to level 80, and never a boss. Classic sends back the hits of
  placed fields too, to the field's owner; renewal only spells coming from the
  caster itself.

  In renewal the holder also takes four times the damage of every short-range hit
  that is not magic. It is the first of the damage steps, before Lex Aeterna.

  Kaite and Assumptio end each other in both modes.

  Hits arrive from different processes, so a charge is claimed on the stored
  entry in one step and pays for a single hit (`claim_charge/1`).
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_kaite,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    flags: [:no_clearance],
    properties: [:buff],
    no_save: true,
    end_on_start: [:sc_assumptio],
    opt3: :kaite,
    icon: :kaite

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.SpecialEffect

  @caster_level_cap 80

  @impl true
  def on_apply(_target, %{val1: level} = instance, _context),
    do: {:ok, %{instance | val2: 1 + div(level, 5)}}

  @impl true
  def absorb_damage(_holder, entry, %{damage: damage, is_short: true, dmg_type: type}, _context)
      when type != :magic do
    if GameMode.mode() == :renewal, do: {:ok, damage * 4, entry}, else: {:ok, damage, entry}
  end

  def absorb_damage(_holder, entry, %{damage: damage}, _context), do: {:ok, damage, entry}

  @impl true
  def reflect_magic(holder, _entry, attacker, hit) do
    if reaches?(GameMode.mode(), hit) and returnable_to?(attacker) and claim_charge(holder) do
      :ok = SpecialEffect.play(holder, :attackenergy2, :area)
      :reflect
    else
      :continue
    end
  end

  @doc """
  Spends one of the holder's charges, the last one ending the status. False when
  it holds none, another hit having spent the last included.
  """
  @spec claim_charge(Definition.target()) :: boolean()
  def claim_charge({type, id} = holder) do
    case StatusStorage.get_status(type, id, :sc_kaite) do
      nil -> false
      entry -> spend(holder, entry) or claim_charge(holder)
    end
  end

  defp reaches?(:pre_renewal, _hit), do: true
  defp reaches?(:renewal, hit), do: hit.from_caster?

  defp returnable_to?(%Combatant{class: :boss}), do: false
  defp returnable_to?(%Combatant{unit_type: :player}), do: true

  defp returnable_to?(%Combatant{progression: %{base_level: level}}),
    do: level <= @caster_level_cap

  # False when another hit changed the stored entry first.
  @spec spend(Definition.target(), StatusEntry.t()) :: boolean()
  defp spend({type, id}, %{val2: charges} = entry) when charges <= 1,
    do: Removal.remove_status_if_current(type, id, :sc_kaite, entry)

  defp spend({type, id}, %{val2: charges} = entry) do
    spent = %{entry | val2: charges - 1}
    spent? = StatusStorage.replace_status_if_current(type, id, :sc_kaite, entry, spent)
    if spent?, do: Notifications.notify_mob_status_write(type, id, :sc_kaite, :apply)
    spent?
  end
end
