defmodule Aesir.ZoneServer.Mmo.Skills.Monk.Combo do
  @moduledoc """
  Session-owned state for the Monk and Champion combo chain and for the window
  a linked Hunter's Double Strafe opens toward Beast Strafing. Everything is pure
  except the functions that open a skill's window, which schedule its timeout in
  the calling session (`open_follow_up/4` also reads the caster's Fury).

  Generations make delayed timeout messages harmless after a window advances or
  is cancelled. Deadlines use monotonic milliseconds supplied by the caller.

  A window is not tied to a unit and holds no target: it only names the skill
  the chain allows next. A follow-up is aimed at the caster's current attack
  target when it starts (see `SkillHandler`).

  A window ends at its deadline, when its owner dies (its statuses go with it),
  and inside every other skill attack its owner makes, hit or miss. For a cast,
  `end_on_attack/2` applies that last rule to the window the effect returned,
  keeping a window that effect opened itself. A skill attack made in another
  process ends only the window whose generation it saw before the attack.

  Stages: `:quadruple`, `:thrust` and `:beast_strafing` name the skill the
  window allows; `:extremity` is the window after Raging Thrust; `:tiger_fist`
  and `:chain_crush` are the windows after Glacier Fist and Chain Crush Combo.

  `follow_up_stage/2` decides which window a landed combo skill opens, from the
  skills the caster knows, the spirit spheres left after that skill's own cost,
  and whether Fury is active:

    * after Raging Quadruple Blow: Raging Thrust (1+ sphere);
    * after Raging Thrust: Glacier Fist (1+ sphere), Chain Crush (2+), or Asura
      Strike (4+ and Fury);
    * after Glacier Fist: Chain Crush (2+);
    * after Chain Crush: Asura Strike (1+ and Fury).

  Renewal and pre-renewal share these rules, except that in pre-renewal Chain
  Crush also opens toward Glacier Fist (1+ sphere), so the two can loop.

  A window a Monk or Champion combo skill opens lasts its after-cast delay, at
  least the caster's attack motion, plus a 300 ms grace, so the follow-up can be
  cast once the delay has passed. Until the window ends the caster neither
  attacks nor walks (`PlayerState.lock_for_combo/3`), even when the chain moves
  on or ends sooner. The Beast Strafing window lasts 2000 ms, or the caster's
  attack motion when that is longer, and holds neither.
  """

  use TypedStruct

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Fury
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Root
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats

  @asura 271
  @chain_combo 272
  @thrust 273
  @grace_ms 300
  @tiger_fist 371
  @chain_crush 372
  @beast_strafing 499
  @beast_strafing_ms 2_000
  @combo_skills [@asura, @chain_combo, @thrust, @tiger_fist, @chain_crush, @beast_strafing]
  @self_aimed [@chain_combo, @thrust, @tiger_fist, @chain_crush]

  @type stage ::
          :idle
          | :quadruple
          | :thrust
          | :extremity
          | :tiger_fist
          | :chain_crush
          | :beast_strafing
  @type follow_up_ctx :: %{
          learned: map(),
          spheres: non_neg_integer(),
          fury?: boolean()
        }

  typedstruct do
    field :stage, stage(), default: :idle
    field :deadline, integer()
    field :generation, non_neg_integer(), default: 0
  end

  @doc """
  The target a combo skill's use is aimed at, given the target the player
  named and the unit they are attacking (`nil` when none).

  While a window is open and the skill's cast-begin conditions pass
  (`castbegin_ok`, evaluated only then), the use is aimed at the attack target;
  without one, a use aimed at the player themselves has no target. A
  self-aimed follow-up outside a window is aimed the same way. Raging
  Quadruple Blow under Root is then aimed at the caught unit. Any other skill
  keeps its target. `{:unit, 0}` names no unit.
  """
  @spec use_target(map(), integer(), term(), integer() | nil, (-> boolean())) :: term()
  def use_target(caster, skill_id, target, attack_target, castbegin_ok),
    do: caster |> aim(skill_id, target, attack_target, castbegin_ok) |> elem(0)

  @doc """
  `use_target/5`, plus whether the use counts as a combo: aimed by its window
  or as a self-aimed follow-up. A combo used while its caster is swinging at
  its attack target has the attack's reach and skips the skill's range check.
  """
  @spec aim(map(), integer(), term(), integer() | nil, (-> boolean())) :: {term(), boolean()}
  def aim(%{combo: combo} = caster, skill_id, target, attack_target, castbegin_ok)
      when skill_id in @combo_skills do
    now = System.monotonic_time(:millisecond)

    {target, combo?} =
      cond do
        open?(combo, now) and castbegin_ok.() ->
          {attack_target(target, attack_target), true}

        skill_id in @self_aimed and target == :self ->
          {attack_target(target, attack_target), true}

        true ->
          {target, false}
      end

    {root_target(caster, skill_id, target), combo?}
  end

  def aim(_caster, _skill_id, target, _attack_target, _castbegin_ok), do: {target, false}

  defp attack_target(_target, attack_target) when is_integer(attack_target) and attack_target > 0,
    do: {:unit, attack_target}

  defp attack_target(:self, _attack_target), do: {:unit, 0}
  defp attack_target(target, _attack_target), do: target

  defp root_target(%{character_id: caster_id}, @chain_combo, target) do
    case Root.linked_peer(:player, caster_id) do
      {_type, peer_id} -> {:unit, peer_id}
      nil -> target
    end
  end

  defp root_target(_caster, _skill_id, target), do: target

  @doc """
  What a combo skill costs: its own cost, or 2 SP under the Monk link whatever
  SP modifiers the caster has. Spheres are not affected.
  """
  @spec cost(PlayerState.t(), pos_integer(), Definition.t()) :: Cost.t()
  def cost(caster, level, definition) do
    sp =
      if SoulLink.held?({:player, caster.character_id}, :monk),
        do: 2,
        else: Cost.resolve_sp(caster, definition, level)

    Cost.from_definition(caster, definition, level, sp: sp)
  end

  @doc "Returns an idle combo state."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Opens or replaces a combo window."
  @spec open(t(), stage(), integer()) :: t()
  def open(%__MODULE__{} = combo, stage, deadline) when stage != :idle do
    %__MODULE__{stage: stage, deadline: deadline, generation: combo.generation + 1}
  end

  @doc "Whether a window is open at `now` (any stage)."
  @spec open?(t(), integer()) :: boolean()
  def open?(%__MODULE__{stage: stage, deadline: deadline}, now),
    do: stage != :idle and is_integer(deadline) and deadline != 0 and now < deadline

  @doc "Whether the open window is one of `stages` at `now`."
  @spec open?(t(), stage() | [stage()], integer()) :: boolean()
  def open?(%__MODULE__{} = combo, stages, now) when is_list(stages),
    do: open?(combo, now) and combo.stage in stages

  def open?(combo, stage, now), do: open?(combo, [stage], now)

  @doc """
  The cast-begin condition of a combo follow-up: the window must be one of
  `stages`, or the skill is refused silently.
  """
  @spec check(t(), stage() | [stage()], integer()) :: :ok | {:error, :invalid_combo}
  def check(combo, stages, now),
    do: if(open?(combo, stages, now), do: :ok, else: {:error, :invalid_combo})

  @doc """
  Returns the window a landed combo skill opens, or `:idle` when the chain
  closes. `spheres` must be the count left after the skill's own cost.
  """
  @spec follow_up_stage(:quadruple | :thrust | :tiger_fist | :chain_crush, follow_up_ctx()) ::
          stage()
  def follow_up_stage(:quadruple, ctx) do
    if knows?(ctx, @thrust) and ctx.spheres >= 1, do: :thrust, else: :idle
  end

  def follow_up_stage(:thrust, ctx) do
    if (knows?(ctx, @tiger_fist) and ctx.spheres >= 1) or
         (knows?(ctx, @chain_crush) and ctx.spheres >= 2) or asura?(ctx, 4),
       do: :extremity,
       else: :idle
  end

  def follow_up_stage(:tiger_fist, ctx) do
    if knows?(ctx, @chain_crush) and ctx.spheres >= 2, do: :tiger_fist, else: :idle
  end

  def follow_up_stage(:chain_crush, ctx) do
    if asura?(ctx, 1) or (pre_renewal?() and knows?(ctx, @tiger_fist) and ctx.spheres >= 1),
      do: :chain_crush,
      else: :idle
  end

  @doc """
  Opens the window a landed `opener` earns, replacing any open one, or closes
  the chain, and returns `caster` holding it. `caster` has already paid the
  opener's spheres. The window lasts the opener's after-cast `delay`, at least
  the caster's attack motion, plus the grace, holds the caster's attacks and
  walking for as long, and schedules `{:combo_timeout, generation}` to the
  calling session.
  """
  @spec open_follow_up(
          PlayerState.t(),
          :quadruple | :thrust | :tiger_fist | :chain_crush,
          integer(),
          non_neg_integer()
        ) :: {:ok, PlayerState.t()}
  def open_follow_up(caster, opener, now, delay) do
    ctx = %{
      learned: PlayerStats.effective_skills(caster.stats),
      spheres: SpiritSpheres.count(caster.spirit_spheres),
      fury?: Fury.active?(caster.character_id)
    }

    case follow_up_stage(opener, ctx) do
      :idle ->
        {:ok, %{caster | combo: cancel(caster.combo)}}

      stage ->
        amotion = AttackSpeed.amotion_from_stats(caster.stats)
        {:ok, open_window(caster, stage, now, max(amotion, delay) + @grace_ms)}
    end
  end

  @doc """
  Returns `caster` holding the window a Raging Trifecta Blow proc at `now`
  earns, after the proc armed its skill delay: while the caster knows Raging
  Quadruple Blow it lasts until the caster may use skills again, at least the
  caster's `amotion`, plus the grace, holds the caster's attacks and walking
  for as long, and schedules `{:combo_timeout, generation}` to the calling
  session. Otherwise any open window ends.
  """
  @spec open_after_trifecta(PlayerState.t(), integer(), non_neg_integer()) :: PlayerState.t()
  def open_after_trifecta(caster, now, amotion) do
    if knows?(%{learned: PlayerStats.effective_skills(caster.stats)}, @chain_combo) do
      open_window(caster, :quadruple, now, max(amotion, caster.act_delay_until - now) + @grace_ms)
    else
      %{caster | combo: cancel(caster.combo)}
    end
  end

  @doc """
  Returns `caster` holding the window their Double Strafe at `now` opens toward
  Beast Strafing: 2000 ms, or the caster's attack motion when that is longer. It
  holds neither attacks nor walking and schedules `{:combo_timeout, generation}`
  to the calling session. A caster without Beast Strafing is returned unchanged.
  """
  @spec open_beast_strafing(PlayerState.t(), integer()) :: PlayerState.t()
  def open_beast_strafing(caster, now) do
    if PlayerStats.skill_level(caster.stats, @beast_strafing) > 0 do
      amotion = AttackSpeed.amotion_from_stats(caster.stats)
      schedule_window(caster, :beast_strafing, now, max(amotion, @beast_strafing_ms))
    else
      caster
    end
  end

  defp open_window(caster, stage, now, window) do
    caster
    |> schedule_window(stage, now, window)
    |> PlayerState.lock_for_combo(now + window, now)
  end

  defp schedule_window(caster, stage, now, window) do
    combo = open(caster.combo, stage, now + window)
    SessionTimers.send_after({:combo_timeout, combo.generation}, window)
    %{caster | combo: combo}
  end

  defp asura?(ctx, min_spheres),
    do: knows?(ctx, @asura) and ctx.fury? and ctx.spheres >= min_spheres

  defp knows?(%{learned: learned}, skill_id), do: Learned.learned_level(learned, skill_id) > 0

  defp pre_renewal?, do: GameMode.mode() == :pre_renewal

  @doc """
  Ends a window the window's owner ended by another skill attack.

  `before` is the caster's combo state when its skill effect started and
  `after_effect` the one that effect returned. The reference ends `SC_COMBO`
  inside every skill attack its owner makes and then opens the window that
  attack earns, so a window the effect left untouched is ended here and one the
  effect opened or closed itself is kept.
  """
  @spec end_on_attack(t(), t()) :: t()
  def end_on_attack(%__MODULE__{} = before, %__MODULE__{} = after_effect) do
    if after_effect.generation == before.generation,
      do: cancel(after_effect),
      else: after_effect
  end

  @doc "Expires a matching generation once its deadline has elapsed."
  @spec expire(t(), non_neg_integer(), integer()) :: t()
  def expire(%__MODULE__{} = combo, generation, now) do
    if combo.stage != :idle and combo.generation == generation and now >= combo.deadline,
      do: cancel(combo),
      else: combo
  end

  @doc "Cancels an active window and invalidates its outstanding timeout."
  @spec cancel(t()) :: t()
  def cancel(%__MODULE__{stage: :idle} = combo), do: combo

  def cancel(%__MODULE__{} = combo) do
    %__MODULE__{generation: combo.generation + 1}
  end
end
