defmodule Aesir.ZoneServer.Mmo.Combat.HitCalculations do
  @moduledoc """
  Hit/Miss calculation system

  This module handles accuracy vs flee calculations, perfect dodge and perfect
  hit mechanics, and determines whether attacks hit or miss:

  - Base hit rate: attacker.hit - target.flee in renewal;
    80 + attacker.hit - target.flee in pre-renewal
  - Perfect dodge: rand(1000) < target.perfect_dodge
  - Perfect hit: rand(100) < attacker.perfect_hit, ignoring the target's flee
  - Body state: a target that is petrified, frozen, stunned, asleep or
    imprisoned is always hit; one still petrifying or burning is not
  - The relative bonuses scale the raw rate, which is then clamped once to
    the 5-100% range
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Opt1
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay

  @min_hit_rate 5
  @max_hit_rate 100

  @typedoc """
  Result of a hit calculation.
  """
  @type hit_result :: :hit | :critical | :miss | :perfect_dodge

  @typedoc """
  Attacker stats required for hit calculations.

  `perfect_hit` is the equipment-granted percent chance to bypass the accuracy
  roll; call sites that carry no equipment context may omit it and it reads
  as 0. `skill_hit_rate_bonus_pct` and `hit_rate_bonus_pct` are relative percent
  bonuses applied in that order to the raw hit rate, before the clamp: the first
  is the cast skill's own accuracy bonus, the second the attacker's standing
  bonus from passives and gear. They compound; omitted call sites read as 0.
  `raw_hit_rate_bonus` is the cast skill's own flat bonus, added to the raw
  rate before the clamp (Back Stab's renewal +level).
  `critical` decides the attack's critical; it runs only after the perfect
  dodge check fails, and omitted call sites never crit.
  """
  @type attacker_stats :: %{
          :hit => non_neg_integer(),
          :char_id => integer(),
          optional(:critical) => (-> boolean()),
          optional(:unit_type) => atom(),
          optional(:perfect_hit) => non_neg_integer(),
          optional(:raw_hit_rate_bonus) => integer(),
          optional(:skill_hit_rate_bonus_pct) => integer(),
          optional(:hit_rate_bonus_pct) => integer(),
          optional(:hit_rate_bonus_flat) => integer()
        }

  @typedoc """
  Target stats required for hit calculations.
  """
  @type target_stats :: %{
          :flee => non_neg_integer(),
          :perfect_dodge => non_neg_integer(),
          :unit_id => integer(),
          optional(:body_state) => non_neg_integer(),
          optional(:hit_rate_taken_flat) => integer()
        }

  @doc """
  Calculates whether an attack hits or misses

  ## Formula
  Base hit rate = mode base + attacker.hit - target.flee

  ## Priority Order
  1. Perfect dodge check (highest priority) — the defender's evasion takes
     precedence over everything else
  2. Critical — the attacker's `critical` decision; a critical always hits
  3. Perfect hit check — bypasses the accuracy roll entirely
  4. Body state — a target held in a body state other than petrifying or
     burning (`:body_state`, see `body_state/1`) is always hit
  5. Regular hit/miss calculation

  ## Parameters
    - attacker_stats: Map containing attacker's hit stat, char_id and optional
      perfect_hit chance
    - target_stats: Map containing target's flee and perfect_dodge stats

  ## Returns
    - :critical - Attack is a critical, which always hits
    - :hit - Attack hits normally, or lands through a perfect hit
    - :miss - Attack misses due to insufficient hit rate
    - :perfect_dodge - Attack dodged perfectly (highest priority)

  ## Examples
      iex> attacker = %{hit: 120, char_id: 1}
      iex> target = %{flee: 0, perfect_dodge: 0, unit_id: 2}
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.calculate_hit_result(attacker, target)
      :hit

      iex> attacker = %{hit: 0, char_id: 1}
      iex> stunned = %{flee: 200, perfect_dodge: 0, unit_id: 2, body_state: 3}
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.calculate_hit_result(attacker, stunned)
      :hit
  """
  @spec calculate_hit_result(attacker_stats(), target_stats()) :: hit_result()
  def calculate_hit_result(attacker_stats, target_stats) do
    cond do
      perfect_dodge_triggered?(target_stats) ->
        :perfect_dodge

      Map.get(attacker_stats, :critical, fn -> false end).() ->
        :critical

      perfect_hit_triggered?(attacker_stats) ->
        :hit

      Map.get(attacker_stats, :unit_type) == :player and Fusion.active?(attacker_stats.char_id) ->
        :hit

      always_hit_body_state?(Map.get(target_stats, :body_state, 0)) ->
        :hit

      hit_successful?(calculate_hit_rate(attacker_stats, target_stats)) ->
        :hit

      true ->
        :miss
    end
  end

  @doc """
  Calculates the hit rate percentage

  ## Formula
  hit_rate = mode_base + attacker.hit - target.flee + raw_hit_rate_bonus
             - hit_rate_taken_flat

  The mode base is `0` in renewal and `80` in pre-renewal.

  The raw rate is scaled by the attacker's two optional relative bonuses,
  clamped to the 5-100% range, and only then raised by the flat
  `hit_rate_bonus_flat` (capped at 100). The relative bonuses are percentages
  of the raw rate rather than additions to the `hit` stat:
  `skill_hit_rate_bonus_pct` is the cast skill's own accuracy
  bonus (a skill's `+5%` per level) and applies first, `hit_rate_bonus_pct` is
  the attacker's standing bonus from passives and gear and applies to that
  already-boosted rate. The two therefore **compound**: `+50%` and `+20%` give
  `1.8x`, not `1.7x`.

  ## Parameters
    - attacker_stats: Map containing attacker's hit stat and the optional
      raw_hit_rate_bonus (a skill's flat bonus to the raw rate, before the
      clamp), skill_hit_rate_bonus_pct, hit_rate_bonus_pct, and hit_rate_bonus_flat (a
      flat addition applied after the clamp, e.g. Rapid Smiting's +20)
    - target_stats: Map containing target's flee stat and the optional
      hit_rate_taken_flat (a defender-side flat penalty subtracted from the raw
      rate, e.g. Blinding Mist against normal ranged attacks)

  ## Returns
    - Integer between 5 and 100 representing hit rate percentage

  ## Examples
      iex> attacker = %{hit: 220}
      iex> target = %{flee: 100}
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.calculate_hit_rate(attacker, target)
      100

  With HIT 170 and FLEE 110, the rate is 60% in Renewal and 100% in classic.
  With HIT 180, FLEE 150 and a 50% relative bonus, the rate is 45% in Renewal
  and 100% in classic. A rate at or below 5% stays at 5%.
  """
  @spec calculate_hit_rate(attacker_stats(), target_stats()) :: 5..100
  def calculate_hit_rate(attacker_stats, target_stats) do
    raw_hit_rate =
      Mechanics.player_formulas().hit_rate_base() + attacker_stats.hit - target_stats.flee +
        Map.get(attacker_stats, :raw_hit_rate_bonus, 0) -
        Map.get(target_stats, :hit_rate_taken_flat, 0)

    clamped_hit_rate =
      raw_hit_rate
      |> scale_by(Map.get(attacker_stats, :skill_hit_rate_bonus_pct, 0))
      |> scale_by(Map.get(attacker_stats, :hit_rate_bonus_pct, 0))
      |> max(@min_hit_rate)
      |> min(@max_hit_rate)

    min(@max_hit_rate, clamped_hit_rate + Map.get(attacker_stats, :hit_rate_bonus_flat, 0))
  end

  @doc """
  Returns the target's current body state (petrified, frozen, stunned, ...),
  for `target_stats` as `:body_state`.
  """
  @spec body_state(Combatant.t()) :: non_neg_integer()
  def body_state(%Combatant{unit_type: unit_type, unit_id: unit_id}),
    do: StatusDisplay.spawn_state(unit_type, unit_id).body_state

  defp always_hit_body_state?(body_state),
    do: body_state not in [Opt1.id(:none), Opt1.id(:stonewait), Opt1.id(:burning)]

  @doc """
  Flat hit-rate penalty a defender's statuses impose on a normal (skill-less)
  attack, read from `:normal_ranged_hit_taken_flat` when the swing is ranged
  and zero for melee. Callers put it in `target_stats` as `:hit_rate_taken_flat`.
  """
  @spec normal_attack_hit_taken_flat(Combatant.t(), Combatant.t()) :: integer()
  def normal_attack_hit_taken_flat(%Combatant{} = attacker, %Combatant{} = defender) do
    if DamageCalculator.ranged_hit?(attacker, []) do
      defender.unit_type
      |> ModifierCalculator.get_battle_modifiers(defender.unit_id)
      |> Map.get(:normal_ranged_hit_taken_flat, 0)
    else
      0
    end
  end

  defp scale_by(hit_rate, 0), do: hit_rate
  defp scale_by(hit_rate, bonus_pct), do: div(hit_rate * (100 + bonus_pct), 100)

  @doc """
  Checks if perfect dodge is triggered

  Perfect dodge uses the flee2 stat (displayed as perfect_dodge/10 in client)
  and triggers when rand(1000) < perfect_dodge value.

  ## Parameters
    - target_stats: Map containing target's perfect_dodge stat

  ## Returns
    - true if perfect dodge triggered
    - false if no perfect dodge

  ## Examples
      iex> target = %{perfect_dodge: 0}
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.perfect_dodge_triggered?(target)
      false

      iex> target = %{perfect_dodge: 1000}
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.perfect_dodge_triggered?(target)
      true
  """
  @spec perfect_dodge_triggered?(target_stats()) :: boolean()
  def perfect_dodge_triggered?(target_stats) do
    perfect_dodge_chance = target_stats.perfect_dodge

    # No perfect dodge possible if stat is 0
    if perfect_dodge_chance <= 0 do
      false
    else
      random_roll = :rand.uniform(1000) - 1
      random_roll < perfect_dodge_chance
    end
  end

  @doc """
  Checks if a perfect hit is triggered.

  A perfect hit makes the attack land regardless of the accuracy roll, ignoring
  the target's flee entirely. The chance is the attacker's equipment-granted
  percent `perfect_hit` value and triggers when rand(100) < that value.

  Attackers without the key — mobs and any call site with no equipment context
  — never trigger it.

  ## Examples
      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.perfect_hit_triggered?(%{hit: 10})
      false

      iex> Aesir.ZoneServer.Mmo.Combat.HitCalculations.perfect_hit_triggered?(%{perfect_hit: 100})
      true
  """
  @spec perfect_hit_triggered?(attacker_stats()) :: boolean()
  def perfect_hit_triggered?(attacker_stats) do
    perfect_hit_chance = Map.get(attacker_stats, :perfect_hit, 0)

    if perfect_hit_chance <= 0 do
      false
    else
      random_roll = :rand.uniform(100) - 1
      random_roll < perfect_hit_chance
    end
  end

  @spec hit_successful?(0..100) :: boolean()
  defp hit_successful?(hit_rate) do
    random_roll = :rand.uniform(100)
    random_roll <= hit_rate
  end
end
