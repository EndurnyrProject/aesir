defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaupe do
  @moduledoc """
  Kaupe (SC_KAUPE), the block Kaupe (SL_KAUPE) gives its target, in both modes.

  `val2` is the percent chance to block a hit, 33, 66 or 100 for levels 1 to 3
  plus what a script gave, and `val3` the hits it still blocks: one. Above level 3, which only a monster
  could use, it always blocks and lasts for two hits fewer than its level.

  It rolls in `absorb_damage/4` as the last blocker, after Tumbling and before
  the Cicada step, on a hit of any kind that still deals damage. A blocked hit
  deals nothing, counts as a miss and spends one charge; the last one ends the
  status. Two hits stand apart: only the first strike of an Earthquake field can
  be blocked, and the weapon part of a classic Soul Destroyer is blocked without
  spending a charge, which its INT part then does.

  Hits arrive from different processes, so a charge is spent on the stored entry
  in one step: a hit that finds the entry changed rolls against the new one, and
  a hit that finds it gone passes.
  """
  use Aesir.ZoneServer.Mmo.StatusEffect.Definition,
    id: :sc_kaupe,
    no_dispel: false,
    no_clear_buff: false,
    clear_buff_flags: [:remove_on_hermode],
    flags: [:no_clearance],
    properties: [:buff],
    no_save: true,
    icon: :kaupe

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.SpecialEffect

  @earthquake 653
  @soul_destroyer 379

  @impl true
  def on_apply(_target, %{val1: level, val2: given} = instance, _context) when level in 1..2,
    do: {:ok, %{instance | val2: given + 33 * level, val3: 1}}

  def on_apply(_target, %{val1: 3, val2: given} = instance, _context),
    do: {:ok, %{instance | val2: given + 100, val3: 1}}

  def on_apply(_target, %{val1: level} = instance, _context),
    do: {:ok, %{instance | val2: 100, val3: level - 2}}

  @impl true
  def absorb_damage(holder, entry, %{damage: damage} = hit, _context) do
    if reachable?(hit) and blocks?(holder, entry, :rand.uniform(100), hit) do
      :ok = SpecialEffect.play(holder, :stormkick4, :area)
      {:ok, 0, entry}
    else
      {:ok, damage, entry}
    end
  end

  defp reachable?(%{skill_id: @earthquake} = hit), do: Map.get(hit, :earthquake_flag?, false)
  defp reachable?(_hit), do: true

  @spec blocks?(Ref.t(), StatusEntry.t() | nil, pos_integer(), map()) :: boolean()
  defp blocks?(_holder, nil, _roll, _hit), do: false
  defp blocks?(_holder, %{val2: chance}, roll, _hit) when roll > chance, do: false

  defp blocks?({type, id} = holder, entry, roll, hit) do
    keeps_charge?(hit) or spend(holder, entry) or
      blocks?(holder, StatusStorage.get_status(type, id, :sc_kaupe), roll, hit)
  end

  defp keeps_charge?(%{skill_id: @soul_destroyer, dmg_type: :physical}),
    do: GameMode.mode() == :pre_renewal

  defp keeps_charge?(_hit), do: false

  # False when another hit changed the stored entry first.
  defp spend({type, id}, %{val3: charges} = entry) when charges <= 1,
    do: Removal.remove_status_if_current(type, id, :sc_kaupe, entry)

  defp spend({type, id}, %{val3: charges} = entry) do
    spent = %{entry | val3: charges - 1}
    spent? = StatusStorage.replace_status_if_current(type, id, :sc_kaupe, entry, spent)
    if spent?, do: Notifications.notify_mob_status_write(type, id, :sc_kaupe, :apply)
    spent?
  end
end
