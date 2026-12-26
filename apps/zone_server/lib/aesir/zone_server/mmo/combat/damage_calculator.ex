defmodule Aesir.ZoneServer.Mmo.Combat.DamageCalculator do
  @moduledoc """
  Unified damage calculation system for all unit types.

  This module consolidates the duplicate damage calculation logic that was
  previously split between player and mob combat systems. It provides a
  single physical-damage entry point with mode-specific player arithmetic.

  ## Key Features

  - Unified damage calculation for all unit types (players, mobs, future units)
  - Composable modifier pipeline (size, race, element, status effects)
  - Mode-specific player attack components and defense formulas
  - Critical hit processing

  ## Usage

      attacker_combatant = %{...}  # Standardized combatant structure
      defender_combatant = %{...}  # Standardized combatant structure

      case DamageCalculator.calculate_damage(attacker_combatant, defender_combatant) do
        {:ok, damage_result} ->
          # damage_result contains: %{damage: integer(), is_critical: boolean()}
        {:error, reason} ->
          # Handle error
      end
  """

  require Logger

  alias Aesir.ZoneServer.Mmo.Combat.AtkPercent
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.DamageShared
  alias Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Combat.SizeModifiers
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.PreRenewal, as: PreRenewalAttack
  alias Aesir.ZoneServer.Mmo.Mechanics.PhysicalAttack.Renewal, as: RenewalAttack
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.AssassinCross.AscKatar
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.Anger

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.WeaponTypes
  alias Aesir.ZoneServer.Unit.Player.WeaponHand

  @emperium_mob_id 1288

  @typedoc """
  Result of damage calculation containing final damage and critical hit status.
  """
  @type damage_result :: %{
          required(:damage) => non_neg_integer(),
          required(:is_critical) => boolean(),
          optional(:plant) => plant()
        }

  @typedoc """
  How an infinite-defense contact divides over its hits: `:emperium` keeps its
  single contact, `:unsplit` multiplies a split skill's contact by its hit
  count, `:ordinary` divides like any other hit.
  """
  @type plant :: :emperium | :unsplit | :ordinary

  @typedoc """
  Standardized combatant structure for damage calculations.
  References the Combatant struct defined in the Combatant module.
  """
  @type combatant :: Combatant.t()

  @typedoc """
  A physical skill's `:skill_ratio`: a percent the status ratio adds join, or
  `{:running, fun}` transforming the whole running ratio.
  """
  @type skill_ratio :: integer() | {:running, (integer() -> integer())}

  @doc """
  Calculates physical damage using the booted ruleset.

  This is the main entry point for all damage calculations, regardless of
  unit type (player, mob, future units). The function handles:

  1. Base attack calculation (delegated to unit-specific logic)
  2. Modifier applications (size, race, element, status effects)
  3. Mode-specific defense and component ordering
  4. Critical hit processing

  ## Parameters
    - attacker: Standardized combatant structure for attacker
    - defender: Standardized combatant structure for defender

  ## Returns
    - {:ok, damage_result} on success
    - {:error, reason} on failure

  ## Examples

      attacker = build_player_combatant(player_stats)
      defender = build_mob_combatant(mob_data)

      case DamageCalculator.calculate_damage(attacker, defender) do
        {:ok, %{damage: 150, is_critical: false}} ->
          apply_damage_to_target(defender, 150)
        {:error, reason} ->
          handle_damage_error(reason)
      end
  """
  @spec calculate_damage(combatant(), combatant()) :: {:ok, damage_result()} | {:error, atom()}
  def calculate_damage(attacker, defender), do: calculate_damage(attacker, defender, [])

  @doc """
  Calculates damage with skill modifiers.

  Options:
    - `:skill_ratio` - percent of base attack the skill deals (default `100`).
      A Bash at level 10 passes `400` for 400% weapon damage. `{:running, fun}`
      instead transforms the whole running ratio: `fun` receives 100 plus the
      status ratio adds (plus the ATK percent points in renewal) and returns the
      ratio, so a skill that multiplies also multiplies the adds.
    - `:force_crit` - the hit is a critical. The critical is decided by the
      attack before its hit roll (it always hits), so the calculator never
      rolls one; without `:force_crit` the hit is not critical.
    - `:critical_max_weapon` - when `false`, a critical keeps normal weapon
      variance instead of maximum weapon damage. Default `true`.
    - `:bonus_atk` - flat ATK added after the skill-ratio step and before the
      modifier/defense pipeline (e.g. Envenom's `+15×level` mastery). Default `0`.
    - `:fixed_damage` - when set to an integer, short-circuits the entire
      pipeline and returns that flat value, bypassing base attack, skill ratio,
      modifiers, defense, criticals, and any flee/hit consideration (e.g. Stone
      Fling's fixed `50`). Default `nil`.
    - `:element` - overrides the attack element for this hit only, taking
      priority over both the weapon element and an `SC_WATK_ELEMENT` endow
      (e.g. Envenom's poison, Sand Attack's earth). Default `nil` (resolve
      normally).
    - `:status_damage_rate` - percent one of the attacker's statuses adds to a
      player's weapon or shield hit before DEF (Sonic Blow and Shield Boomerang
      under their links). In classic it scales the damage after the skill ratio
      and the ATK percent; in renewal the status, weapon, equipment and mastery
      parts, never the equipment percentage part. A non-player's hit and a
      `:base_damage` one do not take it. Default `0`.
    - `:post_defense_rate` - renewal only: percent the skill adds to a player's
      weapon hit right after DEF and its minimum of 1, before the equipment skill
      rates (Sonic Blow with Sonic Acceleration). Default `0`.
    - `:refine_atk` - with `:base_damage`, a classic player's refine bonus,
      added after DEF unless the skill takes no refine bonus. Default `0`.

  Player weapon hits use the active physical-attack component pipeline, including
  mode-specific ratio, element and cardfix ordering. Non-player hits and explicit
  `:base_damage` replacements retain the shared scalar modifier pipeline.
  """
  @spec calculate_damage(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage(attacker, defender, opts) do
    attacker
    |> calculate_damage_with(defender, opts, :primary, :normal)
    |> with_misc_part(attacker, defender, opts)
  end

  @doc """
  Calculates left-hand weapon damage without attacker cardfix.

  The selected left hand supplies weapon ATK, refine, overrefine, subtype, and
  element. Global attacker modifiers and every defender-side channel remain active.
  Returns `{:error, :no_left_hand}` when no left-hand snapshot is available.
  """
  @spec calculate_secondary_hand_damage(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_secondary_hand_damage(%Combatant{left_hand: nil}, _defender, _opts),
    do: {:error, :no_left_hand}

  def calculate_secondary_hand_damage(attacker, defender, opts) do
    calculate_damage_with(
      attacker,
      defender,
      opts,
      :secondary,
      :normal
    )
  end

  @doc """
  Calculates physical damage while omitting only attacker equipment cardfix.

  Equipment-derived DEF-ignore, skill and range rates, status/passive modifiers,
  and defender-side channels remain active.
  """
  @spec calculate_damage_ignoring_attacker_cards(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_ignoring_attacker_cards(attacker, defender, opts) do
    calculate_damage_with(
      attacker,
      defender,
      opts,
      :ignore_attacker_cards,
      :normal
    )
  end

  @doc """
  Calculates physical damage while omitting the target's cards for a player attacker.

  A player attacker's weapon components skip the target's card reductions; any
  other attacker keeps them, as does every other channel of the pipeline. The
  result stops at the calculator: GvG reductions, final modifiers, absorb and
  reflect stay with the caller.
  """
  @spec calculate_damage_ignoring_target_cards(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_ignoring_target_cards(attacker, defender, opts) do
    calculate_damage_with(attacker, defender, opts, :ignore_target_cards, :normal)
  end

  @doc """
  Calculates physical skill damage while omitting the defender's status DEF.

  This restricted entry point preserves equipment DEF and the rest of the
  weapon-damage pipeline. It exists for skills whose mechanic explicitly
  ignores status DEF without exposing a general bypass option.
  """
  @spec calculate_damage_ignoring_status_def(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_ignoring_status_def(attacker, defender, opts) do
    calculate_damage_with(
      attacker,
      defender,
      opts,
      :primary,
      :ignore_status
    )
  end

  @doc """
  Calculates physical skill damage using the simplified (flat) defense reduction.

  For a skill with simplified defense (e.g. Asura Strike), the renewal
  `Attack * (4000 + eDEF) / (4000 + eDEF*10)` curve is replaced by a flat
  subtraction of hard + soft DEF (`total_atk - (eDEF + sDEF)`). Every other
  channel - status DEF modifiers, equipment DEF-ignore, divine protection, phys
  damage reduction, and the min-1 clamp - is unchanged.
  """
  @spec calculate_damage_simple_defense(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_simple_defense(attacker, defender, opts) do
    calculate_damage_with(
      attacker,
      defender,
      opts,
      :primary,
      :simple
    )
  end

  @doc """
  Calculates physical skill damage while skipping the defender's DEF entirely.

  Used by skills the classic ruleset declares as ignoring defense (e.g. Asura
  Strike); every other channel of the pipeline is unchanged.
  """
  @spec calculate_damage_ignoring_defense(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_ignoring_defense(attacker, defender, opts) do
    calculate_damage_with(attacker, defender, opts, :primary, :ignore)
  end

  @doc """
  Calculates physical skill damage subtracting only the defender's soft DEF.

  Used by skills the classic ruleset declares as ignoring DEF while still
  losing the target's soft DEF (classic Acid Terror): the status soft DEF,
  without any attacker-dependent bonus, comes off the base attack before the
  skill ratio, so the ratio and every later rate scale the remainder.
  """
  @spec calculate_damage_soft_defense_only(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_damage_soft_defense_only(attacker, defender, opts) do
    calculate_damage_with(attacker, defender, opts, :primary, :soft_only)
  end

  @doc """
  Calculates Stave Crasher's hit from the coordinator's single MATK roll.

  `opts` must carry that roll as `:matk`, a non-negative integer, and otherwise
  takes the `calculate_damage/3` options. A renewal player adds it to the weapon
  component after the equipment percentage part and before the weapon cards; an
  ordinary renewal non-player hit does not use it. In classic it replaces the
  weapon roll: base ATK, overrefine, status weapon ATK and status ATK rate drop
  out, while size, the non-critical rate, refine, mastery, defense, cards and
  both attribute steps remain, and Maximize Power raises the roll to the band's
  maximum. Returns `{:error, :invalid_matk}` without a valid roll.
  """
  @spec calculate_stave_crasher_damage(combatant(), combatant(), keyword()) ::
          {:ok, damage_result()} | {:error, atom()}
  def calculate_stave_crasher_damage(attacker, defender, opts) do
    case Keyword.pop(opts, :matk) do
      {matk, opts} when is_integer(matk) and matk >= 0 ->
        stave_crasher_damage(attacker, defender, opts, maximized_matk(attacker, matk))

      _invalid ->
        {:error, :invalid_matk}
    end
  end

  defp maximized_matk(%{combat_stats: %{max_weapon_damage: true, matk_max: max}}, matk),
    do: Mechanics.physical_attack().maximize_power_matk(matk, max)

  defp maximized_matk(_attacker, matk), do: matk

  @doc """
  Calculates the damage a weapon attack still deals after the target fled it.

  In classic a fled weapon attack skips its hit block but still runs the rest
  of the weapon recipe on zero damage. That covers the bonuses that follow the
  attribute step (Star Crumb, spirit spheres, Envenom's flat ATK and its
  attribute step), the Magnum Break share (its normal-attack base is zero), the
  0 cap, Weapon Research and Hilt Binding, and both sides' cards. The caller
  repeats the result over the attack's divisions. It delivers a total of at
  least 1 as a connected hit and anything less as the miss. A dual wielder's
  normal attack also returns its left hand's `:left_components` for
  `calculate_secondary_hand_damage/3`. Renewal keeps these bonuses inside the
  hit block, so a fled renewal attack deals only a player skill's own late flat
  ATK (`:late_atk_bonus`). Takes the `calculate_damage/3` options; the result is
  never critical.
  """
  @spec calculate_fled_damage(combatant(), combatant(), keyword()) :: {:ok, damage_result()}
  def calculate_fled_damage(attacker, defender, opts) do
    fled =
      if Mechanics.physical_attack().post_element_bonuses?(),
        do: {:ok, classic_fled_damage(select_weapon_hand(attacker, :primary), defender, opts)},
        else: {:ok, %{damage: renewal_late_atk(attacker, opts), is_critical: false}}

    with_misc_part(fled, attacker, defender, opts)
  end

  # A player skill's own flat ATK (`:late_atk_bonus`, the stance kicks' unarmed
  # Running ATK): renewal adds it after the attribute step, its 0 cap and the
  # critical bonus, a fled attack included.
  defp renewal_late_atk(%{unit_type: :player}, opts), do: Keyword.get(opts, :late_atk_bonus, 0)
  defp renewal_late_atk(_attacker, _opts), do: 0

  # Classic Soul Destroyer's INT part (`:misc_part`, the skill's base): the misc
  # tail with the hit's range and no element step, carried beside the weapon
  # damage for the target's own settlement. It never rolls flee.
  defp with_misc_part({:ok, result}, attacker, defender, opts) do
    case Keyword.get(opts, :misc_part) do
      base when is_integer(base) ->
        range = if Keyword.get(opts, :ranged, false), do: :long, else: :short

        {:ok, %{damage: misc}} =
          MiscDamageCalculator.calculate_misc_damage(attacker, defender,
            skill_id: Keyword.fetch!(opts, :skill_id),
            attack_flag: BattleFlags.build(:misc, range, true),
            base_damage: base,
            ignore_element: true
          )

        {:ok, Map.put(result, :misc_part, misc)}

      nil ->
        {:ok, result}
    end
  end

  defp with_misc_part(error, _attacker, _defender, _opts), do: error

  # Neither hand has damage, so the attribute step itself is skipped; the Magnum
  # Break share's zero base still takes its element.
  defp classic_fled_damage(attacker, defender, opts) do
    hit = %{
      attacker: attacker,
      defender: defender,
      opts: opts,
      critical: %{damage: 0, is_critical: false},
      modifiers: attacker_status_modifiers(attacker)
    }

    element = hit_element(attacker, hit.modifiers, opts)
    left = fled_left_stage(hit, element)

    damage =
      0
      |> classic_after_element(hit, element, :right_hand)
      |> classic_edp(hit, fn -> left || 0 end)
      |> classic_watk(hit, %{left: fn -> left || 0 end, base: fn -> 0 end})
      |> max(0)
      |> Kernel.+(classic_late_atk(hit))
      |> fled_cards(hit, element)

    result = %{damage: damage, is_critical: false}

    if is_integer(left) and dual_wield?(attacker),
      do: Map.put(result, :left_components, max(left, 0)),
      else: result
  end

  # A normal attack's left hand (a dual wield's weapon or a katar's empty hand)
  # takes its own Star Crumb and the spirit spheres too; a skill never uses it.
  defp fled_left_stage(hit, element) do
    with nil <- Keyword.get(hit.opts, :skill_id),
         %{} <- left_hand_attacker(hit.attacker) do
      classic_after_element(0, hit, element, :left_hand)
    else
      _no_left_hand -> nil
    end
  end

  # Cards only scale damage there is. A player's hit takes its own attack cards
  # and the target's cards; any other attacker's takes only the target's.
  defp fled_cards(0, _hit, _element), do: 0

  defp fled_cards(damage, %{attacker: %{unit_type: :player}} = hit, _element) do
    context =
      player_damage_context(
        hit.attacker,
        hit.defender,
        hit.opts,
        :primary,
        {:normal, %{}},
        %{source: :weapon},
        hit.critical
      )

    PreRenewalAttack.post_element(damage, context)
  end

  defp fled_cards(damage, hit, element), do: scalar_target_cards(damage, hit, element)

  defp stave_crasher_damage(%{unit_type: :player} = attacker, defender, opts, matk) do
    opts = Keyword.put(opts, :stave_matk, matk)
    calculate_damage_with(attacker, defender, opts, :primary, :normal)
  end

  defp stave_crasher_damage(attacker, defender, opts, matk),
    do:
      calculate_damage(
        attacker,
        defender,
        opts ++ Mechanics.physical_attack().stave_crasher_opts(matk)
      )

  defp calculate_damage_with(attacker, defender, opts, attack_path, defense_mode) do
    cond do
      infinite_defense_hit?(attacker, defender, opts) ->
        plant_contact(select_weapon_hand(attacker, attack_path), defender, opts, attack_path)

      fixed_damage = Keyword.get(opts, :fixed_damage) ->
        {:ok, %{damage: fixed_damage, is_critical: false}}

      true ->
        calculate_pipeline_damage(attacker, defender, opts, attack_path, defense_mode)
    end
  end

  defp calculate_pipeline_damage(attacker, defender, opts, attack_path, defense_mode) do
    attacker = select_weapon_hand(attacker, attack_path)

    if attacker.unit_type == :player and not Keyword.has_key?(opts, :base_damage),
      do: calculate_player_pipeline_damage(attacker, defender, opts, attack_path, defense_mode),
      else:
        calculate_ordinary_pipeline_damage(attacker, defender, opts, attack_path, defense_mode)
  end

  # A split splash divides only the computed base; a skill's own base stays whole.
  defp scalar_splash_divisor(opts) do
    if Keyword.has_key?(opts, :base_damage),
      do: 1,
      else: Keyword.get(opts, :splash_divisor, 1)
  end

  # The scalar recipe of non-player hits and of player hits with a replaced base:
  # modifiers and DEF, the post-defense minimum, the attribute step, the critical
  # tail and then the target's cards. The critical is
  # decided first: it sets a non-player's base to its maximum and, in classic,
  # skips DEF. A classic player's hit takes its refine and masteries after DEF
  # and its attack cards only after the attribute step, Weapon Research and Hilt
  # Binding.
  defp calculate_ordinary_pipeline_damage(
         attacker,
         defender,
         opts,
         attack_path,
         defense_mode
       ) do
    critical? = critical_decision(opts)
    base_soft_def = base_soft_def(defender, defense_mode)

    defense_mode =
      if critical? and Mechanics.physical_attack().critical_ignores_def?(),
        do: :ignore,
        else: defense_mode

    skill_ratio = Keyword.get(opts, :skill_ratio, 100)
    bonus_atk = Keyword.get(opts, :bonus_atk, 0)
    modifiers = attacker_status_modifiers(attacker)
    classic_player? = staged_player?(attacker)

    {ratio, atk_percent} = scalar_ratio(skill_ratio, attacker, opts, modifiers)

    with {:ok, base_atk} <- calculate_base_attack(attacker, opts),
         base_atk = div(base_atk, scalar_splash_divisor(opts)),
         base_atk = classic_scalar_critical_defense(base_atk, defender, opts, critical?),
         base_atk = base_atk - base_soft_def,
         patk_atk = apply_patk_multiplier(base_atk, attacker),
         skilled_atk = div(patk_atk * ratio, 100) + bonus_atk,
         modified_atk =
           apply_attack_modifiers(
             skilled_atk,
             attacker,
             defender,
             opts,
             attack_path,
             modifiers,
             atk_percent
           ),
         total_atk = modified_atk + scalar_banes(attacker, defender, classic_player?),
         total_atk = apply_res_reduction(total_atk, defender),
         mode = hand_defense_mode(defense_mode, attacker, defender, attack_path, opts[:skill_id]),
         {:ok, defended, defense} <-
           scalar_defense_stage(total_atk, defender, attacker, mode, ratio) do
      hit = %{
        attacker: attacker,
        defender: defender,
        opts: opts,
        modifiers: modifiers,
        critical?: critical?,
        defense: defense
      }

      taken =
        defended
        |> scalar_post_defense(hit, classic_player?, total_atk)
        |> renewal_skill_rates(hit)
        |> scalar_element(hit)
        |> classic_player_cards(hit, attack_path, classic_player?)
        |> scalar_critical(hit, critical?)
        |> scalar_target_cards(hit, hit_element(attacker, modifiers, opts))

      {:ok, %{damage: taken, is_critical: critical?}}
    end
  end

  # The scalar hit's skill ratio and the ATK percent left for the modifier stage:
  # classic scales by the ratio with its status adds and multiplies by the
  # percent after; renewal starts the ratio from the percent and multiplies by
  # nothing after.
  defp scalar_ratio(skill_ratio, attacker, opts, modifiers) do
    skill_id = Keyword.get(opts, :skill_id)
    adds = status_skill_ratio(modifiers, skill_id)
    delta = atk_percent_delta(attacker.unit_type, skill_id, modifiers)
    {ratio_adds, after_ratio} = Mechanics.physical_attack().split_atk_percent(adds, delta)
    {resolve_ratio(skill_ratio, ratio_adds), 100 + after_ratio}
  end

  # A running ratio transforms the whole value the status stages built from 100;
  # a plain percent only adds to them.
  defp resolve_ratio({:running, fun}, addends), do: fun.(100 + addends)
  defp resolve_ratio(ratio, addends), do: ratio + addends

  # The player context's ratio fields: a running ratio is resolved into
  # `skill_ratio` with nothing left to add, keeping the classic ATK percent apart.
  defp context_ratio({:running, fun}, adds, delta) do
    {ratio_adds, after_ratio} = Mechanics.physical_attack().split_atk_percent(adds, delta)
    %{skill_ratio: fun.(100 + ratio_adds), status_skill_ratio: 0, atk_rate: after_ratio}
  end

  defp context_ratio(ratio, adds, delta),
    do: %{skill_ratio: ratio, status_skill_ratio: adds, atk_rate: delta}

  # The banes are a classic player's post-defense masteries; every other hit adds
  # them before DEF.
  defp scalar_banes(_attacker, _defender, true), do: 0

  defp scalar_banes(attacker, defender, false),
    do: demon_bane_bonus(attacker, defender) + beast_bane_bonus(attacker, defender)

  # DEF and the post-defense stage run only for an attack with damage before
  # them; one with nothing stays at 0 and prepares no defense.
  defp scalar_defense_stage(0, _defender, _attacker, _mode, _ratio), do: {:ok, 0, %{}}

  defp scalar_defense_stage(total_atk, defender, attacker, {:pierce, source}, ratio) do
    defense = player_defense_context(defender, attacker, :normal)
    {:ok, Mechanics.defense().pierce(total_atk, defense, ratio, source), defense}
  end

  defp scalar_defense_stage(total_atk, defender, attacker, mode, _ratio),
    do: scalar_defense(total_atk, defender, attacker, mode)

  defp scalar_post_defense(damage, _hit, _classic_player?, 0), do: damage

  defp scalar_post_defense(damage, hit, classic_player?, _total_atk),
    do: scalar_post_defense(damage, hit, classic_player?)

  # A classic player's post-defense stage: the refine bonus, the minimum of 1, the
  # weapon masteries and the post-defense status ATK, each where the skill takes
  # it. Every other hit adds the post-defense status ATK of whatever holds it, a
  # classic one after a minimum of 1, and keeps a minimum of 1.
  defp scalar_post_defense(damage, hit, true) do
    skill_id = Keyword.get(hit.opts, :skill_id)

    refine =
      if AtkPercent.stacks_masteries?(skill_id, :refine),
        do: Keyword.get(hit.opts, :refine_atk, 0),
        else: 0

    mastery =
      if AtkPercent.stacks_masteries?(skill_id, :all),
        do: hand_mastery_atk(hit.attacker, hit.defender),
        else: 0

    max(damage + refine, 1) + mastery + post_defense_atk(hit.modifiers, skill_id)
  end

  defp scalar_post_defense(damage, hit, false) do
    status_atk = post_defense_atk(hit.modifiers, Keyword.get(hit.opts, :skill_id))
    Mechanics.physical_attack().add_post_defense_atk(damage, status_atk)
  end

  defp classic_player_cards(damage, hit, attack_path, true) do
    cards = attacker_cards(hit.attacker, hit.defender, hit.opts, attack_path, hit.modifiers)
    PhysicalAttack.attacker_cardfix(damage + classic_late_atk(hit), cards)
  end

  defp classic_player_cards(damage, _hit, _attack_path, false), do: damage

  # A player whose replaced-base hit takes its refine and masteries after DEF and
  # its attack cards after the attribute step.
  defp staged_player?(attacker),
    do:
      attacker.unit_type == :player and
        Mechanics.physical_attack().player_recipe() == :hand_stages

  defp post_defense_atk(modifiers, skill_id) do
    if skill_id in Map.get(modifiers, :post_defense_atk_excludes, []),
      do: 0,
      else: Map.get(modifiers, :post_defense_atk, 0)
  end

  defp scalar_critical(damage, hit, true) do
    Mechanics.physical_attack().critical_tail(
      damage,
      Map.get(hit.attacker.combat_stats, :crate, 0),
      crit_def_rate(hit.defender)
    )
  end

  defp scalar_critical(damage, _hit, false), do: damage

  defp classic_scalar_critical_defense(base_atk, defender, opts, true) do
    if is_nil(Keyword.get(opts, :skill_id)),
      do:
        Mechanics.physical_attack().normal_attack_critical_defense(
          base_atk,
          crit_def_rate(defender)
        ),
      else: base_atk
  end

  defp classic_scalar_critical_defense(base_atk, _defender, _opts, false), do: base_atk

  # Only a player target's equipment reduces criticals.
  defp crit_def_rate(%{unit_type: :player} = defender),
    do: EquipmentBonuses.crit_def_rate(defender)

  defp crit_def_rate(_defender), do: 0

  # The attack decides its critical before the hit roll and passes it as
  # `:force_crit`.
  defp critical_decision(opts), do: Keyword.get(opts, :force_crit, false)

  # Non-player basic attacks take no attribute step (`attack_attr_none`); renewal
  # players take one only in the Sacrifice group; other hits take their element,
  # and a classic player's hit may gain the Magnum Break share.
  defp scalar_element(damage, %{attacker: attacker, opts: opts} = hit) do
    player? = attacker.unit_type == :player
    element = hit_element(attacker, hit.modifiers, opts)

    cond do
      not player? and is_nil(Keyword.get(opts, :skill_id)) ->
        damage

      player? and Mechanics.physical_attack().player_recipe() == :components ->
        post_defense_element(damage, hit, element, element_after_defense?(opts))

      player? ->
        damage
        |> attribute_steps(hit, element, true)
        |> classic_after_element(hit, element, :right_hand)
        |> classic_edp(hit, fn -> scalar_watk_input(hit).left.() end)
        |> classic_watk(hit, scalar_watk_input(hit))
        |> max(0)

      true ->
        post_defense_element(damage, hit, element, true)
    end
  end

  # A replaced-base hit has no weapon parts of its own; the Magnum Break share
  # builds the player's normal-attack inputs when it needs them.
  defp scalar_watk_input(hit) do
    player_hit = %{
      attacker: hit.attacker,
      defender: hit.defender,
      opts: hit.opts,
      attack_path: :primary,
      defense_mode: :normal,
      critical: %{damage: 0, is_critical: Map.get(hit, :critical?, false)},
      modifiers: hit.modifiers
    }

    parts = player_parts(%{player_hit | opts: []}, hit.attacker, :primary)

    context = fn defense ->
      hand_context(player_hit, hit.attacker, :primary, parts, defense)
      |> normal_attack_context(hit.attacker, hit.defender)
    end

    %{
      left: fn -> classic_damage2(player_hit, nil, context.(%{})) end,
      base: fn -> classic_watk_base(player_hit, {parts, context.(hit.defense)}) end
    }
  end

  # The soft-only mode takes the target's status soft DEF off the base; no
  # attacker-dependent bonus joins it.
  defp base_soft_def(defender, :soft_only), do: elem(DamageInputs.status_defense(defender), 1)

  defp base_soft_def(_defender, _defense_mode), do: 0

  # The modifier pipeline yields a float; every defense path truncates it on the
  # way out, so the DEF-ignoring paths must too or a float reaches the HP pools.
  # Each path also returns the defense it prepared, whose single VIT draw the
  # classic Magnum Break share reuses.
  defp scalar_defense(damage, defender, attacker, mode)
       when mode in [:ignore, :soft_only] do
    defense =
      if Mechanics.physical_attack().ignored_def_draws_vit?(),
        do: player_defense_context(defender, attacker, :normal),
        else: %{}

    {:ok, damage, defense}
  end

  defp scalar_defense(damage, defender, attacker, mode) do
    {status_mode, formula} = scalar_defense_modes(mode)
    defense = defense_context(defender, attacker, status_mode, :apply_equipment_def_ignore)
    {:ok, defense_damage(damage, defense, formula), defense}
  end

  defp scalar_defense_modes(:ignore_status), do: {:ignore_status_def, :renewal}
  defp scalar_defense_modes(:simple), do: {:apply_status_def, :simple}
  defp scalar_defense_modes(:normal), do: {:apply_status_def, :renewal}

  defp calculate_player_pipeline_damage(attacker, defender, opts, attack_path, defense_mode) do
    hit = %{
      attacker: attacker,
      defender: defender,
      opts: opts,
      attack_path: attack_path,
      defense_mode: defense_mode,
      critical: %{damage: 0, is_critical: critical_decision(opts)},
      modifiers: attacker_status_modifiers(attacker)
    }

    case Mechanics.physical_attack().player_recipe() do
      :components ->
        hit
        |> Map.put(:elements, hand_elements(attacker, hit.modifiers, opts))
        |> renewal_player_damage()

      :hand_stages ->
        classic_player_damage(hit)
    end
  end

  defp player_parts(hit, attacker, attack_path) do
    parts =
      DamageInputs.player_attack_parts(
        attacker,
        hit.opts,
        attack_path,
        hit.critical.is_critical and Keyword.get(hit.opts, :critical_max_weapon, true)
      )

    cond do
      parts.source == :shield ->
        parts

      Mechanics.physical_attack().player_recipe() == :hand_stages ->
        classic_parts(parts, hit, attacker, attack_path)

      true ->
        %{parts | mastery_atk: renewal_mastery_atk(hit, attacker, attack_path)}
    end
  end

  # A renewal hand's mastery ATK, only for a skill that stacks masteries: its
  # weapon masteries with the banes, Envenom, the skill's own mastery ATK
  # (`:mastery_atk_bonus`), Hilt Binding, its own Star Crumb, the spirit spheres
  # and the statuses counted as masteries.
  defp renewal_mastery_atk(hit, attacker, attack_path) do
    if AtkPercent.stacks_masteries?(Keyword.get(hit.opts, :skill_id), :all) do
      hand = if attack_path == :secondary, do: :left_hand, else: :right_hand

      hand_mastery_atk(attacker, hit.defender, attack_path) + renewal_envenom_atk(hit.opts) +
        Keyword.get(hit.opts, :mastery_atk_bonus, 0) +
        hilt_binding_atk(attacker, hit.opts) + star_atk(attacker, hand) +
        spirit_sphere_atk(attacker, hit.opts) + Map.get(hit.modifiers, :mastery_atk, 0)
    else
      0
    end
  end

  # A classic hand's post-defense bonuses: its refine bonus and its own weapon
  # masteries with the banes, each only for a skill that stacks it.
  defp classic_parts(parts, hit, attacker, attack_path) do
    skill_id = Keyword.get(hit.opts, :skill_id)

    %{
      parts
      | mastery_atk:
          if(AtkPercent.stacks_masteries?(skill_id, :all),
            do: hand_mastery_atk(attacker, hit.defender, attack_path),
            else: 0
          ),
        refine_atk:
          if(AtkPercent.stacks_masteries?(skill_id, :refine), do: parts.refine_atk, else: 0)
    }
  end

  defp hand_context(hit, attacker, attack_path, parts, defense \\ nil) do
    player_damage_context(
      attacker,
      hit.defender,
      hit.opts,
      attack_path,
      {hit.defense_mode,
       defense || player_defense_context(hit.defender, attacker, hit.defense_mode)},
      parts,
      hit.critical
    )
  end

  # Classic runs one attribute step on each hand's post-defense damage. A
  # dual-wield normal attack calculates its left hand here too, after the right
  # hand's step and before the Magnum Break share, and hands the result to the
  # second hand's call.
  defp classic_player_damage(%{attack_path: :secondary} = hit) do
    {staged, context} =
      case Keyword.fetch(hit.opts, :left_components) do
        {:ok, staged} ->
          {staged, hand_context(hit, hit.attacker, :secondary, %{source: :weapon}, %{})}

        :error ->
          hand = classic_hand(hit, hit.attacker, :secondary)
          reduce? = hand.skilled != 0
          hand = prepare_classic_defense(hand, hit, reduce?)
          {max(classic_hand_stage(hand, hit, reduce?), 0), hand.context}
      end

    damage = PreRenewalAttack.post_element(staged + classic_late_atk(hit), context)
    {:ok, %{hit.critical | damage: damage}}
  end

  defp classic_player_damage(hit) do
    right_hand = classic_hand(hit, hit.attacker, hit.attack_path)
    left_hand = classic_left_hand(hit)
    reduce? = right_hand.skilled + if(left_hand, do: left_hand.skilled, else: 0) != 0
    right_hand = prepare_classic_defense(right_hand, hit, reduce?)
    %{context: context, parts: parts} = right_hand
    right = classic_hand_stage(right_hand, hit, reduce?)
    left = classic_left_stage(left_hand, hit, context.defense, reduce?)

    watk_input = %{
      left: fn -> classic_damage2(hit, left, context) end,
      base: fn -> classic_watk_base(hit, normal_attack_inputs(hit, parts, context)) end
    }

    damage =
      right
      |> classic_edp(hit, watk_input.left)
      |> classic_watk(hit, watk_input)
      |> max(0)
      |> Kernel.+(classic_late_atk(hit))
      |> PreRenewalAttack.post_element(context)

    result = %{hit.critical | damage: damage}

    {:ok,
     if(is_integer(left) and dual_wield?(hit.attacker),
       do: Map.put(result, :left_components, max(left, 0)),
       else: result
     )}
  end

  # One classic hand up to its attribute steps and the bonuses that follow them,
  # before the 0 cap.
  defp classic_hand(hit, attacker, path) do
    parts = player_parts(hit, attacker, path)
    early = parts.source == :shield or hit.defense_mode == :soft_only
    context = hand_context(hit, attacker, path, parts, if(early, do: nil, else: %{}))

    {base_parts, base_context} =
      classic_stave_base(parts, context, Keyword.get(hit.opts, :stave_matk))

    %{
      attacker: attacker,
      parts: parts,
      context: context,
      skilled: PreRenewalAttack.before_defense(base_parts, base_context)
    }
  end

  defp prepare_classic_defense(%{parts: %{source: :shield}} = hand, _hit, _reduce?), do: hand
  defp prepare_classic_defense(hand, _hit, false), do: hand

  defp prepare_classic_defense(hand, hit, true) do
    mode = if hit.defense_mode == :soft_only, do: :normal, else: hit.defense_mode

    put_in(
      hand.context.defense,
      player_defense_context(hit.defender, hand.attacker, mode)
    )
  end

  defp classic_hand_stage(hand, hit, reduce?) do
    element = hit_element(hand.attacker, hit.modifiers, hit.opts)

    hand.skilled
    |> PreRenewalAttack.after_defense(hand.parts, hand.context, reduce?)
    |> attribute_steps(hit, element, true)
    |> classic_after_element(hit, element, hand.parts.hand)
  end

  # Classic adds a player's Star Crumb and spirit sphere ATK after the attribute
  # step, even to a hit the step nullified, then Envenom's flat ATK, which takes
  # the element once more together with them, and the skill's own post-element
  # ATK. Renewal has none of these here.
  defp classic_after_element(damage, hit, element, hand) do
    skill_id = Keyword.get(hit.opts, :skill_id)

    damage
    |> Kernel.+(
      if AtkPercent.stacks_masteries?(skill_id, :star),
        do: star_atk(hit.attacker, hand),
        else: 0
    )
    |> Kernel.+(
      if AtkPercent.stacks_masteries?(skill_id, :all), do: player_sphere_atk(hit), else: 0
    )
    |> classic_envenom(element, hit)
    |> classic_post_element_atk(hit)
  end

  defp star_atk(%{unit_type: :player} = attacker, :left_hand),
    do: Map.get(physical_snapshot(attacker), :left_star_atk, 0)

  defp star_atk(%{unit_type: :player} = attacker, _hand), do: classic_star_atk(attacker)
  defp star_atk(_attacker, _hand), do: 0

  defp player_sphere_atk(%{attacker: %{unit_type: :player} = attacker, opts: opts}),
    do: spirit_sphere_atk(attacker, opts)

  defp player_sphere_atk(_hit), do: 0

  # Weapon Research and Hilt Binding join every classic player weapon hit after
  # the 0 cap, before the attacker's cards.
  # A skill's own flat term (`:late_atk_bonus`, Ground Drift's 50 per level, the
  # stance kicks' unarmed Running ATK) joins at the same step.
  defp classic_late_atk(%{attacker: %{unit_type: :player} = attacker, opts: opts}),
    do:
      Map.get(physical_snapshot(attacker), :weapon_research_atk, 0) +
        hilt_binding_atk(attacker, opts) + Keyword.get(opts, :late_atk_bonus, 0)

  defp classic_late_atk(_hit), do: 0

  # A classic normal attack's left hand reaches the attribute step too: a
  # dual-wield left weapon, or a katar's empty left hand (no weapon ATK). Skills
  # never use it.
  defp classic_left_hand(hit) do
    with nil <- Keyword.get(hit.opts, :skill_id),
         %{} = attacker <- left_hand_attacker(hit.attacker) do
      classic_hand(hit, select_weapon_hand(attacker, :secondary), :secondary)
    else
      _no_left_hand -> nil
    end
  end

  # The attacker with a left hand where a normal attack has one: its own left
  # weapon, or a katar's empty left hand (no weapon ATK, neutral). `nil` without.
  defp left_hand_attacker(attacker) do
    cond do
      dual_wield?(attacker) -> attacker
      katar?(attacker) -> %{attacker | left_hand: empty_left_hand(attacker)}
      true -> nil
    end
  end

  defp classic_left_stage(nil, _hit, _defense, _reduce?), do: nil

  defp classic_left_stage(hand, hit, defense, reduce?),
    do: classic_hand_stage(put_in(hand.context.defense, defense), hit, reduce?)

  # Renewal's weapon element property rate, unless the skill ignores it.
  defp watk_element_rate(modifiers, skill_id) do
    if Catalog.flag?(skill_id, :ignore_weapon_element_rate),
      do: 0,
      else: Map.get(modifiers, :watk_element_rate, 0)
  end

  # Advanced Katar Mastery's percent for a player wielding a katar.
  defp katar_atk_rate(%{unit_type: :player} = attacker) do
    if katar?(attacker), do: AscKatar.damage_rate(attacker.advanced_katar_level), else: 0
  end

  defp katar_atk_rate(_attacker), do: 0

  defp katar?(%{right_hand: %WeaponHand{subtype: :katar}}), do: true
  defp katar?(_attacker), do: false

  defp empty_left_hand(%{right_hand: %WeaponHand{} = katar}) do
    %{
      katar
      | element: :neutral,
        base_atk: 0,
        bonus_atk: 0,
        refine_atk: 0,
        overrefine_band: 0,
        slot: :left_hand
    }
  end

  # The left hand's damage where classic Magnum Break checks it: on a normal
  # attack the left hand's own attribute-stage damage, on a skill the left hand's
  # untouched normal-attack base; 0 for an attacker that has no left hand.
  defp classic_damage2(_hit, left, _context) when is_integer(left), do: left

  defp classic_damage2(hit, nil, context) do
    with false <- is_nil(Keyword.get(hit.opts, :skill_id)),
         %{} = attacker <- left_hand_attacker(hit.attacker) do
      left_normal_base(hit, attacker, context)
    else
      _no_left_hand -> 0
    end
  end

  defp left_normal_base(hit, attacker, context) do
    secondary = select_weapon_hand(attacker, :secondary)
    parts = player_parts(%{hit | opts: []}, secondary, :secondary)
    PreRenewalAttack.normal_base(parts, normal_attack_context(context, secondary, hit.defender))
  end

  # A normal attack's context: no skill size override, no skill exemption from
  # the non-critical equipment rate, and the ATK percent a normal attack takes.
  defp normal_attack_context(context, attacker, defender) do
    %{
      context
      | size_rate: trunc(apply_size_modifier(100, attacker, defender, [])),
        ignore_noncrit_atk_bonus: false,
        atk_rate: AtkPercent.delta(:player, nil, attacker_status_modifiers(attacker))
    }
  end

  # The ATK percent's points over 100, none for a skill that ignores it.
  defp atk_percent_delta(unit_type, skill_id, modifiers) do
    if Catalog.flag?(skill_id, :ignore_atk_percent),
      do: 0,
      else: AtkPercent.delta(unit_type, skill_id, modifiers)
  end

  # The status adds to the skill ratio (Over Thrust, Frenzy), unless the skill
  # ignores them.
  defp status_skill_ratio(modifiers, skill_id) do
    if Catalog.flag?(skill_id, :ignore_status_skill_ratio),
      do: 0,
      else: Map.get(modifiers, :skill_ratio, 0)
  end

  defp classic_edp(damage, hit, left \\ fn -> 0 end) do
    with false <- Keyword.get(hit.opts, :ignore_element, false),
         false <- ignore_atk_card?(Keyword.get(hit.opts, :skill_id)),
         %{val3: rate} <- held_edp(hit.attacker),
         true <- damage > 0 or left.() > 0 do
      damage + div(damage * rate, 100)
    else
      _ineligible -> damage
    end
  end

  defp held_edp(attacker),
    do: StatusStorage.get_status(attacker.unit_type, attacker.unit_id, :sc_edp)

  # Renewal Magical Bullet, rolled once per context, so once per hit and hand.
  defp magical_bullet_atk(attacker, defender) do
    if StatusStorage.has_status?(attacker.unit_type, attacker.unit_id, :sc_magicalbullet),
      do: DamageInputs.magical_bullet_atk(attacker.combat_stats, defender.combat_stats),
      else: 0
  end

  # Classic Magnum Break (SC_WATK_ELEMENT): a player's hit, unless it ignores
  # elements or attack cards, gains `val2` percent of its normal-attack base taken
  # as the status element, plus the right weapon's Star Crumb bonus and the
  # spirit sphere bonus, when either hand still has positive damage after the
  # attribute step.
  defp classic_watk(damage, hit, input) do
    with {element, percent} <- classic_watk_status(hit),
         true <- damage > 0 or input.left.() > 0 do
      base =
        element_step(input.base.(), element, hit, allow_negative: true) +
          classic_star_atk(hit.attacker) + spirit_sphere_atk(hit.attacker, hit.opts)

      damage + div(base * percent, 100)
    else
      _no_share -> damage
    end
  end

  defp classic_watk_status(%{attacker: %{unit_type: :player}} = hit) do
    if not Keyword.get(hit.opts, :ignore_element, false) and
         not ignore_atk_card?(Keyword.get(hit.opts, :skill_id)) do
      Enum.find_value(hit.modifiers, fn
        {{:pseudo_element_atk, element}, percent} when is_integer(percent) -> {element, percent}
        _modifier -> nil
      end)
    end
  end

  defp classic_watk_status(_hit), do: nil

  defp ignore_atk_card?(skill_id), do: Catalog.flag?(skill_id, :ignore_atk_card)

  # The normal attack behind the Magnum Break share: a normal attack is its own,
  # a skill rolls a fresh one (critical when the skill hit is).
  defp normal_attack_inputs(hit, parts, context) do
    if is_nil(Keyword.get(hit.opts, :skill_id)) do
      {parts, context}
    else
      {player_parts(%{hit | opts: []}, hit.attacker, :primary),
       normal_attack_context(context, hit.attacker, hit.defender)}
    end
  end

  defp classic_watk_base(_hit, {parts, %{defense: defense} = context})
       when map_size(defense) == 0 do
    parts |> PreRenewalAttack.normal_base(context) |> PhysicalAttack.status_damage(context)
  end

  defp classic_watk_base(hit, {parts, context}) do
    PreRenewalAttack.magnum_break_base(PreRenewalAttack.normal_base(parts, context), context, %{
      refine_atk: parts.refine_atk,
      mastery_atk: hand_mastery_atk(hit.attacker, hit.defender)
    })
  end

  # Hilt Binding's ATK, unless the skill ignores it.
  defp hilt_binding_atk(attacker, opts) do
    if Catalog.flag?(Keyword.get(opts, :skill_id), :ignore_hilt_binding),
      do: 0,
      else: Map.get(physical_snapshot(attacker), :hilt_binding_atk, 0)
  end

  # Add the hand's weapon masteries (the left hand's for its own weapon type) plus the banes.
  defp hand_mastery_atk(attacker, defender, attack_path \\ :primary) do
    key = if attack_path == :secondary, do: :left_weapon_mastery_atk, else: :weapon_mastery_atk

    Map.get(physical_snapshot(attacker), key, 0) +
      demon_bane_bonus(attacker, defender) + beast_bane_bonus(attacker, defender)
  end

  defp classic_star_atk(attacker),
    do: Map.get(physical_snapshot(attacker), :star_atk, 0)

  defp physical_snapshot(attacker), do: Map.get(attacker.combat_stats, :physical_attack) || %{}

  # Three per spirit sphere: by default the spheres held, or the count the skill
  # passes for its own sphere use.
  defp spirit_sphere_atk(attacker, opts),
    do: 3 * Keyword.get(opts, :spirit_spheres, Map.get(attacker, :spirit_spheres, 0))

  # Classic Stave Crasher's base is the MATK roll in place of the weapon roll,
  # sized like it; base ATK and overrefine do not apply to it, the status weapon
  # ATK lives in the weapon roll it replaces, and the ATK percent still scales
  # the skill-scaled damage as it does every weapon attack.
  defp classic_stave_base(parts, context, nil), do: {parts, context}

  defp classic_stave_base(parts, context, matk) do
    {%{parts | weapon_atk: matk, status_atk: 0, flat_atk: 0, overrefine_atk: 0},
     %{context | flat_bonus: 0}}
  end

  # Renewal attributes each component of both hands before the ratio and defense,
  # in the reference call order; the second hand of a dual-wield attack reuses
  # the components its first hand's call already adjusted.
  defp renewal_player_damage(%{attack_path: :secondary} = hit) do
    parts = player_parts(hit, hit.attacker, :secondary)
    context = hand_context(hit, hit.attacker, :secondary, parts)

    components =
      case Keyword.fetch(hit.opts, :left_components) do
        {:ok, adjusted} ->
          adjusted

        :error ->
          [left] =
            component_elements(
              [RenewalAttack.prepare_components(parts, context)],
              [elem(hit.elements, 1)],
              hit
            )

          left
      end

    {:ok, %{hit.critical | damage: renewal_hand_damage(components, context, hit)}}
  end

  defp renewal_player_damage(hit) do
    parts = player_parts(hit, hit.attacker, hit.attack_path)
    context = hand_context(hit, hit.attacker, hit.attack_path, parts)
    {right_element, left_element} = hit.elements
    right = RenewalAttack.prepare_components(parts, context)
    left = left_components(hit, right)

    [right, left] = component_elements([right, left], [right_element, left_element], hit)

    damage = renewal_hand_damage(right, context, hit) + renewal_late_atk(hit.attacker, hit.opts)
    result = %{hit.critical | damage: damage}

    {:ok,
     if(dual_wield?(hit.attacker), do: Map.put(result, :left_components, left), else: result)}
  end

  # The left hand's components exist on every renewal attack. Without a second
  # weapon its weapon ATK is 0 but its equipment ATK equals the right hand's
  # (equipAtk2 takes the same equipment ATK), and its attribute steps still run.
  defp left_components(hit, right) do
    if dual_wield?(hit.attacker) do
      secondary = select_weapon_hand(hit.attacker, :secondary)
      parts = player_parts(hit, secondary, :secondary)
      RenewalAttack.prepare_components(parts, hand_context(hit, secondary, :secondary, parts))
    else
      %{right | weapon_atk: 0, hand: :left_hand}
    end
  end

  defp dual_wield?(%{right_hand: %WeaponHand{}, left_hand: %WeaponHand{}}), do: true
  defp dual_wield?(_attacker), do: false

  defp renewal_hand_damage(components, context, hit) do
    element =
      if components.hand == :left_hand, do: elem(hit.elements, 1), else: elem(hit.elements, 0)

    components
    |> RenewalAttack.after_component_elements(context)
    |> RenewalAttack.calculate_components(context)
    |> post_defense_element(hit, element, element_after_defense?(hit.opts))
    |> RenewalAttack.finish_attack(context)
  end

  # Apply elements to status ATK, the pseudo-element weapon share, weapon ATK,
  # then equipment ATK, each step over all hands in turn.
  # Right-hand weapon status ATK doubles after its step.
  defp component_elements(hands, elements, hit) do
    step = &element_step(&1, &2, hit)

    hands
    |> Enum.map(&%{&1 | status_atk: step.(&1.status_atk, status_atk_element(&1, hit))})
    |> pseudo_element_shares(hit)
    |> Enum.zip(elements)
    |> Enum.map(fn {hand, element} -> %{hand | weapon_atk: step.(hand.weapon_atk, element)} end)
    |> Enum.zip(elements)
    |> Enum.map(fn {hand, element} -> %{hand | flat_atk: step.(hand.flat_atk, element)} end)
    |> Enum.map(&double_right_status/1)
  end

  # Status ATK is neutral, unless Mild Wind gives it the hand's weapon element
  # with its endow, whatever element the skill itself has.
  defp status_atk_element(hand, %{attacker: attacker, modifiers: modifiers}) do
    cond do
      not Map.get(modifiers, :status_atk_weapon_element, false) ->
        :neutral

      hand.hand == :left_hand ->
        DamageShared.endow_element(modifiers) || left_weapon_element(attacker)

      true ->
        attack_element(attacker, modifiers)
    end
  end

  defp double_right_status(%{hand: :right_hand, source: :weapon} = hand),
    do: %{hand | status_atk: hand.status_atk * 2}

  defp double_right_status(hand), do: hand

  # Renewal Magnum Break (SC_SUB_WEAPONPROPERTY): a share of each hand's weapon ATK
  # takes the status element first and joins the weapon ATK before its own step.
  defp pseudo_element_shares(hands, hit) do
    Enum.reduce(hit.modifiers, hands, fn
      {{:pseudo_element_atk, element}, percent}, hands when is_integer(percent) and percent > 0 ->
        shares = Enum.map(hands, &div(&1.weapon_atk * percent, 100))
        adjusted = Enum.map(shares, &element_step(&1, element, hit))

        hands
        |> Enum.zip(adjusted)
        |> Enum.map(fn {hand, share} -> %{hand | weapon_atk: hand.weapon_atk + share} end)

      _modifier, hands ->
        hands
    end)
  end

  defp element_step(damage, element, hit, opts \\ []) do
    DamageShared.apply_element_step(
      damage,
      element,
      hit.attacker,
      hit.defender,
      Keyword.put(opts, :attacker_modifiers, hit.modifiers)
    )
  end

  # After defense, apply the attribute steps, then the classic post-element bonuses,
  # then clamp damage to at least 0 (`attribute_recover: no`).
  defp post_defense_element(damage, hit, element, primary?) do
    damage = attribute_steps(damage, hit, element, primary?)

    if Mechanics.physical_attack().post_element_bonuses?(),
      do:
        damage
        |> classic_after_element(hit, element, :right_hand)
        |> classic_edp(hit)
        |> max(0),
      else: max(damage, 0)
  end

  # `primary?` says whether the hit's own element applies in the post-defense
  # attribute steps (classic and non-player hits, and the Sacrifice group).
  # The forced-neutral skills then take a neutral step. A hit that ignores
  # elements or has no damage left takes none.
  defp attribute_steps(damage, hit, element, primary?) do
    if Keyword.get(hit.opts, :ignore_element, false) or damage <= 0 do
      damage
    else
      damage =
        if primary?, do: element_step(damage, element, hit, allow_negative: true), else: damage

      if Catalog.flag?(Keyword.get(hit.opts, :skill_id), :forced_neutral),
        do: element_step(damage, :neutral, hit, allow_negative: true),
        else: damage
    end
  end

  defp element_after_defense?(opts),
    do: Catalog.flag?(Keyword.get(opts, :skill_id), :element_after_defense)

  # Renewal Envenom's flat ATK is player mastery ATK; classic adds it
  # after the attribute step and takes the element again.
  defp renewal_envenom_atk(opts), do: Keyword.get(opts, :envenom_atk, 0)

  defp classic_envenom(damage, element, hit) do
    case Keyword.get(hit.opts, :envenom_atk, 0) do
      atk when atk > 0 ->
        element_step(damage + atk, element, hit, allow_negative: true)

      _other ->
        damage
    end
  end

  # A skill's own flat ATK after the attribute step (`:post_element_atk`, Throw
  # Shuriken and Throw Kunai): added to the running damage, which then takes one
  # more step in the given element, even with nothing added or no damage yet.
  defp classic_post_element_atk(damage, hit) do
    case Keyword.get(hit.opts, :post_element_atk) do
      {atk, element} -> element_step(damage + atk, element, hit, allow_negative: true)
      nil -> damage
    end
  end

  # A skill element applies to both hands; otherwise
  # each hand takes its weapon element and an endow overrides both.
  defp hand_elements(attacker, modifiers, opts) do
    case Keyword.get(opts, :element) do
      nil ->
        endow = DamageShared.endow_element(modifiers)

        {resolve_attack_element(attacker, modifiers, opts),
         endow || left_weapon_element(attacker)}

      forced ->
        {forced, forced}
    end
  end

  defp left_weapon_element(%{left_hand: %WeaponHand{element: element}}) when not is_nil(element),
    do: element

  defp left_weapon_element(_attacker), do: :neutral

  defp hit_element(attacker, modifiers, opts),
    do: Keyword.get(opts, :element) || resolve_attack_element(attacker, modifiers, opts)

  defp attacker_status_modifiers(attacker) do
    {unit_type, unit_id} = get_unit_type_and_id(attacker)
    ModifierCalculator.get_battle_modifiers(unit_type, unit_id)
  end

  defp player_damage_context(
         attacker,
         defender,
         opts,
         attack_path,
         {defense_mode, defense},
         parts,
         critical
       ) do
    {attacker_type, attacker_id} = get_unit_type_and_id(attacker)
    attacker_modifiers = ModifierCalculator.get_battle_modifiers(attacker_type, attacker_id)
    element = hit_element(attacker, attacker_modifiers, opts)
    skill_id = Keyword.get(opts, :skill_id)

    elements =
      if attack_path == :secondary,
        do: Enum.uniq([right_attack_element(attacker, attacker_modifiers, opts), element]),
        else: [element]

    opts
    |> Keyword.get(:skill_ratio, 100)
    |> context_ratio(
      status_skill_ratio(attacker_modifiers, skill_id),
      atk_percent_delta(attacker_type, skill_id, attacker_modifiers)
    )
    |> Map.merge(%{
      size_rate:
        if(parts.source == :shield,
          do: 100,
          else: trunc(apply_size_modifier(100, attacker, defender, opts))
        ),
      attacker_cards: attacker_cards(attacker, defender, opts, attack_path, attacker_modifiers),
      defender_cards:
        if(attack_path == :ignore_target_cards,
          do: nil,
          else: defender_cards(defender, attacker, opts, elements)
        ),
      defense: defense,
      defense_mode: hand_defense_mode(defense_mode, attacker, defender, attack_path, skill_id),
      skill_id: skill_id,
      base_atk_rate: Keyword.get(opts, :base_atk_rate, 100),
      bonus_atk: Keyword.get(opts, :bonus_atk, 0),
      splash_divisor: Keyword.get(opts, :splash_divisor, 1),
      status_damage_rate: Keyword.get(opts, :status_damage_rate, 0),
      post_defense_rate: Keyword.get(opts, :post_defense_rate, 0),
      post_defense_atk: post_defense_atk(attacker_modifiers, skill_id),
      skill_atk_rate: EquipmentBonuses.skill_atk_rate(attacker, skill_id),
      skill_taken_rate: EquipmentBonuses.sub_skill_rate(defender, skill_id),
      flat_bonus:
        Map.get(attacker_modifiers, :damage_bonus, 0) + Map.get(attacker_modifiers, :atk_bonus, 0),
      post_card_equip_atk: Map.get(attacker_modifiers, :post_card_equip_atk, 0),
      damage_multiplier: Map.get(attacker_modifiers, :damage_multiplier, 0),
      equipment_atk_rate: EquipmentBonuses.percent_atk_rate(attacker, attacker_modifiers),
      katar_atk_rate: katar_atk_rate(attacker),
      watk_element_rate: watk_element_rate(attacker_modifiers, skill_id),
      edp_level:
        case held_edp(attacker) do
          %{val1: level} -> level
          nil -> 0
        end,
      stave_matk: Keyword.get(opts, :stave_matk, 0),
      post_card_weapon_atk: magical_bullet_atk(attacker, defender),
      patk: Map.get(attacker.combat_stats, :patk, 0),
      res: Map.get(defender.combat_stats, :res, 0),
      critical?: critical.is_critical,
      crate: Map.get(attacker.combat_stats, :crate, 0),
      crit_def_rate: crit_def_rate(defender),
      crit_atk_rate:
        Map.get(attacker.equip_modifiers, :crit_atk_rate, 0) +
          Map.get(attacker_modifiers, :crit_atk_rate, 0),
      non_crit_atk_rate: EquipmentBonuses.non_crit_atk_rate(attacker),
      ignore_noncrit_atk_bonus: Catalog.flag?(skill_id, :ignore_noncrit_atk_bonus),
      anger_rate: Anger.rate(attacker, defender),
      kihop_rate:
        if(Catalog.flag?(skill_id, :ignore_kihop),
          do: 0,
          else: Mechanics.physical_attack().kihop_rate(attacker)
        )
    })
    |> Map.merge(range_rates(attacker, opts))
  end

  # The equipment short- or long-attack rate the hit's range selects.
  defp range_rates(attacker, opts) do
    if ranged_hit?(attacker, opts),
      do: %{
        short_atk_rate: 0,
        long_atk_rate: Map.get(attacker.equip_modifiers, :long_atk_rate, 0)
      },
      else: %{
        short_atk_rate: Map.get(attacker.equip_modifiers, :short_atk_rate, 0),
        long_atk_rate: 0
      }
  end

  # The attacker's cards for one hand of a physical hit: none for a non-player or
  # a hit that ignores them (IgnoreAtkCard), the left hand's own per-monster
  # bonus for a left-hand hit, both hands' bonuses for the right hand. Classic
  # adds the hit's range rate to the product.
  defp attacker_cards(%{unit_type: :player} = attacker, defender, opts, attack_path, modifiers) do
    skill_id = Keyword.get(opts, :skill_id)

    if attack_path == :ignore_attacker_cards or ignore_atk_card?(skill_id) do
      []
    else
      hand = if attack_path == :secondary, do: :left_hand, else: :right_hand

      EquipmentBonuses.physical_attack_cardfix(
        attacker,
        defender,
        hand,
        Map.merge(
          %{
            arrow?: DamageInputs.arrow_attack?(attacker, skill_id),
            ranged?: ranged_hit?(attacker, opts),
            attacker_modifiers: modifiers
          },
          Mechanics.physical_attack().attacker_card_rates(katar_atk_rate(attacker))
        )
      )
    end
  end

  defp attacker_cards(_attacker, _defender, _opts, _attack_path, _modifiers), do: []

  # The target's cards against a physical hit, only for a player target:
  # `weapon` with the element resists of `elements` (the right hand's attack
  # element, then a left-hand hit's own when it differs), `status` without them.
  defp defender_cards(%{unit_type: :player} = defender, attacker, opts, elements) do
    {unit_type, unit_id} = get_unit_type_and_id(defender)
    ranged? = ranged_hit?(attacker, opts)

    cards = %{
      elements: elements,
      ignore_element?: false,
      status_modifiers: ModifierCalculator.get_battle_modifiers(unit_type, unit_id),
      attack_flag:
        BattleFlags.build(
          :weapon,
          if(ranged?, do: :long, else: :short),
          not is_nil(Keyword.get(opts, :skill_id))
        ),
      ranged?: ranged?
    }

    %{
      weapon: EquipmentBonuses.physical_defense_cardfix(defender, attacker, cards),
      status:
        EquipmentBonuses.physical_defense_cardfix(defender, attacker, %{
          cards
          | ignore_element?: true
        })
    }
  end

  defp defender_cards(_defender, _attacker, _opts, _elements), do: nil

  # The right hand's attack element for a left-hand hit's target cards: the
  # skill's element, an endow, or the right weapon's own.
  defp right_attack_element(attacker, modifiers, opts) do
    Keyword.get(opts, :element) || DamageShared.endow_element(modifiers) ||
      arrow_element(attacker, opts) || right_weapon_element(attacker)
  end

  defp right_weapon_element(%{right_hand: %WeaponHand{element: element}})
       when not is_nil(element),
       do: element

  defp right_weapon_element(_attacker), do: :neutral

  # Explicit skill defense rules take precedence over equipment.
  defp hand_defense_mode(mode, _attacker, _defender, _path, _skill_id)
       when mode in [:simple, :ignore, :soft_only],
       do: mode

  defp hand_defense_mode(mode, attacker, defender, attack_path, skill_id) do
    hand = attack_hand(attacker, attack_path, skill_id)

    ignore? =
      (attacker.unit_type == :player and Fusion.active?(attacker.unit_id)) or
        EquipmentBonuses.hand_ignores_def?(attacker, defender, hand, skill_id)

    piercing = hand_piercing(attacker, defender, hand, skill_id)

    cond do
      ignore? and not is_nil(piercing) -> {:pierce, :ignored}
      ignore? -> :ignore
      piercing -> {:pierce, piercing}
      true -> mode
    end
  end

  defp hand_piercing(attacker, defender, hand, skill_id) do
    case skill_id && Catalog.by_id(skill_id) do
      {:ok, %{def_piercing: :innate}} ->
        :innate

      {:ok, %{def_piercing: :never}} ->
        nil

      _ ->
        if EquipmentBonuses.hand_pierces_def?(attacker, defender, hand, skill_id), do: :equipment
    end
  end

  # The hand dealing this calculation: the left hand on the second hand's call
  # or for a left weapon's normal attack alone, otherwise the right hand (every
  # skill uses the right hand).
  defp attack_hand(_attacker, :secondary, _skill_id), do: :left_hand

  defp attack_hand(%{right_hand: nil, left_hand: %WeaponHand{}}, _path, nil),
    do: :left_hand

  defp attack_hand(_attacker, _path, _skill_id), do: :right_hand

  defp player_defense_context(defender, attacker, :soft_only) do
    {hard, soft} = DamageInputs.status_defense(defender)

    %{
      hard_def: hard,
      soft_def: soft,
      attacker_level: attacker_level(attacker),
      ignore_soft_def?: false
    }
  end

  defp player_defense_context(defender, attacker, defense_mode) do
    status_mode =
      if defense_mode == :ignore_status, do: :ignore_status_def, else: :apply_status_def

    defense_context(defender, attacker, status_mode, :apply_equipment_def_ignore)
  end

  # The hit's prepared defense: status DEF, equipment ignore and the VIT draw.
  defp defense_context(defender, attacker, status_def_mode, def_ignore_mode) do
    {hard, soft} =
      DamageInputs.physical_defense(defender, attacker, status_def_mode, def_ignore_mode)

    %{
      hard_def: hard,
      soft_def: soft,
      attacker_level: attacker_level(attacker),
      ignore_soft_def?: status_def_mode == :ignore_status_def
    }
  end

  defp defense_damage(total_atk, defense, :renewal),
    do: trunc(Mechanics.defense().apply_def(total_atk, defense))

  defp defense_damage(total_atk, %{hard_def: hard, soft_def: soft}, :simple) do
    hard = if hard == -400, do: -399, else: hard
    trunc(total_atk - (hard + soft))
  end

  defp infinite_defense_hit?(attacker, defender, opts) do
    range = if ranged_hit?(attacker, opts), do: :long, else: :short
    flag = BattleFlags.build(:weapon, range, Keyword.has_key?(opts, :skill_id))
    Combatant.infinite_defense?(defender, flag)
  end

  # A landed weapon hit on an infinite-defense target skips the whole recipe:
  # each hand deals 1. Only the Emperium's right hand takes the attribute step;
  # its left hand would only when the right dealt nothing before that step.
  defp plant_contact(_attacker, defender, opts, :secondary),
    do:
      {:ok, %{damage: 1, is_critical: critical_decision(opts), plant: plant_kind(defender, opts)}}

  defp plant_contact(attacker, defender, opts, _attack_path) do
    damage =
      if emperium?(defender) do
        modifiers = attacker_status_modifiers(attacker)

        DamageShared.apply_element_step(
          1,
          hit_element(attacker, modifiers, opts),
          attacker,
          defender,
          attacker_modifiers: modifiers
        )
      else
        1
      end

    {:ok,
     %{damage: damage, is_critical: critical_decision(opts), plant: plant_kind(defender, opts)}}
  end

  defp emperium?(defender), do: Map.get(defender, :monster_id) == @emperium_mob_id

  # Unsplit-plant skills keep their whole hit count against an infinite-defense
  # target the ruleset accepts.
  defp plant_kind(defender, opts) do
    cond do
      emperium?(defender) ->
        :emperium

      Catalog.flag?(Keyword.get(opts, :skill_id), :unsplit_on_plant) and
          Mechanics.physical_attack().unsplit_plant?(defender.combat_stats.def) ->
        :unsplit

      true ->
        :ordinary
    end
  end

  @doc """
  Normalizes a calculated hit over its `divisions` (see
  `DamageShared.normalize_damage_divisions/2`). An infinite-defense contact on
  the Emperium keeps its single damage; a `:unsplit` contact multiplies by the
  hit count even for a split skill.
  """
  @spec normalize_divisions(damage_result(), integer()) :: {damage_result(), non_neg_integer()}
  def normalize_divisions(%{plant: :emperium} = result, divisions),
    do: {result, abs(divisions)}

  def normalize_divisions(%{plant: :unsplit} = result, divisions),
    do: normalize_divisions(Map.delete(result, :plant), abs(divisions)) |> keep_plant(:unsplit)

  def normalize_divisions(result, divisions) do
    {damage, divisions} = DamageShared.normalize_damage_divisions(result.damage, divisions)
    {%{result | damage: damage}, divisions}
  end

  defp keep_plant({result, divisions}, plant), do: {Map.put(result, :plant, plant), divisions}

  # P.Atk (renewal 4th-job attacker stat): a percentage multiplier on base ATK
  # applied before the skill ratio.
  defp apply_patk_multiplier(base_atk, attacker) do
    patk = Map.get(attacker.combat_stats, :patk, 0)
    div(base_atk * (100 + patk), 100)
  end

  # Res (renewal 4th-job defender stat): a soft-capped reduction applied to
  # total ATK before the DEF formula.
  defp apply_res_reduction(total_atk, defender) do
    res = Map.get(defender.combat_stats, :res, 0)
    DamageShared.res_reduction(total_atk, res)
  end

  # Demon Bane (AL_DEMONBANE): flat ATK added before the defense formula when the
  # defender is undead/demon. Additive, unlike the multiplicative race modifier.
  defp demon_bane_bonus(attacker, defender) do
    RaceModifiers.demon_bane_atk(attacker, defender)
  end

  defp beast_bane_bonus(attacker, defender) do
    RaceModifiers.beast_bane_atk(attacker, defender.race)
  end

  @doc """
  Calculates base attack value based on unit type and stats.

  This function delegates to unit-specific base attack calculation logic
  while providing a unified interface.

  Player combatants carry a physical snapshot separating status, flat equipment
  and mastery ATK; only the selected hand supplies weapon variance. The aggregate
  display ATK is not an input to this calculation.
  """
  @spec calculate_base_attack(combatant()) :: {:ok, integer()} | {:error, atom()}
  def calculate_base_attack(attacker), do: calculate_base_attack(attacker, [])

  @doc """
  Calculates base attack with optional narrow base replacement.

  `:base_damage` must be a non-negative integer. When present it replaces only
  the unit-specific base attack roll; P.Atk, skill ratio, combat modifiers,
  RES/DEF, minimum damage, and critical processing remain in the normal damage
  pipeline.

  `:shield_base` replaces a player attacker's weapon ATK and mastery with the
  pre-computed shield contribution. Other unit types ignore it.
  """
  @spec calculate_base_attack(combatant(), keyword()) :: {:ok, integer()} | {:error, atom()}
  def calculate_base_attack(attacker, opts) do
    case Keyword.fetch(opts, :base_damage) do
      {:ok, damage} when is_integer(damage) and damage >= 0 -> {:ok, damage}
      {:ok, _invalid} -> {:error, :invalid_base_damage}
      :error -> calculate_unit_base_attack(attacker, opts)
    end
  end

  defp calculate_unit_base_attack(%{unit_type: :player} = attacker, opts) do
    parts =
      DamageInputs.player_attack_parts(
        attacker,
        opts,
        :primary,
        Keyword.get(opts, :force_crit, false)
      )

    {:ok, Mechanics.physical_attack().base_attack(parts)}
  end

  defp calculate_unit_base_attack(attacker, opts) do
    DamageInputs.non_player_base_attack(attacker,
      critical: Keyword.get(opts, :force_crit, false),
      skill_id: Keyword.get(opts, :skill_id)
    )
  end

  @doc """
  Applies the scalar recipe's modifier stages to `base_damage`, without DEF.

  In reference order: size, status ATK channels and, in classic, the equipment
  skill rates; then, in renewal, the equipment skill rates, the hit's
  post-defense attribute step (none for a non-player basic attack, the Sacrifice
  group only for a renewal player) and a player target's cards. The attribute
  step is an actual application: it can burn a web.

  `opts` accepts `:element` to force the attack element, `:skill_id` to scope the
  skill rates, and `:skip_status_atk` to leave status ATK channels unapplied.
  """
  @spec apply_modifier_pipeline(integer(), combatant(), combatant(), keyword()) ::
          {:ok, integer()}
  def apply_modifier_pipeline(base_damage, attacker, defender, opts \\ []) do
    modifiers = attacker_status_modifiers(attacker)

    hit = %{
      attacker: attacker,
      defender: defender,
      opts: opts,
      modifiers: modifiers,
      defense: nil
    }

    classic_player? = staged_player?(attacker)

    atk_percent =
      100 + atk_percent_delta(attacker.unit_type, Keyword.get(opts, :skill_id), modifiers)

    damage =
      base_damage
      |> apply_attack_modifiers(attacker, defender, opts, :primary, modifiers, atk_percent)
      |> renewal_skill_rates(hit)
      |> scalar_element(hit)
      |> classic_player_cards(hit, :primary, classic_player?)
      |> scalar_target_cards(hit, hit_element(attacker, modifiers, opts))

    {:ok, damage}
  end

  # The scalar recipe's pre-defense modifiers: size and the flat status channels,
  # then classic's equipment skill rates and the ATK percent after them, or a
  # renewal player's cards and range rate, which act on the whole scalar where
  # its components would take them. Element and the rest of the cards follow DEF.
  defp apply_attack_modifiers(
         base_damage,
         attacker,
         defender,
         opts,
         attack_path,
         modifiers,
         atk_percent
       ) do
    damage =
      base_damage
      |> apply_size_modifier(attacker, defender, opts)
      |> add_status_flats(modifiers, Keyword.get(opts, :skip_status_atk, false))
      |> trunc()

    cond do
      Mechanics.physical_attack().skill_rates_before_defense?() ->
        damage
        |> skill_rates(attacker, defender, opts)
        |> atk_percent_stage(atk_percent, modifiers)

      attacker.unit_type == :player ->
        damage
        |> atk_percent_stage(atk_percent, modifiers)
        |> PhysicalAttack.attacker_cardfix(
          attacker_cards(attacker, defender, opts, attack_path, modifiers)
        )
        |> PhysicalAttack.range_damage(range_rates(attacker, opts))

      true ->
        atk_percent_stage(damage, atk_percent, modifiers)
    end
  end

  # Status weapon ATK and status ATK live in the unit's base roll, which a
  # replaced base does not have; only the flat channels act here, and
  # `skip_status_atk` leaves even those out.
  defp add_status_flats(damage, _modifiers, true), do: damage

  defp add_status_flats(damage, modifiers, false),
    do: damage + Map.get(modifiers, :damage_bonus, 0) + Map.get(modifiers, :atk_bonus, 0)

  # The ATK percent as one truncating product, then the generic damage multiplier.
  defp atk_percent_stage(damage, atk_percent, modifiers) do
    damage
    |> Kernel.*(atk_percent)
    |> div(100)
    |> DamageShared.apply_damage_multiplier(modifiers)
    |> trunc()
  end

  # The equipment skill rates sit before DEF in classic and after the
  # post-defense stage, before the attribute step, in renewal.
  defp renewal_skill_rates(damage, hit) do
    if Mechanics.physical_attack().skill_rates_before_defense?(),
      do: damage,
      else: skill_rates(damage, hit.attacker, hit.defender, hit.opts)
  end

  defp skill_rates(damage, attacker, defender, opts) do
    skill_id = Keyword.get(opts, :skill_id)

    damage
    |> PhysicalAttack.add_rate(EquipmentBonuses.skill_atk_rate(attacker, skill_id))
    |> PhysicalAttack.add_rate(-EquipmentBonuses.sub_skill_rate(defender, skill_id))
  end

  # A player target's cards, after the attribute step.
  defp scalar_target_cards(damage, hit, element) do
    case defender_cards(hit.defender, hit.attacker, hit.opts, [element]) do
      nil -> damage
      %{weapon: cards} -> PhysicalAttack.defender_cardfix(damage, cards)
    end
  end

  @doc """
  Applies the Renewal defense reduction formula.

  Formula: Attack * (4000 + eDEF) / (4000 + eDEF*10) - sDEF

  Where:
  - eDEF = equipment/hard defense
  - sDEF = soft defense (VIT-based)
  """
  @spec apply_defense_formula(number(), combatant(), combatant() | nil) :: {:ok, integer()}
  def apply_defense_formula(total_atk, defender, attacker \\ nil) do
    {:ok, defended} = defended_damage(total_atk, defender, attacker)
    {:ok, DamageShared.clamp_min_one(defended)}
  end

  # DEF leaves the damage as it lands, at or below zero included; the
  # post-defense stage applies the minimum.
  defp defended_damage(total_atk, defender, attacker) do
    defense = defense_context(defender, attacker, :apply_status_def, :apply_equipment_def_ignore)
    final_damage = defense_damage(total_atk, defense, :renewal)

    Logger.debug(
      "Defense calculation: total_atk=#{trunc(total_atk)}, hard_def=#{defense.hard_def}, soft_def=#{defense.soft_def}, final_damage=#{final_damage}"
    )

    {:ok, final_damage}
  end

  defp attacker_level(nil), do: nil
  defp attacker_level(%{progression: %{base_level: base_level}}), do: base_level

  # Private helper functions

  defp select_weapon_hand(
         %Combatant{unit_type: :player, right_hand: right, left_hand: left} = attacker,
         attack_path
       )
       when not is_nil(right) or not is_nil(left) do
    selected = if attack_path == :secondary, do: left, else: right || left

    weapon =
      if attack_path == :secondary or is_nil(right),
        do: selected_weapon(attacker.weapon, selected),
        else: %{attacker.weapon | type: selected.subtype}

    %{attacker | weapon: weapon}
  end

  defp select_weapon_hand(attacker, _attack_path), do: attacker

  defp selected_weapon(weapon, nil), do: weapon

  defp selected_weapon(weapon, hand) do
    %{weapon | type: hand.subtype, element: hand.element}
  end

  @doc """
  Whether a physical hit is ranged: the hit's explicit `:ranged` classification
  when given, otherwise a ranged weapon class or an attack range above 3 cells.
  """
  @spec ranged_hit?(Combatant.t(), keyword()) :: boolean()
  def ranged_hit?(attacker, opts) do
    case Keyword.fetch(opts, :ranged) do
      {:ok, ranged?} when is_boolean(ranged?) ->
        ranged?

      _unclassified ->
        attacker.weapon |> Map.get(:type) |> WeaponTypes.is_ranged?() or
          Map.get(attacker, :attack_range, 1) > 3
    end
  end

  @doc """
  The attacker's weapon element with its endow applied, ignoring ammunition:
  the element a ground skill snapshots at placement (the right-hand weapon element,
  overridden by an enchant).
  """
  @spec attack_element(Combatant.t(), map()) :: atom()
  def attack_element(attacker, attacker_modifiers) do
    DamageShared.endow_element(attacker_modifiers) || Map.get(attacker.weapon, :element, :neutral)
  end

  defp resolve_attack_element(attacker, attacker_modifiers, opts) do
    case DamageShared.endow_element(attacker_modifiers) do
      nil -> arrow_element(attacker, opts) || attack_element(attacker, attacker_modifiers)
      endow -> endow
    end
  end

  defp arrow_element(attacker, opts) do
    if DamageInputs.arrow_attack?(attacker, Keyword.get(opts, :skill_id)) do
      case Map.get(attacker, :arrow_element) do
        :neutral -> nil
        element -> element
      end
    end
  end

  defp apply_size_modifier(damage, attacker, defender, opts) do
    # `bNoSizeFix` on the attacker's equipment ignores the size modifier entirely,
    # like the status-driven `ignore_size_penalty` above.
    if attacker.unit_type != :player or Keyword.get(opts, :ignore_size, false) or
         Map.get(attacker.combat_stats, :ignore_size_penalty, false) or
         Map.get(Map.get(attacker, :equip_modifiers, %{}), :no_size_fix, 0) > 0 do
      damage
    else
      modifier = SizeModifiers.get_modifier(attacker.weapon.type, defender.size, attacker.riding)
      damage * modifier / 100
    end
  end

  defp get_unit_type_and_id(combatant) do
    case combatant.unit_type do
      :player -> {:player, combatant.unit_id}
      :mob -> {:mob, combatant.unit_id}
      :homunculus -> {:homunculus, combatant.unit_id}
      _ -> {:unknown, combatant.unit_id}
    end
  end
end
