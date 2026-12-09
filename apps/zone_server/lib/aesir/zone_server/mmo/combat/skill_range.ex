defmodule Aesir.ZoneServer.Mmo.Combat.SkillRange do
  @moduledoc """
  The range class of a skill hit: whether it lands as a short (melee) or a long
  (ranged) attack.

  Every weapon, magic and misc skill hit takes one class, which feeds every
  range-gated effect: equipment procs and range-flagged bonuses, Safety Wall and
  Pneuma, the near/long card families and the kill-reward attack type. Normal
  attacks keep their own attack-range rule and are not classified here.

  The rules, in order:

  1. A trap skill is always short (classic Fire Pillar is a trap too).
  2. The skill definition's `range_class` overrides the class for the casters
     it names (a monster's Arrow Shower, Shadow Slash, renewal Brandish Spear,
     a non-player's Spiral Pierce).
  3. A monster, pet or homunculus is short within 3 cells (Chebyshev) of its
     target and long beyond.
  4. Any other caster is short when the skill's server range is below 4 cells
     (`server_range/3`), long otherwise.

  A non-player without a known position falls through to rule 4.
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition

  @typedoc "Whether a hit lands at melee or ranged distance."
  @type range :: :short | :long

  @distance_units [:mob, :pet, :homunculus]
  @max_server_range 14
  @non_player_self_range 9

  @doc """
  Classifies a skill hit by `attacker` on `target` with `skill_id` at
  `skill_level`, following the rules in the moduledoc.
  """
  @spec classify(map(), map(), integer(), non_neg_integer()) :: range()
  def classify(attacker, target, skill_id, skill_level) do
    cond do
      override = override(attacker, skill_id) ->
        override

      attacker.unit_type in @distance_units ->
        by_distance(attacker, target, skill_id, skill_level)

      true ->
        by_server_range(attacker, skill_id, skill_level)
    end
  end

  defp override(attacker, skill_id) do
    case Catalog.by_id(skill_id) do
      {:ok, %Definition{is_trap: true}} ->
        :short

      {:ok, %Definition{range_class: classes}} ->
        Enum.find_value(classes, &caster_class(&1, attacker.unit_type))

      :error ->
        nil
    end
  end

  defp caster_class({caster, class}, unit_type),
    do: if(caster_matches?(caster, unit_type), do: class)

  defp caster_matches?(:all, _unit_type), do: true
  defp caster_matches?(:mob, unit_type), do: unit_type == :mob
  defp caster_matches?(:non_player, unit_type), do: unit_type != :player

  @doc """
  The server-side range of a skill at `skill_level` for `attacker`, in cells.

  The database range counts its absolute value (a negative range does not ask
  for the weapon's reach on this server) and is capped at 14 cells. A player
  then adds their Vulture's Eye and Snake Eye levels for each respective flag,
  regardless of weapon type. A non-player whose skill has no range reaches
  9 cells. An unknown skill has no range.
  """
  @spec server_range(map(), integer(), non_neg_integer()) :: non_neg_integer()
  def server_range(attacker, skill_id, skill_level) do
    range =
      case Catalog.by_id(skill_id) do
        {:ok, definition} ->
          database_range(definition, skill_level) + eye_range_bonus(attacker, definition)

        :error ->
          0
      end

    if range == 0 and attacker.unit_type != :player, do: @non_player_self_range, else: range
  end

  @doc """
  A skill's database range at `skill_level` as the server counts it: its
  absolute value, capped at 14 cells. Vulture's Eye and Snake Eye bonuses come
  on top.
  """
  @spec database_range(Definition.t(), non_neg_integer()) :: non_neg_integer()
  def database_range(definition, skill_level) do
    definition
    |> Definition.range_at_level(skill_level)
    |> abs()
    |> min(@max_server_range)
  end

  defp by_distance(%{position: {x1, y1}}, %{position: {x2, y2}}, _skill_id, _skill_level) do
    if Geometry.chebyshev_distance(x1, y1, x2, y2) <= 3, do: :short, else: :long
  end

  defp by_distance(attacker, _target, skill_id, skill_level),
    do: by_server_range(attacker, skill_id, skill_level)

  defp by_server_range(attacker, skill_id, skill_level) do
    if server_range(attacker, skill_id, skill_level) < 4, do: :short, else: :long
  end

  defp eye_range_bonus(%{unit_type: :player} = attacker, definition) do
    Enum.reduce([vulture_range: :vulture_eye_level, snake_eye_range: :snake_eye_level], 0, fn
      {flag, level}, bonus ->
        if Map.fetch!(definition, flag), do: bonus + Map.get(attacker, level, 0), else: bonus
    end)
  end

  defp eye_range_bonus(_attacker, _definition), do: 0
end
