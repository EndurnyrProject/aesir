defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.BasilicaBuff do
  @moduledoc """
  Renewal Basilica (SC_BASILICA in renewal). `val1` is the skill level.

  The caster's weapon attacks deal `5 * level` percent more damage to Dark and
  Undead element targets, summed with equipment element bonuses, and Holy
  element spells gain `3 * level` percent. It restricts nothing.

  Pre-renewal Basilica is a different mechanic (a sanctuary field) carried by
  `sc_basilica` and `sc_basilica_caster`; this status is renewal-only, and a
  renewal script naming SC_BASILICA starts it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_basilica_buff,
    no_save: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    icon: :basilica_buff,
    reference_status: :sc_basilica

  @impl true
  def script_variant(_holder_id, params),
    do: if(GameMode.mode() == :renewal, do: {:ok, params}, else: :other)

  @impl true
  def modifiers(%{val1: level}, _context) do
    %{
      {:addele, :dark} => 5 * level,
      {:addele, :undead} => 5 * level,
      {:magic_atk_ele, :holy} => 3 * level
    }
  end
end
