defmodule Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.PreRenewal do
  @moduledoc """
  Classic player weapon bounds and post-defense refine/mastery arithmetic.

  A hit is split at its single post-defense attribute step, which the
  coordinator owns: `pre_element/2` runs the base (the right hand's weapon base
  divided by a split splash's `:splash_divisor`), its critical or positive
  non-critical equipment bonus, Kihop's rate on a weapon base, the target's
  critical reduction on a normal
  attack, the soft-only mode's soft DEF, skill ratio (with the status ratio
  adds), the equipment skill rates, the ATK percent, defense, refine and
  mastery stages;
  `post_element/2` runs the cards and final reduction. The non-critical bonus
  belongs to the weapon base only, never to the shield replacement. After
  defense the right hand keeps at least 1 damage and the left hand at least 0.
  """

  alias Aesir.ZoneServer.Mmo.Mechanics.Defense.PreRenewal, as: Defense
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkPower

  @behaviour PhysicalAttack

  @doc """
  Returns the hand's normal-attack base damage: the weapon base with its
  critical or non-critical equipment rate and Kihop's rate, as a normal attack
  rolls it, and on a critical the target's equipment critical reduction.
  """
  @spec normal_base(PhysicalAttack.parts(), PhysicalAttack.context()) :: integer()
  def normal_base(parts, context) do
    weapon = %{parts | source: :weapon}

    parts
    |> base(context)
    |> attack_bonus(weapon, context)
    |> kihop(weapon, context)
    |> critical_defense(context)
  end

  @doc """
  Carries a normal-attack base through the stages a classic attack also
  applies to it, the base of Magnum Break's fire share: the status ATK rate,
  the full DEF even when the attack itself ignores DEF or is critical, the
  right weapon's refine bonus, a minimum of 1, the weapon masteries
  (`mastery_atk`) and a minimum of 1 again.
  """
  @spec magnum_break_base(integer(), PhysicalAttack.context(), %{
          refine_atk: non_neg_integer(),
          mastery_atk: integer()
        }) :: integer()
  def magnum_break_base(base, context, %{refine_atk: refine, mastery_atk: mastery}) do
    defended =
      base
      |> PhysicalAttack.status_damage(context)
      |> Defense.apply_def(context.defense)

    max(max(defended + refine, 1) + mastery, 1)
  end

  @doc """
  Calculates one classic hit up to its post-defense attribute step.

  The post-defense stage (refine, minimum, masteries, post-defense status ATK)
  runs only for damage before it: a shield attack or soft-only attack that
  has nothing left stays at 0.
  """
  @spec pre_element(PhysicalAttack.parts(), PhysicalAttack.context()) :: integer()
  def pre_element(parts, context) do
    skilled = before_defense(parts, context)
    after_defense(skilled, parts, context, skilled != 0)
  end

  @doc "One hand's damage at the shared defense gate, including any earlier shield or base subtraction."
  @spec before_defense(PhysicalAttack.parts(), PhysicalAttack.context()) :: integer()
  def before_defense(parts, context) do
    base =
      parts
      |> base(context)
      |> div(splash_divisor(parts, context))
      |> attack_bonus(parts, context)
      |> kihop(parts, context)

    base =
      if is_nil(Map.get(context, :skill_id)), do: critical_defense(base, context), else: base

    base = base - base_soft_def(context)
    base = if parts.source == :shield, do: defend(base, context), else: base

    skilled =
      div(base * PhysicalAttack.skill_ratio(context), 100) + Map.get(context, :bonus_atk, 0)

    skilled
    |> PhysicalAttack.add_rate(Map.get(context, :skill_atk_rate, 0))
    |> PhysicalAttack.add_rate(-Map.get(context, :skill_taken_rate, 0))
    |> PhysicalAttack.status_damage(context)
  end

  @doc "Applies the shared defense decision, then the hand's refine, minimum and masteries."
  @spec after_defense(integer(), PhysicalAttack.parts(), PhysicalAttack.context(), boolean()) ::
          integer()
  def after_defense(skilled, parts, context, reduce?) do
    if reduce? do
      defended = if parts.source == :shield, do: skilled, else: defend(skilled, context)

      max(trunc(defended) + parts.refine_atk, minimum(parts)) + parts.mastery_atk +
        Map.get(context, :post_defense_atk, 0)
    else
      0
    end
  end

  # A split splash divides only the right hand's weapon base.
  defp splash_divisor(%{hand: :right_hand, source: :weapon}, context),
    do: Map.get(context, :splash_divisor, 1)

  defp splash_divisor(_parts, _context), do: 1

  # The soft-only mode takes the soft DEF off the base before the skill ratio and
  # applies no DEF afterwards.
  defp base_soft_def(%{defense_mode: :soft_only, defense: defense}), do: defense.soft_def
  defp base_soft_def(_context), do: 0

  # After its refine bonus the right hand keeps at least 1 damage, the left hand
  # only 0.
  defp minimum(%{hand: :left_hand}), do: 0
  defp minimum(_parts), do: 1

  @doc """
  Finishes one classic hit after its attribute step: the attacker's cards (with
  the range rates) and then the target's, each one product.
  """
  @spec post_element(integer(), PhysicalAttack.context()) :: integer()
  def post_element(damage, context) do
    damage
    |> PhysicalAttack.attacker_cardfix(context.attacker_cards)
    |> PhysicalAttack.defender_cardfix(weapon_cards(Map.get(context, :defender_cards)))
  end

  defp weapon_cards(nil), do: nil
  defp weapon_cards(%{weapon: cards}), do: cards

  # The weapon and ammunition rolls take the size fix together; status ATK
  # and the flat ATK channels join after it.
  defp base(parts, context) do
    weapon = div((parts.weapon_atk + Map.get(parts, :ammo_atk, 0)) * context.size_rate, 100)

    parts.status_atk + parts.flat_atk + weapon + parts.overrefine_atk +
      Map.get(context, :flat_bonus, 0)
  end

  defp attack_bonus(damage, _parts, %{critical?: true} = context) do
    PhysicalAttack.rate(damage, max(Map.get(context, :crit_atk_rate, 0), 0))
  end

  defp attack_bonus(damage, %{source: :weapon}, context) do
    if Map.get(context, :ignore_noncrit_atk_bonus, false),
      do: damage,
      else: non_crit_bonus(damage, Map.get(context, :non_crit_atk_rate, 0))
  end

  defp attack_bonus(damage, _parts, _context), do: damage

  # Kihop's rate joins the ordinary weapon base after its equipment bonus; a
  # shield skill's own base does not take it.
  defp kihop(damage, %{source: :weapon}, context),
    do: PhysicalAttack.add_rate(damage, Map.get(context, :kihop_rate, 0))

  defp kihop(damage, _parts, _context), do: damage

  @doc """
  The target's equipment critical reduction (`:crit_def_rate`) on a critical
  base. Classic takes it only on a normal attack's base, right after the
  attacker's critical bonus; a skill's own base never takes it.
  """
  @spec critical_defense(integer(), PhysicalAttack.context()) :: integer()
  def critical_defense(damage, %{critical?: true} = context),
    do: PhysicalAttack.add_rate(damage, -Map.get(context, :crit_def_rate, 0))

  def critical_defense(damage, _context), do: damage

  @doc """
  Adds a positive non-critical equipment rate's truncated share; a zero or
  negative rate leaves the damage unchanged.
  """
  @spec non_crit_bonus(integer(), integer()) :: integer()
  def non_crit_bonus(damage, rate) when rate > 0, do: damage + div(damage * rate, 100)
  def non_crit_bonus(damage, _rate), do: damage

  defp defend(damage, %{critical?: true}), do: damage
  defp defend(damage, context), do: PhysicalAttack.apply_defense(damage, context, Defense)

  @impl true
  @spec base_attack(PhysicalAttack.parts()) :: integer()
  def base_attack(parts) do
    parts.status_atk + parts.flat_atk + parts.weapon_atk + Map.get(parts, :ammo_atk, 0) +
      parts.refine_atk + parts.overrefine_atk + parts.mastery_atk
  end

  @impl true
  @spec weapon_bounds(PhysicalAttack.weapon_inputs()) :: {non_neg_integer(), non_neg_integer()}
  def weapon_bounds(inputs) do
    maximum = inputs.base_atk + Map.get(inputs, :status_watk, 0)
    minimum = min(div(max(inputs.dex, 0) * (80 + 20 * inputs.weapon_level), 100), maximum)
    minimum = if inputs.arrow?, do: div(minimum * maximum, 100), else: minimum
    maximum = max(minimum, maximum)

    if inputs.critical? or inputs.max_weapon_damage?,
      do: {maximum, maximum},
      else: {minimum, max(minimum, maximum - 1)}
  end

  @impl true
  def player_recipe, do: :hand_stages

  @impl true
  def post_element_bonuses?, do: true

  @doc "Classic prepares DEF even when the hit ignores it: the Magnum Break share reuses its VIT draw."
  @impl true
  def ignored_def_draws_vit?, do: true

  @impl true
  def critical_ignores_def?, do: true

  @impl true
  def skill_rates_before_defense?, do: true

  @impl true
  def normal_attack_critical_defense(base, crit_def_rate),
    do: PhysicalAttack.add_rate(base, -crit_def_rate)

  @doc "Classic has no critical multiplier on the scalar recipe."
  @impl true
  def critical_tail(damage, _crate, _crit_def_rate), do: damage

  @doc "Classic applies the ATK percent after the skill ratio."
  @impl true
  def split_atk_percent(adds, delta), do: {adds, delta}

  @doc "Classic applies the ATK percent to every skill, Sacrifice included."
  @impl true
  def skips_atk_percent?(_skill_id), do: false

  @doc "The minimum of 1 comes before the post-defense status ATK."
  @impl true
  def add_post_defense_atk(damage, status_atk), do: max(damage, 1) + status_atk

  @doc "Cart Revolution and Stave Crasher."
  @impl true
  def forced_neutral_skills, do: [153, 365]

  @doc "Kihop's party-based rate for every skill that takes the weapon base."
  @impl true
  def kihop_rate(attacker, _skill_id), do: TkPower.atk_rate(attacker, :pre_renewal)

  @doc "The range rate and Advanced Katar Mastery both join the attacker's card product."
  @impl true
  def attacker_card_rates(katar_rate), do: %{range_rates?: true, katar_rate: katar_rate}

  @doc "Only a target with exactly 100 DEF keeps the whole hit count."
  @impl true
  def unsplit_plant?(defense), do: defense == 100

  @doc "Maximize Power raises the MATK band to its maximum, as it does the weapon band."
  @impl true
  def maximize_power_matk(_rolled, maximum), do: maximum

  @doc "The MATK roll replaces the weapon base, without status ATK."
  @impl true
  def stave_crasher_opts(matk), do: [base_damage: matk, skip_status_atk: true]
end
