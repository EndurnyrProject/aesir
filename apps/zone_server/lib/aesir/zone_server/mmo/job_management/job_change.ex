defmodule Aesir.ZoneServer.Mmo.JobManagement.JobChange do
  @moduledoc """
  Decoupled, tell-don't-ask public entry point for changing a player's job.

  Validates `job_id`, then sends `{:progression, {:change_job, job_id}}` to the
  player's session through `PlayerEvents.notify/2`. The caller needs only the
  `char_id`, never the session pid; `PlayerSession` delegates the message to
  `ProgressionHandler.apply_job_change/2`.
  """

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents

  @doc """
  Requests a job change for `char_id`. Returns `{:error, :unknown_job}` and
  sends nothing when `job_id` does not resolve to a known job.
  """
  @spec request(char_id :: non_neg_integer(), job_id :: non_neg_integer()) ::
          :ok | {:error, :unknown_job}
  def request(char_id, job_id) do
    case AvailableJobs.job_id_to_name(job_id) do
      {:ok, _job_name} ->
        PlayerEvents.notify(char_id, {:progression, {:change_job, job_id}})

      {:error, :unknown_job_id} ->
        {:error, :unknown_job}
    end
  end
end
