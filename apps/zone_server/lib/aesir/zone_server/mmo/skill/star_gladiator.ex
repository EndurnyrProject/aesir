defmodule Aesir.ZoneServer.Mmo.Skill.StarGladiator do
  @moduledoc """
  Personal Feeling maps and Hatred classes. Only nil denotes an empty slot:
  the Novice class is a valid target with id zero.
  """
  use TypedStruct

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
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

  defp lineage?(job_id) do
    {:ok, mask} = JobMapid.constant("EAJ_UPPERMASK")
    Bitwise.band(JobMapid.from_job(job_id), mask) == JobMapid.from_job(:star_gladiator)
  end

  defp changes(before, updated) do
    for {field, column} <- @columns,
        Map.fetch!(before, field) != Map.fetch!(updated, field),
        do: {column, Map.fetch!(updated, field)}
  end
end
