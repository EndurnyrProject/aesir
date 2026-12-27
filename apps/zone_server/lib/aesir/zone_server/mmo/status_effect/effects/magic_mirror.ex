defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.MagicMirror do
  @moduledoc """
  Magic Mirror can return even a boss's spell or a placed field's hit.
  Classic returns the settled damage as magic. Renewal applies the caster's
  defenses and counts the return as a short-range normal weapon hit.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_magicmirror,
    no_dispel: false,
    no_clear_buff: false,
    properties: [:buff]

  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit

  @doc "Rolls once per damaging spell without spending a charge."
  @spec reflect?(Unit.unit_type(), integer()) :: boolean()
  def reflect?(type, id) do
    case StatusStorage.get_status(type, id, :sc_magicmirror) do
      nil -> false
      mirror -> Resistance.roll_success(mirror.val2)
    end
  end

  @impl true
  def on_apply(_target, instance, _context) do
    level = 1 + rem(instance.val1 - 1, 5)
    {:ok, %{instance | val1: level, val2: 20 * level}}
  end
end
