defmodule Aesir.ZoneServer.Unit.Player.Handlers.NaturalHealHandler do
  @moduledoc """
  Drives the per-session natural HP/SP regeneration tick.

  Every tick, dead or alive, it first runs the equipment periodic regen/loss
  (`EquipRegenHandler`), then gathers the facts `NaturalHeal` reads (merged
  status modifiers plus the equipment recovery rates, learned regeneration
  passives, the equipment no-regen mask, sitting, walking, overweight, the
  guild castle bonus, death or concealment, and Tension Relax), runs
  `NaturalHeal.plan/1` and `NaturalHeal.tick/4` over the session's
  `regen_timing`, and stores the new timing.

  A tick that restores HP or SP commits the game state, pushes the changed
  `SP_HP`/`SP_SP` and their recovery effects to the player, and persists
  asynchronously. Angel persists its reset separately even on a zero-point
  recovery.

  The skill channels' full-HP/SP gate reads HP and SP from before the equipment
  tick; the heals land on the values after it.

  The `:zone_server, :natural_regen` application flag (default `true`) turns
  natural regeneration off (the equipment tick still runs); integration tests use
  it to keep HP and SP still.

  ## /doridori

  A `DoridoriRequest` arms the one-use bonus (`Timing.doridori`) unless one is
  already armed: always for a Super Novice (any of its versions), only while
  holding the TaeKwon rest for a TaeKwon, Star Gladiator or Soul Linker (baby
  versions included), never for anyone else. The tick that spends it on a skill
  SP interval starts Earth Scroll at the player's Happy Break level, when it
  knows Happy Break, then rolls Angel for Star Gladiators before the heal lands.
  """

  alias Aesir.Commons.StatusParams
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Info
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Concealment
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipRegenHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Inputs
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpecialEffect

  @happy_break 423
  @resting_classes Enum.map([:taekwon, :star_gladiator, :soul_linker], &JobMapid.from_job/1)
  @super_novice JobMapid.from_job(:super_novice)

  @doc """
  Arms the `/doridori` bonus for the player's next skill SP recovery when its
  class and rest allow it and none is armed yet.
  """
  @spec handle_doridori(SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_doridori(%SessionState{regen_timing: %{doridori: true}} = state),
    do: {:noreply, state}

  def handle_doridori(%SessionState{game_state: player, regen_timing: timing} = state) do
    if doridori_allowed?(player),
      do: {:noreply, %{state | regen_timing: %{timing | doridori: true}}},
      else: {:noreply, state}
  end

  defp doridori_allowed?(%PlayerState{stats: %{progression: %{job_id: job_id}}} = player) do
    case :erlang.band(JobMapid.from_job(job_id), 0xFFF) do
      class when class in @resting_classes -> PlayerState.taekwon_rest?(player)
      @super_novice -> true
      _other -> false
    end
  end

  @doc """
  Runs one natural-heal tick of `elapsed_ms` for the player session.
  """
  @spec handle_tick(SessionState.t(), non_neg_integer()) :: {:noreply, SessionState.t()}
  def handle_tick(state, elapsed_ms),
    do: handle_tick(state, elapsed_ms, fn -> :rand.uniform(10_000) - 1 end)

  @doc "Runs the tick with an explicit zero-based Angel draw."
  @spec handle_tick(SessionState.t(), non_neg_integer(), (-> 0..9999)) ::
          {:noreply, SessionState.t()}
  def handle_tick(%SessionState{game_state: %{stats: before}} = state, elapsed_ms, draw) do
    {:noreply, state} = EquipRegenHandler.handle_tick(state, elapsed_ms)

    if Application.get_env(:zone_server, :natural_regen, true),
      do: run_tick(state, elapsed_ms, before.current_state, draw),
      else: {:noreply, state}
  end

  defp run_tick(%SessionState{game_state: game_state} = state, elapsed_ms, before, draw) do
    %{stats: stats, character_id: id} = game_state
    castle_regen_map = castle_regen_map(state)

    inputs = %Inputs{
      stats: stats,
      modifiers: regen_modifiers(game_state),
      passive_regen: Passives.regen(stats),
      sitting_regen: Passives.sitting_regen(game_state),
      no_regen_mask: Map.get(stats.modifiers.equipment, :no_regen, 0),
      sitting?: game_state.action_state == :sitting,
      walking?: game_state.movement_state == :moving,
      overweight?: Weight.regen_overweight?(game_state.inventory, stats),
      castle_bonus?: castle_regen_map != nil,
      blocked?: game_state.action_state == :dead or Concealment.unit_concealed?(:player, id),
      tension_relax?: StatusStorage.has_status?(:player, id, :sc_tensionrelax)
    }

    vitals = %{
      hp: stats.current_state.hp,
      sp: stats.current_state.sp,
      max_hp: stats.derived_stats.max_hp,
      max_sp: stats.derived_stats.max_sp,
      gate_hp: before.hp,
      gate_sp: before.sp
    }

    {hp_delta, sp_delta, timing} =
      inputs
      |> NaturalHeal.plan()
      |> NaturalHeal.tick(state.regen_timing, elapsed_ms, vitals)

    spent? = state.regen_timing.doridori and not timing.doridori
    state = %{state | regen_timing: timing, castle_regen_map: castle_regen_map}
    state = if spent?, do: spend_doridori(state, draw), else: state
    {:noreply, apply_regen(state, hp_delta, sp_delta)}
  end

  defp spend_doridori(%{game_state: player} = state, draw) do
    start_earth_scroll(player)

    with true <- StarGladiator.lineage?(player.stats.progression.job_id),
         true <- draw.() < Config.sg_angel_skill_ratio(),
         {:ok, cleared} <- StarGladiator.save(player, StarGladiator.clear(player.star_gladiator)) do
      state = state |> StateCommit.commit(cleared) |> SkillMenuHandler.clear_feeling()
      Info.reset(state.connection_pid)
      state
    else
      _ -> state
    end
  end

  defp start_earth_scroll(%PlayerState{character_id: id, stats: stats}) do
    case PlayerStats.skill_level(stats, @happy_break) do
      0 ->
        :ok

      level ->
        {:ok, happy_break} = Catalog.by_id(@happy_break)
        duration = Definition.table_at_level(happy_break.duration, level)
        params = [val1: level, caster_id: id, duration: duration]
        _started = StatusInterpreter.apply_status(:player, id, :sc_earthscroll, params)
        :ok
    end
  end

  # The castle bonus holds only on the map that granted it; any other map drops it.
  defp castle_regen_map(%SessionState{castle_regen_map: map, game_state: %{map_name: map}}),
    do: map

  defp castle_regen_map(%SessionState{}), do: nil

  # The equipment recovery rates add to the statuses' `hp_regen`/`sp_regen`.
  defp regen_modifiers(game_state) do
    status_modifiers = ModifierCalculator.get_all_modifiers(:player, game_state.character_id)
    equipment = game_state.stats.modifiers.equipment

    Enum.reduce([:hp_regen, :sp_regen], status_modifiers, fn key, acc ->
      case Map.get(equipment, key, 0) do
        0 -> acc
        bonus -> Map.update(acc, key, bonus, &(&1 + bonus))
      end
    end)
  end

  defp apply_regen(state, 0, 0), do: state

  defp apply_regen(%SessionState{game_state: game_state} = state, hp_delta, sp_delta) do
    %{stats: stats} = game_state
    new_hp = stats.current_state.hp + hp_delta
    new_sp = stats.current_state.sp + sp_delta
    stats = %{stats | current_state: %{stats.current_state | hp: new_hp, sp: new_sp}}
    state = StateCommit.commit(state, %{game_state | stats: stats})

    source = {:player, game_state.character_id}

    if hp_delta > 0 do
      StatusSync.send_param(state.connection_pid, StatusParams.hp(), new_hp)
      SpecialEffect.play(source, :hptime, :self)
    end

    if sp_delta > 0 do
      StatusSync.send_param(state.connection_pid, StatusParams.sp(), new_sp)
      SpecialEffect.play(source, :sptime, :self)
    end

    changed =
      %{}
      |> put_when(hp_delta > 0, :hp, new_hp)
      |> put_when(sp_delta > 0, :sp, new_sp)

    CharacterPersistence.update_stats(game_state.character_id, changed, async: true)
    state
  end

  defp put_when(map, true, key, value), do: Map.put(map, key, value)
  defp put_when(map, false, _key, _value), do: map
end
