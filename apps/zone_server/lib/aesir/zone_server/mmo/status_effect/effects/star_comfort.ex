defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.StarComfort do
  @moduledoc "Comfort of the Stars lasts until expiry or a warp."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_star_comfort,
    icon: :star_comfort,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff],
    calc_flags: [:aspd],
    target_types: [:player, :mob],
    remove_on_map_change: true

  alias Aesir.Commons.GameMode

  @impl true
  def modifiers(entry, _) do
    case GameMode.mode() do
      :renewal -> %{aspd_rate: 3 * entry.val1}
      :pre_renewal -> %{comfort_rate: entry.val2}
    end
  end
end
