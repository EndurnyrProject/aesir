defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.PushCart do
  @moduledoc """
  Pushcart (SC_PUSHCART).

  Permanent status attached to a Merchant while a cart is mounted. It carries
  both the cart's walk-speed penalty and the visible cart sprite tier.

  ## Instance convention

    - `val1` — the learned Pushcart skill level (0..10). Drives the speed
      penalty, which shrinks to 0 at max level.
    - `val2` — the cart sprite tier (`1` to `5`). Drives the `:cart1` to `:cart5`
      sprite bit. An unset tier (`0`/`nil`) falls back to `:cart1`.

  The speed penalty is `50 - 5 * level` percent (none at level 10) in both
  modes, added to the walk delay itself (`:walk_delay_rate`) before the speed
  rate of slows and hastes applies.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_push_cart,
    no_dispel: true,
    no_clear_buff: true,
    overlap_ignore_level: true,
    properties: [:buff],
    calc_flags: [:speed],
    flags: [:no_forced_end],
    icon: :on_push_cart,
    permanent: true,
    no_save: true

  alias Aesir.ZoneServer.Mmo.StatusEntry

  @impl true
  def modifiers(%StatusEntry{val1: level}, _context) do
    %{walk_delay_rate: 50 - 5 * level}
  end

  @impl true
  def dynamic_option(%StatusEntry{val2: 2}), do: :cart2
  def dynamic_option(%StatusEntry{val2: 3}), do: :cart3
  def dynamic_option(%StatusEntry{val2: 4}), do: :cart4
  def dynamic_option(%StatusEntry{val2: 5}), do: :cart5
  def dynamic_option(%StatusEntry{}), do: :cart1
end
