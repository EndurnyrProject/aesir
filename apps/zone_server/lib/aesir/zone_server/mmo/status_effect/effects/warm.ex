defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Warm do
  @moduledoc "One Warmth field per caster. Ending the status retires only its bound group."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_warm,
    icon: :sg_sun_warm,
    opt3: :warm,
    no_dispel: true,
    no_clear_buff: false,
    flags: [:no_clearance, :no_banishing_buster],
    no_save: true,
    remove_on_map_change: true,
    target_types: [:player, :mob]

  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.StatusEntry

  @impl true
  def on_expire(_, %StatusEntry{val4: id}, _) when id > 0 and is_integer(id),
    do: Unit.destroy_async(id)

  def on_expire(_, _, _), do: :ok
end
