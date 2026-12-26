defmodule Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack do
  @moduledoc """
  Pure player physical-attack arithmetic over captured combat inputs.

  Implementations return inclusive weapon bounds; the shared coordinator owns
  random draws, status lookups and hit delivery.
  """

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Mechanics.Defense
  alias Aesir.ZoneServer.Mmo.Mechanics.MagicDamage

  @typedoc """
  Effective player attack inputs captured during stat recomputation.

  `mastery_atk` is every passive ATK plus the right-hand Star Crumb bonus;
  `weapon_mastery_atk` is only the weapon masteries' part of it (for the
  left hand's weapon in `left_weapon_mastery_atk`), `star_atk` and
  `left_star_atk` each hand's Star Crumb bonus, and `weapon_research_atk` and
  `hilt_binding_atk` those two passives' ATK. `bare_right_atk` and
  `bare_left_atk` are the bAtk weapon ATK of a hand that holds no weapon.
  """
  @type snapshot :: %{
          optional(:weapon_mastery_atk) => integer(),
          optional(:left_weapon_mastery_atk) => integer(),
          optional(:star_atk) => integer(),
          optional(:left_star_atk) => integer(),
          optional(:weapon_research_atk) => integer(),
          optional(:hilt_binding_atk) => integer(),
          optional(:bare_right_atk) => non_neg_integer(),
          optional(:bare_left_atk) => non_neg_integer(),
          status_atk: integer(),
          flat_atk: integer(),
          mastery_atk: integer(),
          str: integer(),
          dex: integer()
        }

  @typedoc """
  Selected weapon and effective stats used for its damage roll. `status_watk`
  is the status weapon ATK the hand takes: it raises the classic maximum and
  shifts the renewal centre, never the renewal variance.
  """
  @type weapon_inputs :: %{
          optional(:status_watk) => integer(),
          base_atk: non_neg_integer(),
          refine_atk: non_neg_integer(),
          weapon_level: non_neg_integer(),
          primary_stat: integer(),
          dex: integer(),
          arrow?: boolean(),
          critical?: boolean(),
          max_weapon_damage?: boolean()
        }

  @typedoc """
  Hand-local damage inputs; Renewal's weapon roll already includes refine.
  `ammo_atk` is the applicable ammunition contribution, already rolled for a
  classic non-critical hit, before its mode-specific size or attribute step.
  """
  @type parts :: %{
          optional(:ammo_atk) => non_neg_integer(),
          status_atk: integer(),
          flat_atk: integer(),
          weapon_atk: integer(),
          refine_atk: non_neg_integer(),
          overrefine_atk: non_neg_integer(),
          mastery_atk: integer(),
          hand: :right_hand | :left_hand,
          source: :weapon | :shield
        }

  @typedoc """
  The target's card reductions in product order: `weapon` for the weapon and
  equipment components, `status` (without the element resists) for renewal's
  status and mastery components. `nil` when the target has no cards to apply
  (it is not a player).
  """
  @type defender_cards :: %{weapon: [integer()], status: [integer()]} | nil

  @typedoc """
  Captured modifier and defense values; implementations perform no lookups.

  `post_card_equip_atk` joins Renewal equipment ATK after its card modifiers
  and before EDP, without contributing to the earlier percentage ATK part.
  `kihop_rate` is Kihop's percent on the ordinary weapon base, which a
  shield-sourced hit never takes. `status_damage_rate` is the percent one of the
  attacker's statuses adds before DEF, `post_defense_rate` the percent a renewal
  skill adds right after DEF and the minimum of 1.
  """
  @type context :: %{
          optional(:defense_mode) =>
            :normal
            | :simple
            | :ignore
            | :ignore_status
            | :soft_only
            | {:pierce, Defense.piercing()},
          optional(:flat_bonus) => integer(),
          optional(:post_card_equip_atk) => integer(),
          optional(:post_card_weapon_atk) => non_neg_integer(),
          optional(:atk_rate) => integer(),
          optional(:status_skill_ratio) => integer(),
          optional(:post_defense_atk) => integer(),
          optional(:base_atk_rate) => integer(),
          optional(:damage_multiplier) => number(),
          optional(:long_atk_rate) => integer(),
          optional(:short_atk_rate) => integer(),
          optional(:defender_cards) => defender_cards(),
          optional(:res) => integer(),
          optional(:critical?) => boolean(),
          optional(:crit_atk_rate) => integer(),
          optional(:crit_def_rate) => integer(),
          optional(:non_crit_atk_rate) => integer(),
          optional(:ignore_noncrit_atk_bonus) => boolean(),
          optional(:anger_rate) => non_neg_integer(),
          optional(:kihop_rate) => non_neg_integer(),
          optional(:crate) => integer(),
          optional(:skill_id) => pos_integer() | nil,
          optional(:skill_ratio) => integer(),
          optional(:bonus_atk) => integer(),
          optional(:splash_divisor) => pos_integer(),
          optional(:status_damage_rate) => non_neg_integer(),
          optional(:post_defense_rate) => non_neg_integer(),
          optional(:skill_atk_rate) => integer(),
          optional(:skill_taken_rate) => integer(),
          optional(:patk) => integer(),
          optional(:equipment_atk_rate) => integer(),
          optional(:stave_matk) => non_neg_integer(),
          optional(:edp_level) => non_neg_integer(),
          optional(:katar_atk_rate) => non_neg_integer(),
          optional(:watk_element_rate) => integer(),
          size_rate: integer(),
          attacker_cards: [integer()],
          defense: Defense.physical_context()
        }

  @typedoc "The short- and long-attack rates a hit's range selected."
  @type range_rates :: %{short_atk_rate: integer(), long_atk_rate: integer()}

  @doc """
  Applies the attacker's card percentages as one per-mille factor: each
  percentage multiplies the factor in order, truncating, and the damage takes
  the factor once.
  """
  @spec attacker_cardfix(integer(), [integer()]) :: integer()
  def attacker_cardfix(damage, cards), do: cardfix(damage, cards, 1)

  @doc """
  Applies the target's card reductions as one per-mille factor, without
  creating damage from an empty component. `nil` applies nothing.
  """
  @spec defender_cardfix(integer(), [integer()] | nil) :: integer()
  def defender_cardfix(damage, nil), do: damage
  def defender_cardfix(damage, cards), do: cardfix(damage, cards, -1)

  defp cardfix(damage, cards, sign) do
    factor = Enum.reduce(cards, 1000, &MagicDamage.factor(&2, sign * &1))
    MagicDamage.apply_factor(damage, factor)
  end

  @doc """
  Applies the ATK percent (`:atk_rate`, its points over 100) as one truncating
  product, then the generic damage-multiplier channel. Classic's stage after the
  skill ratio; renewal folds the percent into the ratio instead.
  """
  @spec status_damage(integer(), context()) :: integer()
  def status_damage(damage, context) do
    damage
    |> rate(Map.get(context, :atk_rate, 0))
    |> damage_multiplier(context)
  end

  @doc "Applies the generic damage-multiplier channel."
  @spec damage_multiplier(number(), context()) :: integer()
  def damage_multiplier(damage, context),
    do: trunc(damage * (1 + Map.get(context, :damage_multiplier, 0)))

  @doc """
  The skill ratio with the status ratio adds (Over Thrust, Frenzy) that the
  source sums into it, for every attack including a normal one.
  """
  @spec skill_ratio(context()) :: integer()
  def skill_ratio(context),
    do: Map.get(context, :skill_ratio, 100) + Map.get(context, :status_skill_ratio, 0)

  @doc "Adds the short- and long-attack rates the hit's range selected, in that order."
  @spec range_damage(integer(), context() | range_rates()) :: integer()
  def range_damage(damage, context) do
    damage
    |> add_rate(Map.get(context, :short_atk_rate, 0))
    |> add_rate(Map.get(context, :long_atk_rate, 0))
  end

  @doc """
  Applies the selected existing DEF formula or the restricted flat-defense recipe.
  The soft-only mode applies none: its soft DEF already left the base.
  """
  @spec apply_defense(number(), context(), module()) :: number()
  def apply_defense(damage, %{defense_mode: :simple, defense: defense}, _implementation) do
    damage - defense.hard_def - defense.soft_def
  end

  def apply_defense(damage, %{defense_mode: mode}, _implementation)
      when mode in [:ignore, :soft_only],
      do: damage

  def apply_defense(damage, %{defense_mode: {:pierce, source}} = context, implementation) do
    ratio = skill_ratio(context) + Map.get(context, :atk_rate, 0)
    implementation.pierce(damage, context.defense, ratio, source)
  end

  def apply_defense(damage, context, implementation) do
    implementation.apply_def(damage, context.defense)
  end

  @doc """
  Adds a percentage of the damage, truncating the added amount toward zero.
  """
  @spec add_rate(number(), integer()) :: integer()
  def add_rate(damage, rate), do: trunc(damage) + div(trunc(damage) * rate, 100)

  @doc "Applies additive percentage points with integer truncation."
  @spec rate(number(), integer()) :: integer()
  def rate(damage, rate), do: div(trunc(damage) * (100 + rate), 100)

  @doc "Returns the unmodified sum of the selected hand's attack components."
  @callback base_attack(parts()) :: integer()

  @doc "Returns inclusive bounds for one selected weapon, without rolling."
  @callback weapon_bounds(weapon_inputs()) :: {non_neg_integer(), non_neg_integer()}

  @doc """
  How a player's weapon hit is built: `:hand_stages` runs each hand to its
  post-defense refine and masteries and one attribute step on the result;
  `:components` steps each attack component before the ratio and defense.
  """
  @callback player_recipe() :: :hand_stages | :components

  @doc """
  Whether flat bonuses (Star Crumb, spirit spheres, Envenom, EDP, the Magnum
  Break share, Weapon Research, Hilt Binding) follow the attribute step outside
  the hit block, so a fled attack still takes them.
  """
  @callback post_element_bonuses?() :: boolean()

  @doc """
  Whether a hit that ignores DEF still prepares the target's defense (and its
  VIT draw) for the stages after the attribute step.
  """
  @callback ignored_def_draws_vit?() :: boolean()

  @doc "Whether a critical skips DEF on the scalar recipe."
  @callback critical_ignores_def?() :: boolean()

  @doc """
  Whether the scalar recipe takes the equipment skill rates before DEF, rather
  than after the post-defense stage.
  """
  @callback skill_rates_before_defense?() :: boolean()

  @doc """
  The target's equipment critical reduction on a critical normal attack's
  base, before the ratio and every modifier.
  """
  @callback normal_attack_critical_defense(integer(), integer()) :: integer()

  @doc """
  The scalar recipe's critical tail after the attribute step, given the
  critical damage rate and the target's equipment critical reduction.
  """
  @callback critical_tail(integer(), integer(), integer()) :: integer()

  @doc """
  Splits the status ratio adds and the ATK percent's points over 100 into the
  adds the skill ratio takes and the points applied after it.
  """
  @callback split_atk_percent(integer(), integer()) :: {integer(), integer()}

  @doc """
  Adds the post-defense status ATK to a non-staged hit's defended damage and
  keeps the minimum of 1.
  """
  @callback add_post_defense_atk(integer(), integer()) :: integer()

  @doc "Kihop's percent on the attacker's ordinary weapon base."
  @callback kihop_rate(Combatant.t()) :: non_neg_integer()

  @doc """
  The attacker card options that depend on the ruleset, given Advanced Katar
  Mastery's rate: whether the range rate joins the card product, and the katar
  rate it takes.
  """
  @callback attacker_card_rates(non_neg_integer()) :: %{
              range_rates?: boolean(),
              katar_rate: non_neg_integer()
            }

  @doc """
  Whether an unsplit plant skill keeps its whole hit count against an
  infinite-defense target with this DEF.
  """
  @callback unsplit_plant?(integer()) :: boolean()

  @doc "Maximize Power's MATK for Stave Crasher, from the rolled value and the band's maximum."
  @callback maximize_power_matk(non_neg_integer(), non_neg_integer()) :: non_neg_integer()

  @doc "The options a non-player's Stave Crasher adds to its weapon hit, from its MATK roll."
  @callback stave_crasher_opts(non_neg_integer()) :: keyword()
end
