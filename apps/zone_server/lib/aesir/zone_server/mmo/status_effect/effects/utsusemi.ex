defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Utsusemi do
  @moduledoc """
  Cicada Skin Sheeding (SC_UTSUSEMI), started by its skill with `val1` the
  skill level: `val2` charges, `div(val1 + 1, 2)`, and `val3` the skill's
  knockback (7 cells), identical in renewal and pre-renewal.

  Each weapon hit it evades (`StatusEffect.Cicada`) spends a charge and pushes
  the holder `val3` cells away from the attacker. Not saved at logout; ends on
  Dispel, buff clears, Hermode and death; survives Clearance and Banishing
  Buster.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_utsusemi,
    no_save: true,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    flags: [:no_clearance, :no_banishing_buster],
    icon: :nj_utsusemi

  alias Aesir.ZoneServer.Mmo.Skill.Catalog

  @impl true
  def on_apply(_target, %{val1: level} = instance, _context) do
    {:ok, %{knockback: knockback}} = Catalog.by_name(:nj_utsusemi)
    {:ok, %{instance | val2: div(level + 1, 2), val3: knockback}}
  end
end
