defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion do
  @moduledoc "Union grants flight in place of Spirit and survives death."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_fusion,
    no_dispel: false,
    no_clear_buff: false,
    option: :flying,
    end_on_start: [:sc_spirit],
    remove_on_death: false,
    calc_flags: [:speed]

  alias Aesir.ZoneServer.Mmo.StatusStorage

  @doc "Whether the player holds Union."
  @spec active?(non_neg_integer()) :: boolean()
  def active?(id), do: StatusStorage.has_status?(:player, id, :sc_fusion)

  @impl true
  def modifiers(_, _), do: %{move_haste2: 25}
end
