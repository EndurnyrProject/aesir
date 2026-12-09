defmodule Aesir.ZoneServer.Mmo.Combat.AtkPercent do
  @moduledoc """
  The status ATK percent of a weapon attack and the mastery-stacking predicate
  that gates it.

  The percent is `100` plus the `:atk_rate` status modifiers (Curse, Provoke, a
  stripped monster's weapon, Concentration, True Sight, a broken waist, Inc ATK
  Rate, Blood Lust, Fleet), capped to `0..65_535`. A player's skill that does
  not stack masteries takes `100`. Classic multiplies the skill-scaled damage by
  it; renewal starts the skill ratio from it; classic Earthquake scales its
  monster base by it.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Catalog

  @max 65_535

  @typedoc "The mastery bonus a skill is asked about."
  @type bonus :: :all | :refine | :star

  @typedoc "A unit's aggregated status modifiers."
  @type modifiers :: %{optional(atom()) => number()}

  @doc """
  Whether a skill takes the mastery block (`:all`: renewal's whole mastery ATK,
  classic's post-defense masteries and spirit spheres, and the ATK percent), the
  classic refine bonus or the classic Star Crumb bonus, as its definition's
  `masteries` declares. A normal attack (`nil`) or a skill absent from the
  catalog takes everything.
  """
  @spec stacks_masteries?(integer() | nil, bonus()) :: boolean()
  def stacks_masteries?(nil, _bonus), do: true

  def stacks_masteries?(skill_id, bonus) do
    case Catalog.by_id(skill_id) do
      {:ok, %{masteries: :none}} -> false
      {:ok, %{masteries: :refine_and_star}} -> bonus in [:refine, :star]
      _all_or_unknown -> true
    end
  end

  @doc "The capped ATK percent of a unit's attack, `100` when nothing applies."
  @spec percent(atom(), integer() | nil, modifiers()) :: 0..65_535
  def percent(:player, skill_id, modifiers) do
    if stacks_masteries?(skill_id, :all), do: capped(modifiers), else: 100
  end

  def percent(_unit_type, _skill_id, modifiers), do: capped(modifiers)

  @doc "The percent as additive points over `100`, for the rate channels."
  @spec delta(atom(), integer() | nil, modifiers()) :: integer()
  def delta(unit_type, skill_id, modifiers), do: percent(unit_type, skill_id, modifiers) - 100

  defp capped(modifiers) do
    (100 + Map.get(modifiers, :atk_rate, 0)) |> max(0) |> min(@max)
  end
end
