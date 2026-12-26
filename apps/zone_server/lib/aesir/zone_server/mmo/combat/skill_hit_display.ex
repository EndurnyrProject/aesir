defmodule Aesir.ZoneServer.Mmo.Combat.SkillHitDisplay do
  @moduledoc """
  How a skill hit's damage packet shows: its display type and its level display.

  A hit shows with its skill's `hit` (the skill DB `Hit`, `:normal` for an
  unknown skill). A splash recipient (`Targeting.splash_recipient?/3`) dealt as
  one division shows as a splash instead, since the client cannot disable the
  skill animation on a multi-hit. The level shows as is.

  A skill whose hits show their own way passes overrides:

    - `:display_type` - a fixed `t:type/0`, replacing the resolved one
    - `:level_display` - a fixed `t:level_display/0` (`:unleveled` for a forced
      splash or an autocast), or `%{splash_recipient: l, other: l}` to pick one
      by whether the target is a splash recipient
    - `:splash_recipient` - `true` or `false` replacing the delivery's answer,
      for a skill that sets or clears the splash animation itself
    - `:display_skill_id` - the skill id the packet shows instead of the hit's
      own (Gospel's damage shows as Holy Cross)
  """

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting

  @typedoc """
  A skill hit's display type. `:attack` shows the hit as a normal attack
  instead of a skill hit.
  """
  @type type :: :normal | :endure | :splash | :single | :multi_hit | :attack

  @typedoc """
  How a skill hit's level shows: `:level` as is, `:unleveled` without a level,
  `:no_animation` without the skill's animation on its target.
  """
  @type level_display :: :level | :unleveled | :no_animation

  @override_keys [
    :display_type,
    :level_display,
    :splash_recipient,
    :display_skill_id,
    :server_tick
  ]

  @typedoc "A resolved skill hit display, as `PacketFactory` skill packet options."
  @type t :: [type: type(), level_display: level_display(), display_skill_id: integer()]

  @doc """
  Resolves the display of skill `skill_id`'s hit on `target`, reached through
  `delivery` and shown as `divisions` divisions. `overrides` (a keyword list or
  map) carries the values described in the module doc; a `nil` value resolves
  as if absent.
  """
  @spec resolve(
          integer(),
          Targeting.concealment_unit(),
          Targeting.delivery(),
          non_neg_integer(),
          keyword() | map()
        ) :: t()
  def resolve(skill_id, target, delivery, divisions, overrides \\ []) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} ->
        recipient? =
          case override(overrides, :splash_recipient) do
            nil -> Targeting.splash_recipient?(target, definition, delivery)
            forced -> forced
          end

        type = if divisions < 2 and recipient?, do: :splash, else: definition.hit
        display(type, recipient?, overrides)

      :error ->
        display(:normal, false, overrides)
    end
  end

  @doc """
  The display of a skill hit that never reached its target as a splash
  recipient: the skill's `hit` and its level, unless `overrides` fix them.
  """
  @spec direct(integer(), keyword() | map()) :: t()
  def direct(skill_id, overrides \\ []) do
    case Catalog.by_id(skill_id) do
      {:ok, definition} -> display(definition.hit, false, overrides)
      :error -> display(:normal, false, overrides)
    end
  end

  @doc "The display overrides (see the module doc) among a skill attack's `opts`."
  @spec overrides(keyword()) :: keyword()
  def overrides(opts), do: Keyword.take(opts, @override_keys)

  defp display(type, recipient?, overrides) do
    shown = [
      type: override(overrides, :display_type) || type,
      level_display: level_display(override(overrides, :level_display), recipient?)
    ]

    shown ++
      for key <- [:display_skill_id, :server_tick],
          value = override(overrides, key),
          do: {key, value}
  end

  defp level_display(nil, _recipient?), do: :level
  defp level_display(%{splash_recipient: level}, true), do: level
  defp level_display(%{other: level}, false), do: level
  defp level_display(level, _recipient?), do: level

  defp override(overrides, key) when is_list(overrides), do: Keyword.get(overrides, key)
  defp override(overrides, key) when is_map(overrides), do: Map.get(overrides, key)
end
