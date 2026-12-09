defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Assumptio do
  @moduledoc """
  Assumptio (SC_ASSUMPTIO). `val1` is the skill level.

  Renewal: the holder gains `50 * level` hard DEF, and a healing skill cast on
  the holder gains `2 * level` percent in its additive bonus pool
  (`received_heal_bonus/2`). Incoming damage is otherwise untouched, and Kyrie
  Eleison coexists with it.

  Pre-renewal: in the common damage stage, after Lex Aeterna and before
  Defending Aura, every incoming attack (physical, magic, or misc) is halved,
  or cut to a truncated two thirds on a versus map (`MapFlags.versus?/1`).
  Status-driven damage (poison ticks, HP costs) is not an attack and never
  reaches it. No DEF is granted. Kyrie Eleison and Assumptio end each other on
  application.

  In both modes it is dispellable on players, while Dispel spares it on mobs,
  and mobs can grant it to boss allies. It ends Kaite in both modes. Renewal
  shows the Assumptio2 icon; pre-renewal shows the Assumptio icon.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_assumptio,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    properties: [:buff],
    calc_flags: [renewal: [:def], pre_renewal: []],
    end_on_start: [renewal: [:sc_kaite], pre_renewal: [:sc_kyrie, :sc_kaite]],
    opt3: :assumptio,
    icon: [renewal: :assumptio2, pre_renewal: :assumptio]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @impl true
  def defense_step(:def, entry, value, %{unit_type: :mob, mode: :renewal}),
    do: value + 50 * entry.val1

  def defense_step(_channel, _entry, value, _context), do: value

  @impl true
  def received_heal_bonus(:skill, entry) do
    if GameMode.mode() == :renewal, do: 2 * entry.val1, else: 0
  end

  def received_heal_bonus(:item, _entry), do: 0

  @impl true
  def modifiers(instance, _context) do
    case GameMode.mode() do
      :renewal -> %{def: 50 * instance.val1}
      :pre_renewal -> %{}
    end
  end

  @impl true
  def absorb_damage(target, instance, %{damage: damage}, _context) do
    case GameMode.mode() do
      :renewal -> {:ok, damage, instance}
      :pre_renewal -> {:ok, reduce(damage, versus_map?(target)), instance}
    end
  end

  defp reduce(damage, true), do: div(damage * 2, 3)
  defp reduce(damage, false), do: div(damage, 2)

  defp versus_map?({unit_type, unit_id}) do
    case SpatialIndex.get_unit_position(unit_type, unit_id) do
      {:ok, {_x, _y, map}} -> MapFlags.versus?(map)
      {:error, :not_found} -> false
    end
  end
end
