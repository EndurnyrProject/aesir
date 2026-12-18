defmodule Aesir.ZoneServer.Mmo.Combat.EquipmentBonuses do
  @moduledoc """
  Pure read surface combat uses for equipment-granted damage bonuses.

  Every read sums a family's specific-param key with its `:all` key
  (`Map.get(combatant.equip_modifiers, key, 0)`), matching how the status
  modifier tuple keys already sum in the magic calculator. Secondary monster
  group families sum each matching group and the `:all` key once. Mobs carry
  an empty `equip_modifiers` map, so every read is zero for them.
  """

  import Bitwise

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeys

  @typedoc "A percent (or per-mille, depending on family) sum read from equip_modifiers."
  @type rate :: integer()

  # Attacker status modifiers keyed like the equipment families (e.g. Basilica's
  # `{:addele, :undead}`), summed with the equipment value into one family.
  defp status_read(modifiers, family, param),
    do: Map.get(modifiers, {family, param}, 0) + Map.get(modifiers, {family, :all}, 0)

  @doc """
  Reads separate magic defense channels without merging race, class and
  secondary groups.

  Magic has its own resist against the attacker's defensive element
  (`bMagicSubDefEle`), which replaces the weapon channel's `bSubDefEle` in the
  element sum, and its own size resist (`bMagicSubSize`), returned as
  `magic_size` because it multiplies in separately right after the shared size
  resist.
  """
  @spec magic_defense_rates(
          Combatant.t(),
          Combatant.t(),
          atom(),
          map(),
          pos_integer() | nil,
          BattleFlags.flag()
        ) :: %{
          race: rate(),
          race2: rate(),
          class: rate(),
          element: rate(),
          size: rate(),
          skill: rate(),
          magic_size: rate()
        }
  def magic_defense_rates(defender, attacker, element, status_modifiers, skill_id, attack_flag) do
    defender
    |> resist_rates(attacker, element, status_modifiers, {skill_id, attack_flag}, :magic)
    |> Map.put(:magic_size, read(defender, :magic_subsize, attacker.size))
  end

  defp defense_rates(defender, attacker, attack_element, status_modifiers, skill_id, attack_flag),
    do:
      resist_rates(
        defender,
        attacker,
        attack_element,
        status_modifiers,
        {skill_id, attack_flag},
        :weapon
      )

  defp resist_rates(defender, attacker, attack_element, status_modifiers, hit, attack_type) do
    {skill_id, attack_flag} = hit
    def_ele_family = if attack_type == :magic, do: :magic_sub_def_ele, else: :sub_def_ele

    %{
      race:
        read(defender, :subrace, attacker.race, attack_flag) +
          status_subrace(status_modifiers, attacker.race),
      race2:
        read_race2(defender, :subrace2, attacker.race2) +
          status_race2(status_modifiers, :subrace2, attacker.race2),
      class: read(defender, :subclass, attacker.class, attack_flag),
      element:
        read(defender, :subele, attack_element, attack_flag) +
          read(defender, def_ele_family, element_atom(attacker.element)) +
          status_subele(status_modifiers, attack_element) +
          faith_resist_rate(defender, attack_element) +
          skin_temper_resist_rate(defender, attack_element),
      size: read(defender, :subsize, attacker.size, attack_flag),
      skill: skill_rate(defender, :sub_skill, skill_id)
    }
  end

  @typedoc """
  How a physical hit reads the attacker's cards: whether it is an arrow attack
  (a bow or gun normal attack, or a skill that uses ammunition), whether its
  range is long, whether this mode adds the range rates to the card product, the
  attacker's status modifiers, and the classic Advanced Katar Mastery percent
  (`:katar_rate`, default 0).
  """
  @type attack_cardfix_opts :: %{
          optional(:katar_rate) => non_neg_integer(),
          arrow?: boolean(),
          ranged?: boolean(),
          range_rates?: boolean(),
          attacker_modifiers: map()
        }

  @doc """
  The attacker's weapon card percentages for one hand of a physical hit, in the
  order they multiply into one per-mille factor.

  Both hands' bonuses act together on the right hand. A melee hit takes the
  element, race (with Dragonology), size, each secondary monster group in
  turn, class and the classic Advanced Katar Mastery rate (`:katar_rate`, default
  0). An arrow hit reads the right hand and the ammunition only,
  as race, element, size, the secondary groups summed once, and class. The
  per-monster damage bonus follows, then, where `range_rates?`, the short or
  long attack rate the hit's range selects. The left hand takes only its own
  per-monster damage bonus.
  """
  @spec physical_attack_cardfix(
          Combatant.t(),
          Combatant.t(),
          :right_hand | :left_hand,
          attack_cardfix_opts()
        ) :: [rate()]
  def physical_attack_cardfix(attacker, defender, :left_hand, _opts),
    do: [monster_damage_rate(attacker, defender, :left_add_damage_class)]

  def physical_attack_cardfix(attacker, defender, :right_hand, opts) do
    defender_element = element_atom(defender.element)
    dragon = RaceModifiers.dragonology_atk_rate(attacker, defender.race)
    status_element = status_read(opts.attacker_modifiers, :addele, defender_element)
    other_hand = if opts.arrow?, do: :arrow, else: :weapon

    race = hand_sum(attacker, :addrace, defender.race, other_hand) + dragon
    element = hand_sum(attacker, :addele, defender_element, other_hand) + status_element
    size = hand_sum(attacker, :addsize, defender.size, other_hand)
    class = hand_sum(attacker, :addclass, defender.class, other_hand)

    cards =
      if opts.arrow? do
        race2 =
          race2_sum(attacker, :addrace2, defender.race2) +
            status_race2(opts.attacker_modifiers, :addrace2, defender.race2)

        [race, element, size, race2, class]
      else
        [element, race, size] ++
          melee_race2(attacker, defender.race2, opts.attacker_modifiers) ++
          [class] ++ katar_rate(opts)
      end

    cards ++
      [monster_damage_rate(attacker, defender, :add_damage_class)] ++ range_rate(attacker, opts)
  end

  # Classic Advanced Katar Mastery acts as one more melee card percentage.
  defp katar_rate(opts) do
    case Map.get(opts, :katar_rate, 0) do
      0 -> []
      rate -> [rate]
    end
  end

  # The other hand's (or the ammunition's) family is where that slot's script
  # stores the same bonus.
  defp hand_sum(attacker, family, param, other_hand) do
    {other_family, _param} = BonusKeys.slot_destination({family, param}, other_hand)
    read(attacker, family, param) + read(attacker, other_family, param)
  end

  defp melee_race2(attacker, race2, modifiers) do
    Enum.map(race2, fn group ->
      race2_rate(attacker, :addrace2, group) +
        race2_rate(attacker, :left_addrace2, group) +
        Map.get(modifiers, {:addrace2, group}, 0)
    end)
  end

  defp status_race2(modifiers, family, groups),
    do: Enum.reduce(groups, 0, &(Map.get(modifiers, {family, &1}, 0) + &2))

  defp race2_sum(combatant, family, race2),
    do: Enum.reduce(race2, 0, &(race2_rate(combatant, family, &1) + &2))

  defp race2_rate(combatant, family, group),
    do: Map.get(combatant.equip_modifiers, {family, group}, 0)

  defp monster_damage_rate(_attacker, %Combatant{monster_id: nil}, _family), do: 0

  defp monster_damage_rate(attacker, %Combatant{monster_id: monster_id}, family),
    do: Map.get(attacker.equip_modifiers, {family, monster_id}, 0)

  defp range_rate(_attacker, %{range_rates?: false}), do: []

  defp range_rate(attacker, %{ranged?: true}),
    do: [Map.get(attacker.equip_modifiers, :long_atk_rate, 0)]

  defp range_rate(attacker, _opts), do: [Map.get(attacker.equip_modifiers, :short_atk_rate, 0)]

  @typedoc """
  How a physical hit reads the target's cards: the right hand's attack element,
  then the left hand's when this is a left-hand hit with a different element
  (`elements`), whether the element resists are skipped, the target's status
  modifiers, the hit's battle flag and whether its range is long.
  """
  @type defense_cardfix_opts :: %{
          elements: [atom()],
          ignore_element?: boolean(),
          status_modifiers: map(),
          attack_flag: BattleFlags.flag(),
          ranged?: boolean()
        }

  @doc """
  The target's weapon card reductions against a physical hit, in the order they
  multiply into one per-mille factor: each attack element's resist and the
  attacker's defensive element (unless `ignore_element?`), size, the secondary
  monster groups summed, race (with Dragonology), class, the per-monster
  defense, the near or long defense the hit's range selects, and the DEF-rate
  status.
  """
  @spec physical_defense_cardfix(Combatant.t(), Combatant.t(), defense_cardfix_opts()) ::
          [rate()]
  def physical_defense_cardfix(defender, attacker, opts) do
    rates =
      defense_rates(
        defender,
        attacker,
        hd(opts.elements),
        opts.status_modifiers,
        nil,
        opts.attack_flag
      )

    element_resists =
      if opts.ignore_element?,
        do: [],
        else:
          Enum.map(opts.elements, &element_resist(defender, &1, opts)) ++
            [read(defender, :sub_def_ele, element_atom(attacker.element))]

    element_resists ++
      [
        rates.size,
        race2_sum(defender, :subrace2, attacker.race2) +
          status_race2(opts.status_modifiers, :subrace2, attacker.race2),
        rates.race + RaceModifiers.dragonology_resist_rate(defender, attacker.race),
        rates.class,
        def_monster_rate(defender, attacker),
        range_defense_rate(defender, opts),
        Map.get(opts.status_modifiers, :phys_damage_reduction, 0)
      ]
  end

  @typedoc """
  How a misc hit reads the target's cards: the hit's element, whether the
  element resists are skipped, the target's status modifiers, and the battle
  flag the trigger-conditioned entries are matched against.
  """
  @type misc_defense_cardfix_opts :: %{
          element: atom(),
          ignore_element?: boolean(),
          status_modifiers: map(),
          attack_flag: BattleFlags.flag()
        }

  @doc """
  The target's card reductions against a misc hit, in the order they multiply
  into one per-mille factor: the element resists with the attacker's defensive
  element (unless `ignore_element?`), race, size, the secondary monster groups
  summed, class, the misc defense rate, and the near or long defense the hit's
  range selects.

  Unlike the weapon resists, a trigger-conditioned element resist applies to a
  misc hit only when it names the hit's exact element: an all-elements entry
  does not.
  """
  @spec misc_defense_cardfix(Combatant.t(), Combatant.t(), misc_defense_cardfix_opts()) ::
          [rate()]
  def misc_defense_cardfix(defender, attacker, opts) do
    %{element: element, status_modifiers: modifiers, attack_flag: flag} = opts

    element_resist =
      if opts.ignore_element?,
        do: [],
        else: [
          read(defender, :subele, element) +
            flagged_sum(defender.equip_modifiers, :subele, [element], flag) +
            status_subele(modifiers, element) + faith_resist_rate(defender, element) +
            skin_temper_resist_rate(defender, element) +
            read(defender, :sub_def_ele, element_atom(attacker.element))
        ]

    range_rate =
      if (BattleFlags.range_bit(:short) &&& flag) != 0,
        do: Map.get(defender.equip_modifiers, :near_atk_def, 0),
        else: long_range_defense_rate(defender, modifiers, true)

    element_resist ++
      [
        read(defender, :subrace, attacker.race, flag) + status_subrace(modifiers, attacker.race),
        read(defender, :subsize, attacker.size),
        race2_sum(defender, :subrace2, attacker.race2) +
          status_race2(modifiers, :subrace2, attacker.race2),
        read(defender, :subclass, attacker.class),
        Map.get(defender.equip_modifiers, :misc_atk_def, 0),
        range_rate
      ]
  end

  defp element_resist(defender, element, opts) do
    read(defender, :subele, element, opts.attack_flag) +
      status_subele(opts.status_modifiers, element) + faith_resist_rate(defender, element) +
      skin_temper_resist_rate(defender, element)
  end

  defp range_defense_rate(defender, %{ranged?: true, status_modifiers: modifiers}),
    do: long_range_defense_rate(defender, modifiers, true)

  defp range_defense_rate(defender, _opts),
    do: Map.get(defender.equip_modifiers, :near_atk_def, 0)

  @doc """
  The item-script ATK rate a renewal attacker takes on its weapon and equipment
  ATK: its equipment's `bAtkRate` plus the rate its statuses grant as a script
  bonus (`bonus_atk_rate`, the pills and Vitalize Potion). Classic rejects the
  bonus, so it reads 0 there.
  """
  @spec percent_atk_rate(Combatant.t(), map()) :: integer()
  def percent_atk_rate(%Combatant{} = attacker, status_modifiers) do
    if GameMode.mode() == :renewal,
      do:
        Map.get(attacker.equip_modifiers, :atk_rate, 0) +
          Map.get(status_modifiers, :bonus_atk_rate, 0),
      else: 0
  end

  @doc "Percent the attacker's equipment adds to its hits of the named skill."
  @spec skill_atk_rate(Combatant.t(), pos_integer() | nil) :: rate()
  def skill_atk_rate(%Combatant{} = attacker, skill_id),
    do: skill_rate(attacker, :skill_atk, skill_id)

  @doc "Percent the defender's equipment takes off hits of the named skill."
  @spec sub_skill_rate(Combatant.t(), pos_integer() | nil) :: rate()
  def sub_skill_rate(%Combatant{} = defender, skill_id),
    do: skill_rate(defender, :sub_skill, skill_id)

  @doc """
  Percent reduction the defender's equipment and statuses apply to incoming
  long-range physical damage.

  Equipment and status values sum, and melee hits read zero.
  """
  @spec long_range_defense_rate(Combatant.t(), map(), boolean()) :: rate()
  def long_range_defense_rate(%Combatant{} = defender, status_modifiers, true) do
    Map.get(defender.equip_modifiers, :long_atk_def, 0) +
      Map.get(status_modifiers, :long_atk_def, 0)
  end

  def long_range_defense_rate(%Combatant{}, _status_modifiers, false), do: 0

  @doc """
  Magic attack-side rate sums keyed on the defender's traits, including
  secondary monster groups, and the spell's element. The optional status map
  adds monster-group buffs to the matching equipment channel.
  """
  @spec magic_attack_rates(Combatant.t(), Combatant.t(), pos_integer() | nil, atom()) :: map()
  @spec magic_attack_rates(Combatant.t(), Combatant.t(), pos_integer() | nil, atom(), map()) :: %{
          race: rate(),
          race2: rate(),
          class: rate(),
          element_target: rate(),
          size: rate(),
          atk_ele: rate(),
          skill: rate()
        }
  def magic_attack_rates(
        %Combatant{} = attacker,
        %Combatant{} = defender,
        skill_id,
        spell_element,
        status_modifiers \\ %{}
      ) do
    %{
      race: read(attacker, :magic_addrace, defender.race),
      race2:
        read_race2(attacker, :magic_addrace2, defender.race2) +
          status_race2(status_modifiers, :magic_addrace2, defender.race2),
      class: read(attacker, :magic_addclass, defender.class),
      element_target: read(attacker, :magic_addele, element_atom(defender.element)),
      size: read(attacker, :magic_addsize, defender.size),
      atk_ele: read(attacker, :magic_atk_ele, spell_element),
      skill: skill_rate(attacker, :skill_atk, skill_id)
    }
  end

  @doc """
  Signed percent bonus the attacker's equipment grants to non-critical physical
  damage (`bNonCritAtkRate`). Each mode's physical recipe decides where, and
  whether, a negative value applies. Mobs carry no equipment and read zero.
  """
  @spec non_crit_atk_rate(Combatant.t()) :: rate()
  def non_crit_atk_rate(%Combatant{} = attacker),
    do: Map.get(attacker.equip_modifiers, :non_crit_atk_rate, 0)

  @doc """
  Signed percent the defender's equipment takes off critical physical damage
  (`bCritDefRate`). Each mode's physical recipe decides which criticals it
  reduces and at which stage. Mobs carry no equipment and read zero.
  """
  @spec crit_def_rate(Combatant.t()) :: rate()
  def crit_def_rate(%Combatant{} = defender),
    do: Map.get(defender.equip_modifiers, :crit_def_rate, 0)

  @doc """
  Percent chance the attacker's equipment grants to land a perfect hit, an
  attack that ignores the defender's flee entirely.

  `bPerfectHitRate` keeps the strongest value while `bPerfectHitAddRate` stacks
  additively; the final chance combines both. It is ungated by weapon or target,
  and mobs read zero because they carry no equipment modifiers.
  """
  @spec perfect_hit_rate(Combatant.t()) :: rate()
  def perfect_hit_rate(%Combatant{} = attacker) do
    strongest = max(0, Map.get(attacker.equip_modifiers, :perfect_hit_rate, 0))
    strongest + Map.get(attacker.equip_modifiers, :perfect_hit, 0)
  end

  @doc "A successful percentage roll yields at least one point in its signed direction."
  @spec roll_drain(integer(), integer(), integer()) :: integer()
  def roll_drain(damage, rate, percent) when damage > 0 and percent != 0 do
    if rate > 1_000 or :rand.uniform(1_000) <= rate do
      drain_amount(div(damage * percent, 100), percent)
    else
      0
    end
  end

  def roll_drain(_damage, _rate, _percent), do: 0

  defp drain_amount(0, percent) when percent > 0, do: 1
  defp drain_amount(0, _percent), do: -1
  defp drain_amount(amount, _percent), do: amount |> max(-2_147_483_648) |> min(2_147_483_647)

  @doc "Per-mille chance the primary hand drains HP on a weapon hit."
  @spec hp_drain_rate(Combatant.t()) :: rate()
  def hp_drain_rate(%Combatant{} = attacker) do
    Map.get(attacker.equip_modifiers, :hp_drain_rate, 0)
  end

  @doc """
  Percent of the damage dealt the attacker recovers as HP when a drain roll
  succeeds (`bonus2 bHPDrainRate,rate,per` second argument).
  """
  @spec hp_drain_percent(Combatant.t()) :: rate()
  def hp_drain_percent(%Combatant{} = attacker) do
    Map.get(attacker.equip_modifiers, :hp_drain_percent, 0)
  end

  @doc "Flat HP drain for both hands against the target's race and class."
  @spec hp_drain_value(Combatant.t(), Combatant.t()) :: integer()
  def hp_drain_value(attacker, defender) do
    hand_sum(attacker, :hp_drain_race, defender.race, :weapon) +
      hand_sum(attacker, :hp_drain_class, defender.class, :weapon)
  end

  @doc "Flat SP drain for both hands against the target's class."
  @spec sp_drain_class_value(Combatant.t(), Combatant.t()) :: integer()
  def sp_drain_class_value(attacker, defender),
    do: hand_sum(attacker, :sp_drain_class, defender.class, :weapon)

  @doc "Flat SP drain for both hands against the target's race."
  @spec sp_drain_race_value(Combatant.t(), Combatant.t()) :: integer()
  def sp_drain_race_value(%Combatant{} = attacker, %Combatant{race: race}) do
    hand_sum(attacker, :sp_drain_race, race, :weapon)
  end

  @doc """
  Radius in cells of the area-of-effect the attacker's equipment adds around the
  primary target of a normal attack (`bSplashRange`). Zero means the attack hits
  only its target.
  """
  @spec splash_range(Combatant.t()) :: non_neg_integer()
  def splash_range(%Combatant{} = attacker) do
    max(Map.get(attacker.equip_modifiers, :splash_range, 0), 0)
  end

  @doc """
  Per-10,000 coma chance granted against the defender's race.

  The exact race and `:all` entries add as a signed sum without clamping.
  """
  @spec coma_race_rate(Combatant.t(), Combatant.t()) :: rate()
  def coma_race_rate(%Combatant{} = attacker, %Combatant{race: race}) do
    read(attacker, :coma_race, race)
  end

  @doc "Per-10,000 coma chance granted against the defender's class."
  @spec coma_class_rate(Combatant.t(), Combatant.t()) :: rate()
  def coma_class_rate(%Combatant{} = attacker, %Combatant{class: class}) do
    read(attacker, :coma_class, class)
  end

  @doc """
  Critical chance percentage points granted against the defender's race.

  The exact race and `:all` entries add without clamping; the critical roll
  converts the result to its tenths-of-a-percent unit and applies its bounds.
  """
  @spec critical_add_race_rate(Combatant.t(), Combatant.t()) :: rate()
  def critical_add_race_rate(%Combatant{} = attacker, %Combatant{race: race}) do
    read(attacker, :critical_add_race, race)
  end

  @doc "Critical chance percentage points added to ordinary ranged attacks."
  @spec critical_long_rate(Combatant.t()) :: rate()
  def critical_long_rate(%Combatant{} = attacker) do
    Map.get(attacker.equip_modifiers, :critical_long, 0)
  end

  @doc """
  Additional signed knockback cells granted to the named skill.

  Reads only the exact skill ID; there is no catch-all skill entry.
  """
  @spec add_skill_blow(Combatant.t(), pos_integer()) :: integer()
  def add_skill_blow(%Combatant{} = attacker, skill_id) do
    Map.get(attacker.equip_modifiers, {:add_skill_blow, skill_id}, 0)
  end

  @doc """
  Percent of the defender's hard and soft DEF ignored by the attacker's equipment,
  capped at 100, shared by both hands. Sums the by-race (`bIgnoreDefRaceRate`)
  and by-class (`bIgnoreDefClassRate`) contributions against the defender's race
  and class.
  """
  @spec ignore_def_rate(Combatant.t(), Combatant.t()) :: rate()
  def ignore_def_rate(%Combatant{} = attacker, %Combatant{race: race, class: class}) do
    min(read(attacker, :ignore_def_race, race) + read(attacker, :ignore_def_class, class), 100)
  end

  @doc """
  Whether the attacker's equipment flags (`bIgnoreDefRace`, `bIgnoreDefClass`)
  let the hand that deals this hit skip the defender's DEF entirely.

  The right hand takes its own flags. A left weapon's flags move to the right
  hand whenever the attack is right-handed (every skill, and every normal
  attack except a left weapon's alone), so a dual-wield left hand never ignores
  DEF through them; only a left weapon striking alone does.
  """
  @spec hand_ignores_def?(Combatant.t(), Combatant.t(), :right_hand | :left_hand, integer() | nil) ::
          boolean()
  def hand_ignores_def?(%Combatant{} = attacker, %Combatant{} = defender, hand, skill_id) do
    right? = ignore_def_flag?(attacker, defender, :ignore_def_race_flag, :ignore_def_class_flag)

    left? =
      ignore_def_flag?(
        attacker,
        defender,
        :left_ignore_def_race_flag,
        :left_ignore_def_class_flag
      )

    hand_flag?(attacker, hand, skill_id, right?, left?)
  end

  @doc "Whether this hand's weapon or gear converts the target's DEF into damage."
  @spec hand_pierces_def?(Combatant.t(), Combatant.t(), :right_hand | :left_hand, integer() | nil) ::
          boolean()
  def hand_pierces_def?(%Combatant{} = attacker, %Combatant{class: class}, hand, skill_id) do
    right? = read(attacker, :def_ratio_atk_class, class) > 0
    left? = read(attacker, :left_def_ratio_atk_class, class) > 0
    hand_flag?(attacker, hand, skill_id, right?, left?)
  end

  defp hand_flag?(attacker, hand, skill_id, right?, left?) do
    right_handed? = skill_id != nil or attacker.right_hand != nil or attacker.left_hand == nil

    case hand do
      :right_hand -> right? or (left? and right_handed?)
      :left_hand -> left? and not right_handed?
    end
  end

  defp ignore_def_flag?(
         attacker,
         %Combatant{race: race, class: class},
         race_family,
         class_family
       ),
       do: read(attacker, race_family, race) + read(attacker, class_family, class) > 0

  @doc "Whether `bIgnoreMdefRace` bypasses both hard and soft MDEF for this defender."
  @spec ignores_mdef?(Combatant.t(), Combatant.t()) :: boolean()
  def ignores_mdef?(%Combatant{} = attacker, %Combatant{race: race}) do
    read(attacker, :ignore_mdef_race_flag, race) > 0
  end

  @doc """
  Percent of the defender's hard MDEF ignored by the attacker's equipment,
  capped at 100. Sums the matching `bIgnoreMdefRaceRate` and `bIgnoreMdefClassRate`
  contributions.
  """
  @spec ignore_mdef_rate(Combatant.t(), Combatant.t()) :: rate()
  def ignore_mdef_rate(%Combatant{} = attacker, %Combatant{race: race, class: class}) do
    min(read(attacker, :ignore_mdef_race, race) + read(attacker, :ignore_mdef_class, class), 100)
  end

  @doc """
  Percent physical damage reduction against one attacking monster database id.

  Returns zero for non-monster attackers and reads only the exact monster id.
  """
  @spec def_monster_rate(Combatant.t(), Combatant.t()) :: rate()
  def def_monster_rate(_defender, %Combatant{monster_id: nil}), do: 0

  def def_monster_rate(%Combatant{} = defender, %Combatant{monster_id: monster_id}) do
    Map.get(defender.equip_modifiers, {:add_def_monster, monster_id}, 0)
  end

  @spec read_race2(Combatant.t(), atom(), [atom()]) :: rate()
  defp read_race2(%Combatant{} = combatant, family, race2) when is_list(race2) do
    group_sum =
      Enum.reduce(race2, 0, fn group, acc ->
        acc + Map.get(combatant.equip_modifiers, {family, group}, 0)
      end)

    group_sum + Map.get(combatant.equip_modifiers, {family, :all}, 0)
  end

  @spec read(Combatant.t(), atom(), atom()) :: rate()
  defp read(combatant, family, param) do
    Map.get(combatant.equip_modifiers, {family, param}, 0) +
      Map.get(combatant.equip_modifiers, {family, :all}, 0)
  end

  # The flag-aware read: the unconditional entries plus every trigger-flagged
  # entry of the family whose flag matches this attack. Flagged entries are
  # keyed `{family, {param, flag}}`, so they need a scan of the (small) equip
  # map rather than a direct lookup.
  @spec read(Combatant.t(), atom(), atom(), BattleFlags.flag()) :: rate()
  defp read(combatant, family, param, attack_flag) do
    read(combatant, family, param) +
      flagged_sum(combatant.equip_modifiers, family, [param, :all], attack_flag)
  end

  @spec flagged_sum(map(), atom(), [atom()], BattleFlags.flag()) :: rate()
  defp flagged_sum(equip_modifiers, family, params, attack_flag) do
    Enum.reduce(equip_modifiers, 0, fn
      {{^family, {entry_param, flag}}, rate}, acc when is_integer(flag) ->
        if entry_param in params and BattleFlags.matches_battle?(flag, attack_flag),
          do: acc + rate,
          else: acc

      _entry, acc ->
        acc
    end)
  end

  @spec status_subele(map(), atom()) :: rate()
  defp status_subele(status_modifiers, :water), do: Map.get(status_modifiers, :subele_water, 0)
  defp status_subele(status_modifiers, :earth), do: Map.get(status_modifiers, :subele_earth, 0)
  defp status_subele(status_modifiers, :fire), do: Map.get(status_modifiers, :subele_fire, 0)
  defp status_subele(status_modifiers, :wind), do: Map.get(status_modifiers, :subele_wind, 0)
  defp status_subele(status_modifiers, :poison), do: Map.get(status_modifiers, :subele_poison, 0)
  defp status_subele(status_modifiers, :holy), do: Map.get(status_modifiers, :subele_holy, 0)
  defp status_subele(status_modifiers, :shadow), do: Map.get(status_modifiers, :subele_shadow, 0)
  defp status_subele(status_modifiers, :ghost), do: Map.get(status_modifiers, :subele_ghost, 0)
  defp status_subele(status_modifiers, :undead), do: Map.get(status_modifiers, :subele_undead, 0)
  defp status_subele(_status_modifiers, _element), do: 0

  # Faith (CR_TRUST) grants 5% holy resist per level, precomputed onto
  # `Combatant.faith_level` at build time (0 for mobs).
  @spec faith_resist_rate(Combatant.t(), atom()) :: rate()
  defp faith_resist_rate(%Combatant{faith_level: level}, :holy) when level > 0, do: level * 5
  defp faith_resist_rate(_defender, _attack_element), do: 0

  @spec skin_temper_resist_rate(Combatant.t(), atom()) :: rate()
  defp skin_temper_resist_rate(%Combatant{skin_temper_level: level}, :fire) when level > 0,
    do: level * 5

  defp skin_temper_resist_rate(%Combatant{skin_temper_level: level}, :neutral) when level > 0,
    do: level

  defp skin_temper_resist_rate(_defender, _attack_element), do: 0

  @spec status_subrace(map(), atom()) :: rate()
  defp status_subrace(status_modifiers, :demon), do: Map.get(status_modifiers, :subrace_demon, 0)
  defp status_subrace(_status_modifiers, _race), do: 0

  @spec skill_rate(Combatant.t(), atom(), pos_integer() | nil) :: rate()
  defp skill_rate(_combatant, _family, nil), do: 0

  defp skill_rate(combatant, family, skill_id) when is_integer(skill_id) do
    Map.get(combatant.equip_modifiers, {family, skill_id}, 0)
  end

  @spec element_atom(tuple() | atom()) :: atom()
  defp element_atom({element, _level}), do: element
  defp element_atom(element) when is_atom(element), do: element
end
