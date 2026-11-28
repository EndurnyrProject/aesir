defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Angelus do
  @moduledoc """
  Angelus (SC_ANGELUS).

  A party defence buff whose magnitude (`val2`) is five percent per skill level.

  Renewal: the recipient gains flat soft defence worth half their fully
  calculated VIT (allocated points plus job, equipment and status contributions)
  scaled by that percentage, so the buff is worth the same to a party member
  whatever their existing defence, and it also grants flat maximum HP of fifty
  points per skill level.

  Pre-renewal: the recipient's existing soft defence is raised by that
  percentage instead, so the buff is worth more to an already tough character
  and nothing at all to one with no soft defence, and there is no maximum-HP
  bonus.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_angelus,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [:def2, :maxhp],
    prevented_by: [:sc_refresh, :sc_inspiration],
    icon: :angelus,
    opt2: :angelus

  alias Aesir.Commons.GameMode

  @impl true
  def defense_step(:def2, entry, value, %{mode: :renewal, vit: vit}),
    do: value + div(div(vit, 2) * entry.val2, 100)

  def defense_step(:def2, entry, value, _context), do: value + div(value * entry.val2, 100)
  def defense_step(_channel, _entry, value, _context), do: value

  @impl true
  def modifiers(instance, _context) do
    if GameMode.mode() == :renewal, do: %{max_hp: 50 * instance.val1}, else: %{}
  end
end
