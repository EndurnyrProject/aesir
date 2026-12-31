defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.NoChat do
  @moduledoc "Holds the restriction mask while a character recovers negative manner."
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_nochat,
    no_dispel: true,
    no_clear_buff: true,
    remove_on_death: false,
    permanent: true,
    target_types: [:player],
    tick_interval: 60_000,
    prevented_by: [:sc_nochat],
    flags: [:no_forced_end, :no_banishing_buster, :no_clearance]

  alias Aesir.ZoneServer.Config

  @impl true
  def on_apply(_, entry, %{loaded: true}), do: {:ok, entry}
  def on_apply(_, entry, _), do: {:ok, %{entry | val1: Config.manner_system()}}
end
