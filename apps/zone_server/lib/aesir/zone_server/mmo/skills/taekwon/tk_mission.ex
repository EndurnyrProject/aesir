defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkMission do
  @moduledoc """
  Taekwon Mission (TK_MISSION) gives a TaeKwon a monster to hunt
  (`Mmo.Skill.TaekwonMission`).

  Only a TaeKwon or Baby TaeKwon can start the cast; any other class is refused
  before anything is spent. When the cast ends the 10 SP are spent, then:

  - a held target with kills counted, or one without kills on a roll other
    than 1 in 100, is kept: the holder is told its target and count, then the
    skill fails;
  - otherwise a target is drawn from the mode's mission group, without its
    rates. No monster fails the skill and keeps the held target. A drawn target
    is stored, starts at no kills, is told to the holder and shows the skill.
    When the target cannot be stored, the skill fails and keeps the held one.

  Another kind of caster casts it to no effect. Renewal: 1 s of fixed cast;
  pre-renewal: 1 s of cast. No delay follows in either mode.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 493,
    name: :tk_mission,
    shows_own_effect: true,
    requires: [],
    display_name: "Taekwon Mission",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    damage_kind: :none,
    sp_cost: [10],
    cast_time: [renewal: [], pre_renewal: [1_000]],
    fixed_cast_time: [renewal: [1_000], pre_renewal: []]

  require Logger

  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  def begin_attempt(%PlayerState{stats: %{progression: %{job_id: job_id}}} = caster, _t, _l, _d) do
    if TaekwonMission.caster_class?(job_id),
      do: {:ok, caster},
      else: {:error, :skill_failed}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  def cast(%PlayerState{} = caster, _target, level, definition) do
    caster.taekwon_mission
    |> TaekwonMission.assign(&roll/0, fn -> SummonGroups.pick_mission(:assignment) end)
    |> settle(caster)
    |> show(level, definition)
  end

  def cast(caster, _target, _level, _definition), do: {:ok, caster}

  defp show({:ok, caster} = assigned, level, definition) do
    Effect.show(caster, :self, level, definition)
    assigned
  end

  defp show(failed, _level, _definition), do: failed

  defp roll, do: :rand.uniform(100) - 1

  defp settle({:refused, mission}, caster),
    do: {:failed, %{caster | pending_taekwon_mission_info: mission}, :skill_failed}

  defp settle(:unavailable, caster), do: {:failed, caster, :skill_failed}

  defp settle({:assigned, mission}, caster) do
    case Store.persist_mission_target(caster.character_id, mission.mob_id) do
      :ok ->
        {:ok, %{caster | taekwon_mission: mission, pending_taekwon_mission_info: mission}}

      {:error, reason} ->
        Logger.error(
          "Failed to store the TaeKwon Mission of character #{caster.character_id}: " <>
            inspect(reason)
        )

        {:failed, caster, :skill_failed}
    end
  end
end
