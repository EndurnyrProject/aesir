defmodule Aesir.ZoneServer.Mmo.Fame.Store do
  @moduledoc """
  Persists absolute fame totals and the TaeKwon Mission columns, and reads the
  current top-ten rankings.
  """

  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Fame
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Ecto.Adapters.SQL

  @typedoc "A ranked character, in descending ranking order."
  @type entry :: %{
          character_id: pos_integer(),
          name: String.t(),
          fame: non_neg_integer()
        }

  @doc "Writes the absolute total and refreshes equal-score ordering in one update."
  @spec persist(pos_integer(), non_neg_integer()) :: :ok | {:error, term()}
  def persist(character_id, total) do
    update(
      "UPDATE characters SET fame = $1, fame_order = nextval('character_fame_order_seq') WHERE id = $2",
      [total, character_id]
    )
  end

  @doc """
  Stores a Taekwon Mission assignment's target (the kill count column is left
  as the last kill wrote it).
  """
  @spec persist_mission_target(pos_integer(), non_neg_integer()) :: :ok | {:error, term()}
  def persist_mission_target(character_id, mob_id) do
    update("UPDATE characters SET taekwon_mission_mob_id = $1 WHERE id = $2", [
      mob_id,
      character_id
    ])
  end

  @doc "Stores a Taekwon Mission kill count (the target column is left as is)."
  @spec persist_mission_count(pos_integer(), 0..255) :: :ok | {:error, term()}
  def persist_mission_count(character_id, count) do
    update("UPDATE characters SET taekwon_mission_count = $1 WHERE id = $2", [
      count,
      character_id
    ])
  end

  @doc """
  Stores a completed Taekwon Mission's replacement target and count and, in the
  same row update, the absolute fame `total` with a fresh equal-score order.
  A `nil` total (a completion that awards no fame) leaves the fame columns.
  """
  @spec complete_mission(pos_integer(), TaekwonMission.t(), non_neg_integer() | nil) ::
          :ok | {:error, term()}
  def complete_mission(character_id, %TaekwonMission{} = mission, nil) do
    update(
      "UPDATE characters SET taekwon_mission_mob_id = $1, taekwon_mission_count = $2 WHERE id = $3",
      [mission.mob_id, mission.count, character_id]
    )
  end

  def complete_mission(character_id, %TaekwonMission{} = mission, total) do
    update(
      "UPDATE characters SET taekwon_mission_mob_id = $1, taekwon_mission_count = $2, " <>
        "fame = $3, fame_order = nextval('character_fame_order_seq') WHERE id = $4",
      [mission.mob_id, mission.count, total, character_id]
    )
  end

  defp update(statement, params) do
    case SQL.query(Repo, statement, params) do
      {:ok, %{num_rows: 1}} -> :ok
      {:ok, %{num_rows: 0}} -> {:error, :character_not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Reads up to ten positive scores, including offline characters and all eligible job versions."
  @spec ranking(Fame.category()) :: {:ok, [entry()]} | {:error, term()}
  def ranking(category) do
    ids =
      Enum.map(jobs(category), fn job ->
        {:ok, id} = AvailableJobs.job_name_to_id(job)
        id
      end)

    case SQL.query(
           Repo,
           "SELECT id, name, fame FROM characters WHERE fame > 0 AND class = ANY($1) ORDER BY fame DESC, fame_order DESC, id ASC LIMIT 10",
           [ids]
         ) do
      {:ok, %{rows: rows}} ->
        {:ok,
         Enum.map(rows, fn [id, name, fame] -> %{character_id: id, name: name, fame: fame} end)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp jobs(:blacksmith),
    do: [
      :blacksmith,
      :whitesmith,
      :baby_blacksmith,
      :mechanic,
      :mechanic_t,
      :baby_mechanic,
      :meister
    ]

  defp jobs(:alchemist),
    do: [:alchemist, :creator, :baby_alchemist, :genetic, :genetic_t, :baby_genetic, :biolo]

  defp jobs(:taekwon), do: [:taekwon, :baby_taekwon]
end
