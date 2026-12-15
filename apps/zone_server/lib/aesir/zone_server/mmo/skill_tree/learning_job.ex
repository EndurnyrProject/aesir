defmodule Aesir.ZoneServer.Mmo.SkillTree.LearningJob do
  @moduledoc """
  Resolves the job whose skills a player can learn. Each promotion reserves the
  points earned before it for the earlier tree. Characters without a recorded
  promotion level use the earlier job's cap, before applying baby or rebirth variants.
  """

  import Bitwise

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.JobManagement.Jobs
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  {:ok, second} = JobMapid.constant("EAJL_2")
  {:ok, third} = JobMapid.constant("EAJL_THIRD")
  {:ok, fourth} = JobMapid.constant("EAJL_FOURTH")
  {:ok, first_mask} = JobMapid.constant("EAJ_BASEMASK")
  {:ok, second_mask} = JobMapid.constant("EAJ_UPPERMASK")
  {:ok, third_mask} = JobMapid.constant("EAJ_THIRDMASK")
  {:ok, upper} = JobMapid.constant("EAJL_UPPER")
  {:ok, baby} = JobMapid.constant("EAJL_BABY")

  @promotions [
    {"second", second, first_mask},
    {"third", third, second_mask},
    {"fourth", fourth, third_mask}
  ]
  @first_mask first_mask
  @second_mask second_mask
  @variants upper ||| baby
  @upper upper
  @fourth fourth

  @doc "Records the outgoing job level only when entering a new promotion tier."
  @spec on_change(PlayerProgression.t(), non_neg_integer()) :: %{String.t() => pos_integer()}
  def on_change(progression, job_id) do
    {previous, _} = identity(progression.job_id)
    {current, _} = identity(job_id)
    levels = progression.job_change_levels

    Enum.find_value(Enum.reverse(@promotions), levels, fn {key, flag, _mask} ->
      if (current &&& flag) != 0 and (previous &&& flag) == 0 do
        Map.put(levels, key, progression.job_level)
      end
    end)
  end

  @spec reached(PlayerProgression.t(), non_neg_integer()) :: non_neg_integer()
  def reached(progression, spent) do
    {job, sex} = identity(progression.job_id)
    novice = if (job &&& @first_mask) == JobMapid.from_job(:summoner), do: 0, else: cap(0) - 1

    cond do
      job < 0 -> progression.job_id
      spent < novice -> variant(job, 0, sex)
      true -> walk(@promotions, job, sex, spent - novice, progression)
    end
  end

  defp walk([], _job, _sex, _spent, progression), do: progression.job_id

  defp walk([{key, flag, mask} | rest], job, sex, spent, progression) do
    previous = job &&& mask
    skip = key == "second" and (job &&& @second_mask) == JobMapid.from_job(:super_novice)

    cond do
      (job &&& flag) == 0 ->
        progression.job_id

      skip ->
        walk(rest, job, sex, spent, progression)

      true ->
        required = change_level(progression.job_change_levels[key], previous, sex) - 1

        if spent < required do
          variant(job, previous, sex)
        else
          walk(rest, job, sex, spent - required, progression)
        end
    end
  end

  defp change_level(level, _previous, _sex) when is_integer(level) and level > 0, do: level
  defp change_level(_, previous, sex), do: cap(JobMapid.to_job(previous, sex))

  defp cap(id) do
    {:ok, job} = Jobs.by_id(id)
    job.max_job_level
  end

  defp variant(job, previous, sex) do
    primary_fourth = (job &&& @fourth) != 0 and (job &&& @first_mask) in 1..6
    flags = if primary_fourth, do: @upper, else: job &&& @variants

    case JobMapid.to_job(previous ||| flags, sex) do
      -1 -> JobMapid.to_job(previous, sex)
      id -> id
    end
  end

  defp identity(job_id) do
    with {:ok, name} <- AvailableJobs.job_id_to_name(job_id),
         {:ok, id} <- AvailableJobs.job_name_to_id(JobLineage.normalize(name)) do
      job = JobMapid.from_job(id)
      {job, if(JobMapid.to_job(job, 0) == id, do: 0, else: 1)}
    else
      _ -> {-1, 1}
    end
  end
end
