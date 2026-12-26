defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFriend do
  @moduledoc "Counter Kick and Raging Thrust raise party members' next matching activation rate."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 442,
    name: :sg_friend,
    hit: :normal,
    display_name: "Friend of the Sun Moon and Stars",
    max_level: 3,
    target_type: :passive,
    damage_type: :damage

  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Passive
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.SkillrateUp
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @behaviour Passive

  @doc "Checks the party once per cast, not once per splash target."
  @spec trigger(Active.caster(), :kick | :thrust) :: :ok
  def trigger(%PlayerState{party_id: party, map_name: map} = caster, action)
      when is_integer(party) and party > 0 do
    level = Stats.skill_level(caster.stats, 442)

    with true <- action == :thrust or level > 0,
         {:ok, %{members: members}} <- Manager.get(party),
         true <- Map.has_key?(members, caster.character_id) do
      for {id, %{online: true}} <- members,
          {:ok, pid, %PlayerState{party_id: ^party, map_name: ^map} = ally, :player} <- [
            TargetResolver.resolve({:player, id})
          ],
          Process.alive?(pid),
          {:ok, {_, _, ^map}} <- [SpatialIndex.get_unit_position(:player, id)] do
        grant(ally, action, level)
      end
    end

    :ok
  end

  def trigger(_, _), do: :ok

  defp grant(%{stats: stats, character_id: id}, :kick, level) do
    {:ok, mask} = JobMapid.constant("EAJ_UPPERMASK")

    if Bitwise.band(JobMapid.from_job(stats.progression.job_id), mask) == JobMapid.from_job(:monk) and
         Stats.skill_level(stats, 263) > 0,
       do: SkillrateUp.grant(id, :triple, level)
  end

  defp grant(%{stats: stats, character_id: id}, :thrust, _) do
    level = Stats.skill_level(stats, 442)

    if level > 0 and StarGladiator.lineage?(stats.progression.job_id) and
         StatusStorage.has_status?(:player, id, :sc_readycounter),
       do: SkillrateUp.grant(id, :counter, level)
  end
end
