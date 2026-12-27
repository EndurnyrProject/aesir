defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.MagicalAttack do
  @moduledoc "Demon Shock replaces ordinary swings with magic hits after Sacrifice is spent."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_magicalattack,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:matk]

  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcMagicalattack
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @impl true
  def attack_replacement({type, id}, instance, _context) do
    if StatusStorage.has_status?(type, id, :sc_sacrifice),
      do: :normal,
      else: {:magic_attack, NpcMagicalattack.attack_options(instance.val1)}
  end
end
