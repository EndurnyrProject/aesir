defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.IncHealRate do
  @moduledoc """
  Received-heal-rate boost (SC_INCHEALRATE).

  Adds `val1` percent to the HP a target recovers from healing skills
  (`Combat.SkillHeal`) and item heals (`itemheal`, `Unit.Player.ItemHeal`),
  through `received_heal_bonus/2`. Flat (`heal`) and percent (`percentheal`)
  script heals and natural regen ignore it.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_inchealrate,
    remove_on_death: [renewal: true, pre_renewal: false],
    no_dispel: true,
    no_clear_buff: true,
    properties: [:buff],
    icon: :healplus

  @impl true
  def received_heal_bonus(_kind, instance), do: instance.val1
end
