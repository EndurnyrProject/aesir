defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgDevil do
  @moduledoc "Demon of the Sun Moon and Stars. Its loss of vision is visual only."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 441,
    name: :sg_devil,
    hit: :normal,
    display_name: "Demon of the Sun Moon and Stars",
    max_level: 10,
    target_type: :passive,
    damage_type: :damage

  alias Aesir.Commons.GameMode
  alias Aesir.Net.StatusChange
  alias Aesir.ZoneServer.Mmo.Efst
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Passive
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @behaviour Passive

  @impl Passive
  def aspd_bonus(level, ctx) do
    if GameMode.mode() == :renewal and eligible?(ctx), do: level + 1, else: 0
  end

  @impl Passive
  def aspd_rate_bonus(level, ctx) do
    if GameMode.mode() == :pre_renewal and eligible?(ctx), do: 3 * level, else: 0
  end

  @doc "Replays the private indicator on map load, or sends a change after progression settles."
  @spec sync(pid() | nil, PlayerState.t(), PlayerState.t() | nil) :: :ok
  def sync(pid, player, previous \\ nil)

  def sync(pid, %PlayerState{stats: %Stats{} = stats} = player, previous) when is_pid(pid) do
    if is_nil(previous) or previous.stats.progression != stats.progression or
         previous.stats.granted_skills != stats.granted_skills do
      on = active?(stats)

      if on != (previous != nil and active?(previous.stats)) do
        MessageRouter.send_to(pid, %StatusChange{
          unit_id: player.character_id,
          efst: Efst.id(:devil1),
          on: on
        })
      end
    end

    :ok
  end

  def sync(_, _, _), do: :ok

  defp active?(stats), do: Stats.skill_level(stats, 441) > 0 and eligible?(stats.progression)

  defp eligible?(%{job_id: id, job_level: level}) when is_integer(id) do
    {:ok, mask} = JobMapid.constant("EAJ_THIRDMASK")

    Bitwise.band(JobMapid.from_job(id), mask) == JobMapid.from_job(:star_emperor) or
      match?({:ok, %{max_job_level: cap}} when level >= cap, JobManagement.get_job_by_id(id))
  end

  defp eligible?(_), do: false
end
