defmodule Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler do
  @moduledoc """
  The revivals a player carries into its own death.

  A Super Novice's guardian angel answers a killing blow before the death is
  settled: nothing a death costs or ends happens. It saves once per base level,
  from 99% of the experience to the next level (at the maximum base level, of
  the experience limit). The save is armed again by a base level gained from
  experience, or by a new login.
  """

  alias Aesir.Net.Resurrect
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.Leveling
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoSteelbody
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats

  @mental_strength_level 5

  # What Frenzy leaves of the save's full heal: 1 HP plus the 1 HP respawn heal.
  @frenzy_hp 2

  @doc """
  The Super Novice save, for a living player whose HP just reached 0:
  `{:saved, state}` cancels the death before anything is settled.

  The player stays in place at full HP and SP, shown as resurrected and
  invincible, with a free Mental Strength 5 for its full duration. In Frenzy,
  which takes none of the full heal, only full recovery equipment restores the
  HP. A GvG map clears the player's PvP points.
  """
  @spec guardian_angel(SessionState.t()) :: {:saved, SessionState.t()} | :none
  def guardian_angel(%{game_state: %PlayerState{} = player} = state) do
    if saves?(player), do: {:saved, save(state)}, else: :none
  end

  @doc "Arms the save again for a Super Novice who gained a base level from experience."
  @spec rearm_guardian_angel(PlayerState.t()) :: PlayerState.t()
  def rearm_guardian_angel(%PlayerState{guardian_angel_used: true} = player) do
    super_novice? = JobLineage.super_novice_classed?(player.stats.progression.job_id)
    %{player | guardian_angel_used: not super_novice?}
  end

  def rearm_guardian_angel(player), do: player

  defp saves?(%PlayerState{guardian_angel_used: true}), do: false

  defp saves?(%PlayerState{stats: %{progression: progression}}) do
    JobLineage.super_novice_classed?(progression.job_id) and
      next_level_within_reach?(progression, Leveling.next_base_exp(progression))
  end

  defp next_level_within_reach?(%{base_exp: exp}, needed),
    do: needed > 0 and exp * 100 >= needed * 99

  defp save(%{game_state: player} = state) do
    state = put_in(state.game_state.guardian_angel_used, true)
    {:noreply, state} = HealthHandler.set_vitals([hp: revived_hp(player), sp: :max], state)

    resurrection = %Resurrect{gid: player.character_id, type: 0}
    MessageRouter.send_to(state.connection_pid, resurrection)
    Broadcast.to_visible_players(state.game_state, resurrection)

    state
    |> Invincibility.start()
    |> start_mental_strength()
    |> clear_pvp_points()
  end

  defp revived_hp(%PlayerState{character_id: id, stats: stats}) do
    if DamageApplication.heal_refused?(:player, id) and
         Stats.get_equipment_modifier(stats, :restart_full_recover) <= 0,
       do: @frenzy_hp,
       else: :max
  end

  defp start_mental_strength(%{game_state: %{character_id: id}} = state) do
    params = [
      val1: @mental_strength_level,
      caster_id: id,
      duration:
        Definition.table_at_level(MoSteelbody.definition().duration, @mental_strength_level)
    ]

    {:reply, _outcome, state} = StatusManager.handle_apply_status(:sc_steelbody, params, state)
    state
  end

  defp clear_pvp_points(%{game_state: %{pvp_point: points} = player} = state) do
    if points != 0 and MapFlags.gvg2?(player.map_name) do
      CharacterPersistence.update_character(player.character_id, %{pvp_point: 0}, async: true)
      StateCommit.commit(state, %{player | pvp_point: 0})
    else
      state
    end
  end
end
