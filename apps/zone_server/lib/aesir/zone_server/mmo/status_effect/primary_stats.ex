defmodule Aesir.ZoneServer.Mmo.StatusEffect.PrimaryStats do
  @moduledoc """
  Applies held statuses to a non-player unit's primary stats (monsters and
  Homunculi), one stat at a time from its base value.

  Each stat applies its statuses in a fixed order, so percentage steps and
  Blessing's halving against undead or demon recipients see only the statuses
  applied before them. Blessing halves after the flat bonuses that precede it
  (STR: All Status Up, Chase Walk, Battle Orders, Leadership, Loud, True Sight,
  Spurt, Nen; INT: All Status Up, Mental Change, Battle Orders, True Sight;
  DEX: Concentration, All Status Up, Battle Orders, Hawk Eyes, True Sight,
  Quagmire). A Marionette Control puppet's gains come after all of these and
  before Divest's cuts. Curse sets LUK to 0 outright (`zeroed/1`). The result is capped at
  0..65535 and then stored as a signed 16-bit value.

  Player-only bonuses (food, equipment scripts) never reach this calculation. A
  player's stats go through `Unit.Player.Stats`, which shares only `zeroed/1`.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.StatusEntry

  @typedoc "A primary stat."
  @type stat :: :str | :agi | :vit | :int | :dex | :luk

  @typedoc "The held status entries keyed by their status type."
  @type held :: %{optional(atom()) => StatusEntry.t()}

  @doc "The stats a held status sets to 0 outright, whatever raises them: LUK under Curse."
  @spec zeroed(held()) :: [stat()]
  def zeroed(held) when is_map_key(held, :sc_curse), do: [:luk]
  def zeroed(_held), do: []

  @doc "Returns `stat` after the held statuses, starting from its base value."
  @spec calculate(stat(), integer(), held(), GameMode.t()) :: integer()
  def calculate(stat, base, held, mode) do
    if stat in zeroed(held), do: 0, else: add_statuses(stat, base, held, mode)
  end

  defp add_statuses(stat, base, held, mode) do
    bonus = if mode == :renewal and value(held, :sc_nibelungen, :val2) == 6, do: 15, else: 0
    value = min(max(stat(stat, base, held) + bonus, 0), 65_535)
    Integer.mod(value + 32_768, 65_536) - 32_768
  end

  defp stat(:str, base, held) do
    value =
      base + value(held, :sc_incallstatus, :val1) + value(held, :sc_chasewalk2, :val1) +
        fixed(held, :sc_battleorder, 5) + value(held, :sc_gd_leadership, :val1) +
        fixed(held, :sc_loud, 4) + fixed(held, :sc_truesight, 5) + fixed(held, :sc_spurt, 10) +
        value(held, :sc_nen, :val1)

    blessing(value, held) + puppet_gain(held, :str)
  end

  defp stat(:agi, base, held) do
    concentrate(base, held, :val3) + value(held, :sc_incallstatus, :val1) +
      value(held, :sc_gd_soulcold, :val1) + fixed(held, :sc_truesight, 5) +
      value(held, :sc_increaseagi, :val2) + fixed(held, :sc_increasing, 4) -
      value(held, :sc_decreaseagi, :val2) - value(held, :sc_quagmire, :val2) - suiton(held) +
      puppet_gain(held, :agi)
  end

  defp stat(:vit, base, held) do
    value =
      base + value(held, :sc_incallstatus, :val1) + value(held, :sc_change, :val2) +
        value(held, :sc_gd_glorywounds, :val1) + fixed(held, :sc_truesight, 5) +
        puppet_gain(held, :vit)

    value - div(value * value(held, :sc_striparmor, :val2), 100)
  end

  defp stat(:int, base, held) do
    value =
      base + value(held, :sc_incallstatus, :val1) + value(held, :sc_change, :val3) +
        fixed(held, :sc_battleorder, 5) + fixed(held, :sc_truesight, 5)

    value = blessing(value, held) + value(held, :sc_nen, :val1) + puppet_gain(held, :int)
    value - div(value * value(held, :sc_striphelm, :val2), 100)
  end

  defp stat(:dex, base, held) do
    value =
      concentrate(base, held, :val4) + value(held, :sc_incallstatus, :val1) +
        fixed(held, :sc_battleorder, 5) + value(held, :sc_gd_hawkeyes, :val1) +
        fixed(held, :sc_truesight, 5) - value(held, :sc_quagmire, :val2)

    blessing(value, held) + fixed(held, :sc_increasing, 4) + puppet_gain(held, :dex)
  end

  defp stat(:luk, base, held) do
    base + value(held, :sc_incallstatus, :val1) + fixed(held, :sc_truesight, 5) +
      fixed(held, :sc_gloria, 30) + puppet_gain(held, :luk)
  end

  defp concentrate(base, held, field) do
    if Map.has_key?(held, :sc_quagmire) do
      base
    else
      base +
        div(
          (base - value(held, :sc_concentrate, field)) * value(held, :sc_concentrate, :val2),
          100
        )
    end
  end

  defp blessing(value, held) do
    case held[:sc_blessing] do
      nil -> value
      %{val2: 0} -> value - div(value, 2)
      %{val2: bonus} -> value + bonus
    end
  end

  defp puppet_gain(%{sc_marionette2: %{state: %{gains: gains}}}, stat),
    do: Map.get(gains, stat, 0)

  defp puppet_gain(_held, _stat), do: 0

  defp suiton(%{sc_suiton: %{val3: slow, val2: agi}}) when slow not in [nil, 0], do: agi
  defp suiton(_held), do: 0

  defp value(held, status, field) do
    case held[status] do
      nil -> 0
      entry -> Map.fetch!(entry, field)
    end
  end

  defp fixed(held, status, amount), do: if(Map.has_key?(held, status), do: amount, else: 0)
end
