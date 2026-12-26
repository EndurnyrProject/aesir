defmodule Aesir.ZoneServer.Mmo.Skill.StarGladiator do
  @moduledoc """
  Personal Feeling maps and Hatred classes. Only nil denotes an empty slot:
  the Novice class is a valid target with id zero.
  """
  use TypedStruct

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Calendar
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @type slot :: :sun | :moon | :star

  typedstruct do
    field :feel_sun, String.t()
    field :feel_moon, String.t()
    field :feel_star, String.t()
    field :hate_sun, non_neg_integer()
    field :hate_moon, non_neg_integer()
    field :hate_star, non_neg_integer()
  end

  @columns [
    feel_sun: :sg_feel_sun,
    feel_moon: :sg_feel_moon,
    feel_star: :sg_feel_star,
    hate_sun: :sg_hate_sun,
    hate_moon: :sg_hate_moon,
    hate_star: :sg_hate_star
  ]

  @doc "Loads the six independent designations on login."
  @spec load(Character.t()) :: t()
  def load(%Character{} = character) do
    struct!(
      __MODULE__,
      for({field, column} <- @columns, do: {field, Map.fetch!(character, column)})
    )
  end

  @doc "The celestial designation selected by skill level."
  @spec slot(1..3) :: slot()
  def slot(1), do: :sun
  def slot(2), do: :moon
  def slot(3), do: :star

  @maps %{sun: :feel_sun, moon: :feel_moon, star: :feel_star}

  @doc "The map remembered in this slot, if any."
  @spec feeling(t(), slot()) :: String.t() | nil
  def feeling(choices, slot), do: Map.fetch!(choices, Map.fetch!(@maps, slot))

  @doc "A map may be shared across slots, but an occupied slot cannot change."
  @spec feel(t(), slot(), String.t()) :: {:ok, t()} | {:error, :occupied}
  def feel(choices, slot, map_name) do
    if feeling(choices, slot),
      do: {:error, :occupied},
      else: {:ok, Map.replace!(choices, Map.fetch!(@maps, slot), map_name)}
  end

  @classes %{sun: :hate_sun, moon: :hate_moon, star: :hate_star}
  @type target_facts :: %{
          class_id: non_neg_integer(),
          size: :small | :medium | :large,
          max_hp: non_neg_integer()
        }

  @doc "The class remembered in this slot, including Novice (zero)."
  @spec hatred(t(), slot()) :: non_neg_integer() | nil
  def hatred(choices, slot), do: Map.fetch!(choices, Map.fetch!(@classes, slot))

  @doc "Remembers an enemy class. Player jobs bypass the monster size and health checks."
  @spec hate(t(), slot(), target_facts()) :: {:ok, t()} | {:error, :occupied | :ineligible}
  def hate(choices, slot, %{class_id: id} = target) do
    cond do
      hatred(choices, slot) != nil ->
        {:error, :occupied}

      match?({:ok, _}, AvailableJobs.job_id_to_name(id)) or fits?(slot, target) ->
        {:ok, Map.replace!(choices, Map.fetch!(@classes, slot), id)}

      true ->
        {:error, :ineligible}
    end
  end

  defp fits?(:sun, %{size: :small}), do: true
  defp fits?(:moon, %{size: :medium, max_hp: hp}), do: hp >= 6000
  defp fits?(:star, %{size: :large, max_hp: hp}), do: hp >= 20_000
  defp fits?(_, _), do: false

  @type influence :: :normal | :miracle
  @slots [:sun, :moon, :star]

  @doc "Checks the actual map designation, independent of day or Miracle."
  @spec marked?(t(), slot(), String.t()) :: boolean()
  def marked?(choices, slot, map_name), do: feeling(choices, slot) == map_name

  @doc "Comfort needs the right map and day unless Miracle is active."
  @spec comfort?(t(), slot(), String.t(), Date.t(), influence()) :: boolean()
  def comfort?(_, _, _, _, :miracle), do: true

  def comfort?(choices, slot, map_name, date, :normal) do
    marked?(choices, slot, map_name) and Calendar.eligible?(slot, date)
  end

  @doc "Selects the first matching class before checking the learned Anger level."
  @spec anger_slot(t(), integer(), influence()) :: slot() | nil
  def anger_slot(_, _, :miracle), do: :star
  def anger_slot(choices, id, :normal), do: Enum.find(@slots, &(hatred(choices, &1) == id))

  @doc "Selects the first matching class eligible on the day of the kill."
  @spec blessing_slot(t(), integer(), influence(), Date.t()) :: slot() | nil
  def blessing_slot(_, _, :miracle, _), do: :star

  def blessing_slot(choices, id, :normal, date) do
    Enum.find(@slots, &(hatred(choices, &1) == id and Calendar.eligible?(&1, date)))
  end

  @doc "Empties all three maps and all three classes together."
  @spec clear(t()) :: t()
  def clear(%__MODULE__{}), do: %__MODULE__{}

  @doc "Persists the changed choices before returning the updated holder."
  @spec save(PlayerState.t(), t()) :: {:ok, PlayerState.t()} | {:error, term()}
  def save(%{star_gladiator: choices} = player, choices), do: {:ok, player}

  def save(player, %__MODULE__{} = choices) do
    changes = Map.new(changes(player.star_gladiator, choices))

    with {:ok, _} <- CharacterPersistence.update_character(player.character_id, changes) do
      {:ok, %{player | star_gladiator: choices}}
    end
  end

  @doc "Returns the designations and the columns to include in a class change."
  @spec on_job_change(t(), non_neg_integer(), non_neg_integer()) :: {t(), keyword()}
  def on_job_change(choices, from, to) do
    if lineage?(from) and not lineage?(to) do
      cleared = clear(choices)
      {cleared, changes(choices, cleared)}
    else
      {choices, []}
    end
  end

  @doc "Whether the job belongs to the Star Gladiator branch."
  @spec lineage?(non_neg_integer()) :: boolean()
  def lineage?(job_id) do
    {:ok, mask} = JobMapid.constant("EAJ_UPPERMASK")
    Bitwise.band(JobMapid.from_job(job_id), mask) == JobMapid.from_job(:star_gladiator)
  end

  defp changes(before, updated) do
    for {field, column} <- @columns,
        Map.fetch!(before, field) != Map.fetch!(updated, field),
        do: {column, Map.fetch!(updated, field)}
  end
end
