defmodule Aesir.ZoneServer.Mmo.Skill.TaekwonCombo do
  @moduledoc "Ordered stance chances and the player's transient kick opportunity."

  use TypedStruct

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Ref

  @stances [
    {:sc_readystorm, 412, 413, 15},
    {:sc_readydown, 414, 415, 15},
    {:sc_readyturn, 416, 417, 15},
    {:sc_readycounter, 418, 419, 20}
  ]
  @kicks Enum.map(@stances, &elem(&1, 2))
  @soul_linker JobMapid.from_job(:soul_linker)

  typedstruct enforce: true do
    field :skill_id, pos_integer()
    field :deadline, integer()
    field :duration, integer()
    field :generation, reference()
  end

  @doc "Soul Linkers cannot start the stance cast."
  @spec stance_attempt(Active.caster()) :: {:ok, Active.caster()} | {:error, :skill_failed}
  def stance_attempt(caster) do
    if soul_linker?(caster), do: {:error, :skill_failed}, else: {:ok, caster}
  end

  @doc "Toggles a held stance and reports its own no-damage effect."
  @spec toggle_stance(Active.caster(), pos_integer(), Definition.t()) :: {:ok, Active.caster()}
  def toggle_stance(caster, level, definition) do
    adapter = Caster.for(caster)
    id = adapter.id(caster)
    type = adapter.unit_type(caster)
    result = Interpreter.toggle_status(type, id, definition.status, val1: level)
    show_stance(caster, id, definition.id, level, if(match?({:ok, _}, result), do: 1, else: 0))
    {:ok, caster}
  end

  @doc "Rolls held stances in order after the normal swing's additional-effect gate."
  @spec open_from_swing(PlayerState.t(), :miss | :block | :hit, integer()) :: PlayerState.t()
  def open_from_swing(%PlayerState{character_id: id} = player, outcome, now)
      when outcome in [:block, :hit] do
    with true <- PlayerState.living?(player),
         {_status, stance_skill, kick, _chance} <- Enum.find(@stances, &stance_proc?(id, &1)) do
      show_stance(player, id, stance_skill, 1, 1)
      open(player, kick, now)
    else
      _no_stance -> player
    end
  end

  def open_from_swing(%PlayerState{} = player, :miss, _now), do: player

  defp stance_proc?(id, {status, _stance, 419, chance}) do
    if StatusStorage.has_status?(:player, id, status) do
      chance = counter_chance(id, chance)
      :rand.uniform(100) <= chance
    else
      false
    end
  end

  defp stance_proc?(id, {status, _stance, _kick, chance}) do
    StatusStorage.has_status?(:player, id, status) and :rand.uniform(100) <= chance
  end

  defp counter_chance(id, chance) do
    case StatusStorage.get_status(:player, id, :sc_skillrate_up) do
      %{val1: 419, val2: rate} ->
        Interpreter.remove_status(:player, id, :sc_skillrate_up)
        chance + div(chance * rate, 100)

      _other ->
        chance
    end
  end

  defp open(%PlayerState{stats: stats} = player, skill_id, now) do
    agi = Stats.get_effective_stat(stats, :agi)
    dex = Stats.get_effective_stat(stats, :dex)
    duration = 2_300 - 4 * agi - 2 * dex
    generation = make_ref()
    Process.send_after(self(), {:taekwon_combo_timeout, generation}, max(duration, 0))

    window = %__MODULE__{
      skill_id: skill_id,
      deadline: now + duration,
      duration: duration,
      generation: generation
    }

    %{player | taekwon_combo: window, attack_lock_until: window.deadline}
  end

  @doc "Drops only the window identified by the expired timer."
  @spec expire(PlayerState.t(), reference()) :: PlayerState.t()
  def expire(%PlayerState{taekwon_combo: %__MODULE__{generation: token}} = player, token),
    do: %{player | taekwon_combo: nil}

  def expire(%PlayerState{} = player, _token), do: player

  @doc "Requires a matching, unexpired window for a player's ordinary kick attempt."
  @spec kick_attempt(Active.caster(), pos_integer()) ::
          {:ok, Active.caster()} | {:error, :invalid_combo}
  def kick_attempt(
        %PlayerState{taekwon_combo: %__MODULE__{skill_id: skill_id, deadline: deadline}} = player,
        skill_id
      ) do
    if deadline > System.monotonic_time(:millisecond) and not soul_linker?(player),
      do: {:ok, player},
      else: {:error, :invalid_combo}
  end

  def kick_attempt(%PlayerState{}, _skill_id), do: {:error, :invalid_combo}
  def kick_attempt(caster, _skill_id), do: {:ok, caster}

  @doc "True for the four stance kicks."
  @spec stance_kick?(non_neg_integer()) :: boolean()
  def stance_kick?(skill_id), do: skill_id in @kicks

  @doc "Validates a stance kick and resolves its aim against the current attack, not the arming swing."
  @spec resolve_follow_up(
          PlayerState.t(),
          pos_integer(),
          Active.target(),
          Ref.t() | non_neg_integer() | nil,
          integer()
        ) ::
          {Active.target(), PlayerState.t(), :allow | :refuse}
  def resolve_follow_up(%PlayerState{} = player, skill_id, target, attack_target, now)
      when skill_id in @kicks do
    with %__MODULE__{skill_id: armed, deadline: deadline} when now < deadline <-
           player.taekwon_combo,
         {:ok, _player} <- stance_attempt(player) do
      if armed == skill_id,
        do: {aim(target, attack_target), player, :allow},
        else: {target, cancel_kick(player, now), :refuse}
    else
      _refused -> {target, player, :refuse}
    end
  end

  def resolve_follow_up(%PlayerState{} = player, _skill_id, target, _attack_target, _now),
    do: {target, player, :allow}

  defp aim(target, nil), do: target
  defp aim(_target, attack_target), do: {:unit, attack_target}

  @doc "A delivered stance kick cancels with attack recovery; another direct skill clears the window."
  @spec advance(PlayerState.t(), non_neg_integer(), integer()) :: PlayerState.t()
  def advance(%PlayerState{taekwon_combo: nil} = player, _skill_id, _now), do: player

  def advance(%PlayerState{} = player, skill_id, now) when skill_id in @kicks,
    do: cancel_kick(player, now)

  def advance(%PlayerState{} = player, _skill_id, _now), do: %{player | taekwon_combo: nil}

  defp cancel_kick(%PlayerState{stats: stats} = player, now) do
    motion = AttackSpeed.amotion_from_stats(stats)

    updated = %{
      player
      | taekwon_combo: nil,
        attack_lock_until: now + motion,
        last_attack_timestamp: 0
    }

    case player do
      %PlayerState{continuous_attack_timer: timer, combat_target_id: target}
      when is_reference(timer) and not is_nil(target) ->
        ref = Process.send_after(self(), {:combat, {:auto_attack, target}}, motion)
        PlayerState.set_continuous_timer(updated, ref)

      _other ->
        updated
    end
  end

  defp soul_linker?(%PlayerState{stats: %{progression: %{job_id: job_id}}}),
    do: :erlang.band(JobMapid.from_job(job_id), 0xFFF) == @soul_linker

  defp soul_linker?(_caster), do: false

  defp show_stance(caster, id, skill_id, level, result) do
    adapter = Caster.for(caster)
    {map_name, x, y} = adapter.position(caster)

    Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
      src_id: id,
      target_id: id,
      skill_id: skill_id,
      level: level,
      result: result
    })
  end
end
