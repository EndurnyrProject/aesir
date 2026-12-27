defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SlowCast do
  @moduledoc """
  In pre-renewal, Slow Cast adds 20% per level to variable cast time. In
  renewal it offsets variable cast reductions without lengthening an unmodified
  cast. Fixed casting is unaffected. The penalty survives death and Dispel.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_slowcast,
    no_dispel: true,
    no_clear_buff: true,
    clear_buff_flags: [:debuff],
    remove_on_death: false,
    properties: [:debuff],
    icon: :slowcast

  @impl true
  def on_apply(_target, instance, _context), do: {:ok, %{instance | val2: 20 * instance.val1}}

  @impl true
  def cast_time_input(instance), do: {:slowcast, instance.val2}
end
