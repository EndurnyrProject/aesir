defmodule Aesir.ZoneServer.Mmo.Skill.TaekwonCombo do
  @moduledoc """
  Ordered stance chances and the kick windows of players and monsters.

  A window arms one kick until its deadline. A stance window arms its stance's
  kick and locks normal attacks until it ends. A Tumbling block arms Flying Kick
  for 2000 ms against the attacker it blocked, without the attack lock; while
  it is open, a stance kick is refused without closing it, and the client shows
  Flying Kick as aimed at no target (`tumble_aim?/1`). A later window always
  replaces the current one.

  A stance window allows its own kick, or any of the four for a TaeKwon ranker
  (`TaekwonRanker.eligible?/3`); another kick closes it with attack recovery.
  A delivered kick closes the window with attack recovery, unless the player is
  on the TaeKwon board: then the window chains, arming that kick again for the
  window's own span from the kick, with no new attack lock. A chained window
  allows any kick but the last one, which closes it without attack recovery.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRanker
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Mob.MobState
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
  @jump_kick 421
  @tumble_duration 2_000
  @soul_linker JobMapid.from_job(:soul_linker)

  typedstruct enforce: true do
    field :skill_id, pos_integer()
    field :deadline, integer()
    field :duration, integer()
    field :generation, reference()
    field :target, Ref.t() | nil, enforce: false, default: nil
    field :last_kick, pos_integer() | nil, enforce: false, default: nil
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
    Effect.show(caster, :self, level, definition, result)
    {:ok, caster}
  end

  @doc "Rolls held stances in order after the normal swing's additional-effect gate."
  @spec open_from_swing(PlayerState.t(), :miss | :block | :hit, integer()) :: PlayerState.t()
  def open_from_swing(%PlayerState{character_id: id} = player, outcome, now)
      when outcome in [:block, :hit] do
    with true <- PlayerState.living?(player),
         {_status, stance_skill, kick, _chance} <- Enum.find(@stances, &stance_proc?(id, &1)) do
      {:ok, stance} = Catalog.by_id(stance_skill)
      Effect.show(player, :self, 1, stance)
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

  @doc """
  Arms Flying Kick against `attacker` for 2000 ms from `now`, the time of the
  Tumbling block, replacing any open window and leaving normal attacks
  unlocked. Runs in the holder's session; a dead holder opens nothing.
  """
  @spec open_from_tumble(holder, Ref.t() | nil, integer()) :: holder
        when holder: PlayerState.t() | MobState.t()
  def open_from_tumble(holder, attacker, now) do
    if Unit.living?(holder) do
      deadline = now + @tumble_duration
      generation = make_ref()
      remaining = max(deadline - System.monotonic_time(:millisecond), 0)
      Process.send_after(self(), {:taekwon_combo_timeout, generation}, remaining)

      window = %__MODULE__{
        skill_id: @jump_kick,
        deadline: deadline,
        duration: @tumble_duration,
        generation: generation,
        target: attacker
      }

      %{holder | taekwon_combo: window}
    else
      holder
    end
  end

  @doc "Whether a Tumbling block's Flying Kick window is open at `now`."
  @spec tumble_armed?(PlayerState.t() | MobState.t(), integer()) :: boolean()
  def tumble_armed?(%{taekwon_combo: %__MODULE__{skill_id: @jump_kick} = w}, now),
    do: now < w.deadline

  def tumble_armed?(%{taekwon_combo: _}, _now), do: false

  @doc "The blocked attacker a monster's Flying Kick locks onto when the cast begins."
  @spec tumble_target(MobState.t(), non_neg_integer(), integer()) :: Ref.t() | nil
  def tumble_target(%MobState{} = mob, @jump_kick, now) do
    if tumble_armed?(mob, now), do: mob.taekwon_combo.target
  end

  def tumble_target(%MobState{}, _skill_id, _now), do: nil

  @doc """
  Whether the client shows Flying Kick aimed at no target: from a Tumbling
  block until its window ends or another window replaces it.
  """
  @spec tumble_aim?(PlayerState.t()) :: boolean()
  def tumble_aim?(%PlayerState{taekwon_combo: %__MODULE__{skill_id: @jump_kick}}), do: true
  def tumble_aim?(%PlayerState{}), do: false

  @doc "Drops only the window identified by the expired timer."
  @spec expire(holder, reference()) :: holder when holder: PlayerState.t() | MobState.t()
  def expire(%{taekwon_combo: %__MODULE__{generation: token}} = holder, token),
    do: %{holder | taekwon_combo: nil}

  def expire(%{taekwon_combo: _} = holder, _token), do: holder

  @doc "Requires an unexpired window that allows `skill_id` for a player's ordinary kick attempt."
  @spec kick_attempt(Active.caster(), pos_integer()) ::
          {:ok, Active.caster()} | {:error, :invalid_combo}
  def kick_attempt(%PlayerState{taekwon_combo: %__MODULE__{} = window} = player, skill_id) do
    if window.deadline > System.monotonic_time(:millisecond) and not soul_linker?(player) and
         kick_check(window, player, skill_id) == :ready,
       do: {:ok, player},
       else: {:error, :invalid_combo}
  end

  def kick_attempt(%PlayerState{}, _skill_id), do: {:error, :invalid_combo}
  def kick_attempt(caster, _skill_id), do: {:ok, caster}

  @doc "True for Flying Kick."
  @spec jump_kick?(non_neg_integer()) :: boolean()
  def jump_kick?(skill_id), do: skill_id == @jump_kick

  @doc """
  Whether a Flying Kick use at `now` is a combo use: a window is open and
  either armed Flying Kick or the player is no Soul Linker. A combo use keeps
  the attack going and, while attacking, has the attack's reach.
  """
  @spec combo_use?(PlayerState.t(), non_neg_integer(), integer()) :: boolean()
  def combo_use?(%PlayerState{} = player, @jump_kick, now) do
    case player.taekwon_combo do
      %__MODULE__{skill_id: armed, deadline: deadline} when now < deadline ->
        armed == @jump_kick or not soul_linker?(player)

      _closed ->
        false
    end
  end

  def combo_use?(%PlayerState{}, _skill_id, _now), do: false

  @doc "True for the four stance kicks."
  @spec stance_kick?(non_neg_integer()) :: boolean()
  def stance_kick?(skill_id), do: skill_id in @kicks

  @doc """
  Validates a stance kick and resolves its aim against the current attack, not
  the arming swing. A Tumbling window refuses a stance kick and stays open; a
  chained window's last kick closes it; any other kick the window does not
  allow closes it with attack recovery.

  Flying Kick used while a window is open, when the window armed it or the
  player is no Soul Linker, is aimed at the attacker a Tumbling window holds;
  otherwise at the current attack, or at no unit when aimed at the player with
  no attack. Outside a window it keeps its target.
  """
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
    with %__MODULE__{deadline: deadline} = window when now < deadline <- player.taekwon_combo,
         {:ok, _player} <- stance_attempt(player) do
      case kick_check(window, player, skill_id) do
        :ready -> {aim(target, attack_target), player, :allow}
        :repeat -> {target, %{player | taekwon_combo: nil}, :refuse}
        :mismatch -> {target, cancel_kick(player, now), :refuse}
        :tumble -> {target, player, :refuse}
      end
    else
      _refused -> {target, player, :refuse}
    end
  end

  def resolve_follow_up(%PlayerState{} = player, @jump_kick, target, attack_target, now) do
    if combo_use?(player, @jump_kick, now),
      do: {jump_aim(player.taekwon_combo, target, attack_target), player, :allow},
      else: {target, player, :allow}
  end

  def resolve_follow_up(%PlayerState{} = player, _skill_id, target, _attack_target, _now),
    do: {target, player, :allow}

  defp aim(target, nil), do: target
  defp aim(_target, attack_target), do: {:unit, attack_target}

  defp jump_aim(%__MODULE__{target: {_type, _id} = attacker}, _target, _attack_target),
    do: {:unit, attacker}

  defp jump_aim(_window, :self, nil), do: {:unit, 0}
  defp jump_aim(_window, target, attack_target), do: aim(target, attack_target)

  defp kick_check(%__MODULE__{skill_id: @jump_kick}, _player, _skill_id), do: :tumble
  defp kick_check(%__MODULE__{last_kick: skill_id}, _player, skill_id), do: :repeat

  defp kick_check(%__MODULE__{last_kick: nil, skill_id: armed}, player, skill_id) do
    if armed == skill_id or ranker?(player), do: :ready, else: :mismatch
  end

  defp kick_check(%__MODULE__{}, _player, _skill_id), do: :ready

  defp ranker?(%PlayerState{character_id: id, stats: %{progression: progression}}),
    do: TaekwonRanker.eligible?(id, progression.job_id, progression.base_level)

  @doc """
  Settles the window after a skill attack: a delivered stance kick chains the
  window for a TaeKwon board member and otherwise closes it with attack
  recovery; another direct skill clears the window. A window already past its
  deadline ends with neither.
  """
  @spec advance(PlayerState.t(), non_neg_integer(), integer()) :: PlayerState.t()
  def advance(%PlayerState{taekwon_combo: nil} = player, _skill_id, _now), do: player

  def advance(
        %PlayerState{taekwon_combo: %__MODULE__{deadline: deadline}} = player,
        skill_id,
        now
      )
      when skill_id in @kicks and now < deadline do
    if TaekwonBoard.member?(player.character_id),
      do: chain(player, skill_id, now),
      else: cancel_kick(player, now)
  end

  def advance(%PlayerState{} = player, _skill_id, _now), do: %{player | taekwon_combo: nil}

  defp chain(%PlayerState{taekwon_combo: window} = player, skill_id, now) do
    generation = make_ref()
    Process.send_after(self(), {:taekwon_combo_timeout, generation}, max(window.duration, 0))

    chained = %{
      window
      | skill_id: skill_id,
        last_kick: skill_id,
        deadline: now + window.duration,
        generation: generation
    }

    %{player | taekwon_combo: chained}
  end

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
end
