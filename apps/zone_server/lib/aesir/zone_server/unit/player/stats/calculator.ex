defmodule Aesir.ZoneServer.Unit.Player.Stats.Calculator do
  @moduledoc """
  The player stat recompute pipeline.

  `calculate_stats/3` rebuilds a `Stats` struct from its base values and
  modifier sources in a fixed order: job bonuses, the equipment fold
  (`Stats.EquipmentFold`), active status-effect modifiers, learned passives,
  then the derived (HP/SP/AP/ASPD) and combat stats under the active ruleset
  (`Mechanics.player_formulas/0`). Every step is a pure function over the
  struct except the two reads that fetch the wearer's registry snapshot and
  active statuses.
  """

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemCraft
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.JobManagement.TraitJobs
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.Mechanics.StatusAttack
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRanker
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsHiltbinding
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsWeaponresearch
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.CalcFlags
  alias Aesir.ZoneServer.Mmo.StatusEffect.Defense
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.PrimaryStats
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold
  alias Aesir.ZoneServer.Unit.Player.Stats.StatusSelection
  alias Aesir.ZoneServer.Unit.Player.WeaponHand
  alias Aesir.ZoneServer.Unit.Stats, as: UnitStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @super_novice_stats [:str, :agi, :vit, :int, :dex, :luk]

  @ranged_weapons [:bow, :musical, :whip, :revolver, :rifle, :gatling, :shotgun, :grenade]

  @doc """
  Calculates all stats from base values and modifiers.

  ## Parameters
  - stats: The Stats struct to calculate
  - player_id: Optional player ID for status effect retrieval
  - equipped_items: Optional list or index-keyed map of equipped inventory items
  """
  @spec calculate_stats(
          Stats.t(),
          integer() | nil,
          [InventoryItem.t()] | %{optional(any()) => InventoryItem.t()} | nil
        ) :: Stats.t()
  def calculate_stats(stats, player_id \\ nil, equipped_items \\ nil)

  def calculate_stats(%Stats{} = stats, player_id, equipped_items) do
    character_info = character_info(player_id)

    calculate_stats(
      stats,
      player_id,
      equipped_items,
      calculation_map(character_info),
      character_info
    )
  end

  @doc "Calculates all stats with an explicit map context for map transitions."
  @spec calculate_stats(
          Stats.t(),
          integer() | nil,
          [InventoryItem.t()] | %{optional(any()) => InventoryItem.t()} | nil,
          String.t() | nil
        ) :: Stats.t()
  def calculate_stats(%Stats{} = stats, player_id, equipped_items, map_name) do
    calculate_stats(stats, player_id, equipped_items, map_name, character_info(player_id))
  end

  @doc """
  Recalculates only the channels selected by a committed status event.

  Empty selections refresh live status modifiers without changing published
  numeric fields. Partial selections retain unrelated fields and regeneration
  generation. All/Base events perform the full equipment calculation.
  """
  @spec calculate_status_change(Stats.t(), integer(), atom(), :apply | :removed) :: Stats.t()
  def calculate_status_change(%Stats{} = stats, player_id, status_id, event) do
    selection =
      StatusSelection.affected_fields(CalcFlags.for_event(status_id, event), GameMode.mode())

    if selection.full? do
      calculated = calculate_stats(stats, player_id)

      if calculated.generation == stats.generation,
        do: calculated |> Stats.force_full_recalculation() |> apply_link_tree(player_id),
        else: calculated
    else
      status_stats =
        StatusSelection.project(stats, apply_status_effects(stats, player_id), selection)

      calculated =
        if MapSet.size(selection.combat) > 0 or MapSet.size(selection.derived) > 0 do
          status_stats
          |> calculate_derived_stats(player_id)
          |> calculate_combat_stats(calculation_map(character_info(player_id)))
        else
          status_stats
        end

      StatusSelection.project(stats, calculated, selection)
    end
  end

  defp calculate_stats(stats, player_id, equipped_items, map_name, character_info) do
    equipment_inputs =
      Map.merge(
        %{character_info: character_info, map_name: map_name},
        temporary_card_input(player_id)
      )

    stats
    |> apply_ranker_tree(player_id)
    |> apply_job_bonuses()
    |> apply_super_novice_bonus(character_info)
    |> EquipmentFold.apply_equipment_modifiers(equipped_items, equipment_inputs)
    |> apply_status_effects(player_id)
    |> apply_passive_modifiers()
    |> calculate_derived_stats(player_id)
    |> calculate_combat_stats(map_name)
    |> advance_generation(player_id, map_name)
    |> apply_link_tree(player_id)
    |> Map.put(:recalc_held, false)
  end

  defp temporary_card_input(player_id) when is_integer(player_id) do
    card_id =
      case StatusStorage.get_status(:player, player_id, :sc_itemscript) do
        nil -> nil
        entry -> entry.val1
      end

    %{temporary_card_id: card_id}
  end

  defp temporary_card_input(_player_id), do: %{}

  # The player's full recalculation (the one that restarts the equipment
  # regeneration intervals) happens when its inputs change: allocated stats,
  # job and levels, learned passive skills, worn items, riding, the map, or the start,
  # refresh or end of a status that forces it. Status ticks and other status
  # changes only refresh the derived values.
  defp advance_generation(%Stats{} = stats, player_id, map_name) do
    progression = stats.progression

    # `apply_job_bonuses/1` dereferences the progression, so a stats struct that
    # reaches this point always carries one.
    basis =
      :erlang.phash2({
        stats.base_stats,
        {progression.job_id, progression.base_level, progression.job_level},
        passive_skills(progression.learned_skills),
        stats.ranker_skills,
        stats.worn_items,
        stats.riding,
        map_name,
        full_recalculation_statuses(player_id)
      })

    if basis == stats.recalculation_basis,
      do: stats,
      else: %{stats | generation: stats.generation + 1, recalculation_basis: basis}
  end

  # Learning or losing an active skill is no full recalculation.
  defp passive_skills(learned_skills) do
    learned_skills
    |> Enum.filter(fn {skill_id, _level} ->
      match?({:ok, %{target_type: :passive}}, Catalog.by_id(skill_id))
    end)
    |> Enum.sort()
  end

  defp full_recalculation_statuses(player_id) when is_integer(player_id) do
    :player
    |> StatusStorage.get_unit_statuses(player_id)
    |> Enum.filter(&forces_full_recalculation?(&1.type))
    |> Enum.map(&{&1.type, &1.generation})
    |> Enum.sort()
  end

  defp full_recalculation_statuses(_player_id), do: []

  defp forces_full_recalculation?(status_id) do
    flags = CalcFlags.for_event(status_id, :apply)
    "All" in flags or "Base" in flags
  end

  @doc """
  Aggregates the STR/DEX/INT/HIT/range bonuses from learned passive skills into
  `modifiers.passive`, along with the passive skill SP cost rate and base SP
  regen rate read at cast and regen time.

  Runs before `calculate_derived_stats/1` so the passive stat bonuses feed every
  stat derived from them (HIT, ASPD, ATK, MATK, max SP) just like a real stat
  point spent on the attribute.
  """
  @spec apply_passive_modifiers(Stats.t()) :: Stats.t()
  def apply_passive_modifiers(%Stats{} = stats) do
    passive = %{
      str: Passives.str_bonus(stats),
      dex: Passives.dex_bonus(stats),
      int: Passives.int_bonus(stats),
      hit: Passives.hit_bonus(stats),
      range: Passives.range_bonus(stats),
      max_weight_bonus: Passives.max_weight_bonus(stats),
      max_sp_rate: Passives.max_sp_rate_bonus(stats),
      sp_cost_rate: Passives.sp_cost_rate(stats),
      sp_regen_rate: Passives.sp_regen_rate(stats)
    }

    %{stats | modifiers: Map.put(stats.modifiers, :passive, passive)}
  end

  @doc """
  Applies job-specific stat bonuses based on job level and class.
  """
  @spec apply_job_bonuses(Stats.t()) :: Stats.t()
  def apply_job_bonuses(%Stats{} = stats) do
    job_bonuses =
      with {:ok, job_name} <- AvailableJobs.job_id_to_name(stats.progression.job_id),
           {:ok, bonus_stats} <-
             JobManagement.get_bonus_stats(
               job_name,
               stats.progression.job_level
             ) do
        %{
          str: bonus_stats.str,
          agi: bonus_stats.agi,
          vit: bonus_stats.vit,
          int: bonus_stats.int,
          dex: bonus_stats.dex,
          luk: bonus_stats.luk,
          pow: bonus_stats.pow,
          sta: bonus_stats.sta,
          wis: bonus_stats.wis,
          spl: bonus_stats.spl,
          con: bonus_stats.con,
          crt: bonus_stats.crt
        }
      else
        {:error, :level_out_of_range} ->
          # No bonuses for this level (common for level 1)
          %{}

        err ->
          raise "Failed to get job bonuses: #{inspect(err)}"
      end

    %{stats | modifiers: %{stats.modifiers | job_bonuses: job_bonuses}}
  end

  # A Super Novice-classed player who has never died gets +10 to every base
  # stat from job level 70, or at any level in the expanded Super Novice line.
  defp apply_super_novice_bonus(
         %Stats{progression: %{job_id: job_id, job_level: job_level}} = stats,
         character_info
       ) do
    if character_info != nil and JobLineage.super_novice_classed?(job_id) and
         DieCounter.count(character_info) == 0 and
         (job_level >= 70 or expanded_super_novice?(job_id)) do
      bonuses =
        Enum.reduce(@super_novice_stats, stats.modifiers.job_bonuses, fn stat, acc ->
          Map.update(acc, stat, 10, &(&1 + 10))
        end)

      %{stats | modifiers: %{stats.modifiers | job_bonuses: bonuses}}
    else
      stats
    end
  end

  defp apply_super_novice_bonus(stats, _character_info), do: stats

  defp expanded_super_novice?(job_id) do
    {:ok, expanded} = AvailableJobs.job_name_to_id(:super_novice_e)
    JobLineage.descendant_or_self?(job_id, expanded)
  end

  # NOTE: the wearer's map/party/guild come from its last committed registry
  # snapshot; rAthena does not recompute on those changes either.
  defp character_info(nil), do: nil

  defp character_info(player_id) do
    case UnitRegistry.get_unit(:player, player_id) do
      {:ok, {_module, game_state, _pid}} -> game_state
      {:error, :not_found} -> nil
    end
  end

  defp calculation_map(%{map_name: map_name}), do: map_name
  defp calculation_map(_character_info), do: nil

  @doc """
  Applies temporary status effect modifiers.
  Fetches active status effects for the player and applies their stat modifiers.

  ## Parameters
  - stats: The Stats struct to update
  - player_id: The player ID to get status effects for

  ## Returns
  Updated Stats struct with status effect modifiers applied
  """
  @spec apply_status_effects(Stats.t(), integer() | nil) :: Stats.t()
  def apply_status_effects(%Stats{} = stats, player_id) when is_integer(player_id) do
    # Get all status effect modifiers for this player
    status_modifiers =
      Interpreter.get_all_modifiers(:player, player_id, %{
        weapon_type: equipped_weapon_type(stats)
      })

    active? = StatusStorage.count_unit_statuses(:player, player_id) > 0
    entries = if active?, do: StatusStorage.get_unit_statuses(:player, player_id), else: []

    by_type = Map.new(entries, &{&1.type, &1})

    chase_walk_haste =
      case by_type do
        %{sc_chasewalk: %{val3: slow}} when slow < 0 -> -slow
        _unset -> 0
      end

    zeroed =
      by_type
      |> PrimaryStats.zeroed()
      |> Map.new(&{{:zeroed, &1}, true})

    modifiers =
      Map.merge(stats.modifiers, %{
        status_effects: Map.merge(status_modifiers, zeroed),
        knowledge: get_in(by_type, [:sc_knowledge, Access.key(:val1)]) || 0,
        chase_walk_haste: chase_walk_haste,
        defense_statuses: Defense.index(entries),
        statuses_active?: active?
      })

    %{stats | modifiers: modifiers}
  end

  # When player_id is nil or invalid
  @spec apply_status_effects(Stats.t(), any()) :: Stats.t()
  def apply_status_effects(%Stats{} = stats, _player_id) do
    # Without a valid player_id, we can't get status effects, so return unchanged
    stats
  end

  # Backwards compatibility for the original function signature
  @spec apply_status_effects(Stats.t()) :: Stats.t()
  def apply_status_effects(%Stats{} = stats) do
    # Without a player_id, we can't get status effects, so return unchanged
    stats
  end

  @doc """
  Calculates mode-specific derived stats from prepared job and modifier inputs.
  With `player_id`, a TaeKwon ranker (`TaekwonRanker.eligible?/3`, read from
  the current board) gets its ranker's maximum HP and SP.
  """
  @spec calculate_derived_stats(Stats.t(), integer() | nil) :: Stats.t()
  def calculate_derived_stats(%Stats{} = stats, player_id \\ nil) do
    effective_vit = Stats.get_effective_stat(stats, :vit)
    effective_int = Stats.get_effective_stat(stats, :int)
    base_level = stats.progression.base_level

    case AvailableJobs.job_id_to_name(stats.progression.job_id) do
      {:ok, job_name} ->
        # Get all job-related stats
        job_stats = get_job_stats_for_level(job_name, base_level)

        # Calculate HP/SP with modifiers
        pool_class = %{
          transcendent?: JobLineage.transcendent?(stats.progression.job_id),
          ranker?: ranker?(player_id, stats.progression)
        }

        max_hp =
          calculate_max_hp(job_stats.hp, effective_vit, pool_class, stats)

        max_sp =
          calculate_max_sp(job_stats.sp, effective_int, pool_class, stats)

        # Calculate ASPD
        aspd = calculate_aspd(stats)

        max_ap = calculate_max_ap(stats.progression.job_id, job_name, base_level)

        derived_stats = %UnitStats.DerivedStats{
          max_hp: max_hp,
          max_sp: max_sp,
          aspd: aspd,
          max_ap: max_ap
        }

        %{stats | derived_stats: derived_stats}
        |> clamp_current_to_max(max_hp, max_sp)
        |> clamp_ap(max_ap)

      err ->
        raise "Failed to get job name for derived stats: #{inspect(err)}"
    end
  end

  defp clamp_current_to_max(
         %Stats{current_state: %{hp: hp, sp: sp} = current} = stats,
         max_hp,
         max_sp
       )
       when is_integer(hp) and is_integer(sp) do
    %{stats | current_state: %{current | hp: min(hp, max_hp), sp: min(sp, max_sp)}}
  end

  defp clamp_current_to_max(stats, _max_hp, _max_sp), do: stats

  defp ranker?(player_id, progression) when is_integer(player_id),
    do: TaekwonRanker.eligible?(player_id, progression.job_id, progression.base_level)

  defp ranker?(nil, _progression), do: false

  # The skill tree is settled first, as every later stage reads the levels it
  # leaves (`SkillTree.ranker_tree/2`).
  defp apply_ranker_tree(%Stats{progression: progression} = stats, player_id) do
    if ranker?(player_id, progression) do
      {progression, overlay} = SkillTree.ranker_tree(progression, true)
      %{stats | progression: progression, ranker_skills: overlay}
    else
      %{stats | ranker_skills: %{}}
    end
  end

  @doc """
  Settles the skill tree alone after an active skill took a skill point, which
  is no recalculation: once the last point is spent, a TaeKwon ranker holds its
  ranker's levels at once, while the stats they and the rank change wait for the
  next recalculation. Settling the tree also drops the skills worn equipment
  grants until then.
  """
  @spec settle_skill_tree(Stats.t(), integer()) :: Stats.t()
  def settle_skill_tree(%Stats{progression: %{skill_point: 0} = progression} = stats, player_id) do
    if ranker?(player_id, progression),
      do: %{apply_ranker_tree(stats, player_id) | granted_skills: %{}},
      else: stats
  end

  def settle_skill_tree(%Stats{} = stats, _player_id), do: stats

  # Only a full recalculation reads the link's skills again: raising an active
  # prerequisite while linked is none, so what it unlocks waits for the next
  # one. No stage above reads them, as they are all active skills.
  defp apply_link_tree(
         %Stats{generation: generation, link_skills_generation: generation} = stats,
         _player_id
       ),
       do: stats

  defp apply_link_tree(%Stats{progression: progression, generation: generation} = stats, id),
    do: %{stats | link_skills: link_skills(progression, id), link_skills_generation: generation}

  defp link_skills(progression, player_id) when is_integer(player_id) do
    case SoulLink.held({:player, player_id}) do
      nil -> %{}
      link -> SkillTree.link_tree(progression, link)
    end
  end

  defp link_skills(_progression, _player_id), do: %{}

  # MaxAP (formula row 26): trait jobs read the imported base_ap table at the
  # character's base level; a missing row is data corruption and fails loudly
  # rather than silently becoming 0. Non-trait jobs have no AP pool -> a real 0.
  defp calculate_max_ap(job_id, job_name, base_level) do
    if TraitJobs.trait_job?(job_id) do
      case JobManagement.get_base_ap(job_name, base_level) do
        {:ok, ap} ->
          ap

        {:error, reason} ->
          raise "Missing base AP for trait job #{job_name} at level #{base_level}: #{inspect(reason)}"
      end
    else
      0
    end
  end

  defp clamp_ap(%Stats{current_state: %{ap: ap} = current} = stats, max_ap)
       when is_integer(ap) do
    %{stats | current_state: %{current | ap: min(ap, max_ap)}}
  end

  defp clamp_ap(stats, _max_ap), do: stats

  @doc "Calculates combat-related stats under the active ruleset."
  @spec calculate_combat_stats(Stats.t()) :: Stats.t()
  def calculate_combat_stats(%Stats{} = stats), do: calculate_combat_stats(stats, nil)

  @doc "Calculates combat-related stats under the active ruleset and map context."
  @spec calculate_combat_stats(Stats.t(), String.t() | nil) :: Stats.t()
  def calculate_combat_stats(%Stats{} = stats, map_name) do
    alias Aesir.ZoneServer.Unit.Player.CombatCalculations, as: PlayerCombatCalc

    formulas = Mechanics.player_formulas()
    values = formula_values(stats)

    critical_base_rate = formulas.critical(values)

    status_atk =
      values
      |> formulas.base_atk(equipped_weapon_type(stats) in @ranged_weapons)
      |> StatusAttack.modify(stats.modifiers.status_effects)

    base_atk = apply_rate(status_atk, Stats.get_equipment_modifier(stats, :atk_rate))

    %{min: base_matk_min, max: base_matk_max} = formulas.base_matk(values)
    skill_passive_atk = Passives.atk_bonus(stats)
    star_atk = forged_star_damage(stats.worn_items, :right_hand)
    passive_atk = skill_passive_atk + star_atk
    passive_critical = Passives.critical_bonus(stats)

    flat_critical =
      Stats.get_status_modifier(stats, :critical) + Stats.get_equipment_modifier(stats, :critical)

    {critical, critical_rate} =
      calculate_critical(
        critical_base_rate,
        passive_critical,
        flat_critical,
        Stats.get_status_modifier(stats, :critical_rate),
        stats.right_hand
      )

    trait_slots = calculate_trait_slots(stats, formulas, values)

    wmatk_min = Map.get(stats.modifiers.equipment, :wmatk_min, 0)
    wmatk_max = Map.get(stats.modifiers.equipment, :wmatk_max, 0)
    matk_min = compose_matk(base_matk_min + wmatk_min, stats)
    matk_max = compose_matk(base_matk_max + wmatk_max, stats)

    # Heal MATK excludes flat item and status MATK while retaining weapon variance.
    heal_matk_min = base_matk_min + wmatk_min
    heal_matk_max = base_matk_max + wmatk_max

    status_hit = Stats.get_status_modifier(stats, :hit)

    equipment_hit =
      stats
      |> PlayerCombatCalc.calculate_hit()
      |> Kernel.-(status_hit)
      |> apply_rate(max(Stats.get_equipment_modifier(stats, :hit_rate), -100))

    hit = equipment_hit + status_hit
    hit = hit + div(hit * Stats.get_status_modifier(stats, :hit_rate), 100)
    hit = hit + div(hit * Stats.get_status_modifier(stats, :powerup_hit_rate), 100)
    hit = hit - div(hit * Stats.get_status_modifier(stats, :blind_accuracy_rate), 100)
    hit = hit |> max(1) |> min(32_767)

    combat_stats = %UnitStats.CombatStats{
      hit: hit,
      flee: PlayerCombatCalc.calculate_flee(stats, map_name),
      critical: critical,
      critical_rate: critical_rate,
      perfect_dodge: PlayerCombatCalc.calculate_perfect_dodge(stats),
      atk:
        base_atk + Stats.get_status_modifier(stats, :atk) +
          Stats.get_equipment_modifier(stats, :atk) + weapon_bonus_atk(stats) +
          skill_passive_atk,
      physical_attack: %{
        status_atk: status_atk,
        flat_atk:
          Stats.get_status_modifier(stats, :atk) + Stats.get_equipment_modifier(stats, :atk) -
            hand_attack(stats.right_hand) - hand_attack(stats.left_hand),
        bare_right_atk: bare_hand_atk(stats.right_hand, stats, :weapon_atk),
        bare_left_atk: bare_hand_atk(stats.left_hand, stats, :left_weapon_atk),
        mastery_atk: passive_atk,
        weapon_mastery_atk: Passives.weapon_mastery_atk(stats),
        left_weapon_mastery_atk: Passives.weapon_mastery_atk(stats, left_weapon_type(stats)),
        star_atk: star_atk,
        left_star_atk: forged_star_damage(stats.worn_items, :left_hand),
        weapon_research_atk: Passives.atk_bonus_of(stats, BsWeaponresearch),
        hilt_binding_atk: Passives.atk_bonus_of(stats, BsHiltbinding),
        str: values.str,
        dex: values.dex
      },
      matk_min: matk_min,
      matk_max: matk_max,
      matk: matk_max,
      heal_matk_min: heal_matk_min,
      heal_matk_max: heal_matk_max,
      def:
        override(
          Stats.get_status_modifier(stats, :def) +
            EquipmentFold.scaled_equipment_def(stats.modifiers.equipment),
          stats,
          :def_override
        ),
      mdef:
        override(
          Stats.get_status_modifier(stats, :mdef) +
            apply_rate(
              Stats.get_equipment_modifier(stats, :mdef),
              max(-100, Stats.get_equipment_modifier(stats, :mdef_rate))
            ),
          stats,
          :mdef_override
        ),
      soft_def: formulas.soft_def(values),
      soft_mdef: soft_magic_defense(stats, formulas.soft_mdef(values)),
      passive_atk: passive_atk,
      hit_rate_bonus_pct: Passives.hit_rate_bonus_pct(stats),
      patk: trait_slots.patk,
      smatk: trait_slots.smatk,
      res: trait_slots.res,
      mres: trait_slots.mres,
      hplus: trait_slots.hplus,
      crate: trait_slots.crate,
      overrefine_band: Stats.get_equipment_modifier(stats, :overrefine_band),
      ignore_size_penalty: Stats.get_status_flag(stats, :ignore_size_penalty),
      max_weapon_damage: Stats.get_status_flag(stats, :max_weapon_damage)
    }

    %{stats | combat_stats: combat_stats}
  end

  # Renewal: (status + weapon MATK) x Mystical Amplification, plus flat
  # equipment and status MATK, then x the MATK rate. Pre-renewal: (status +
  # equipment MATK) x the MATK rate, plus flat status MATK, then x Mystical
  # Amplification.
  defp compose_matk(base, stats) do
    equip_flat = Stats.get_equipment_modifier(stats, :matk)
    status_flat = Stats.get_status_modifier(stats, :matk)
    amp_rate = Stats.get_status_modifier(stats, :base_matk_rate)

    matk_rate =
      Stats.get_equipment_modifier(stats, :matk_rate) +
        Stats.get_status_modifier(stats, :matk_rate)

    case GameMode.mode() do
      :renewal ->
        apply_rate(apply_rate(base, amp_rate) + equip_flat + status_flat, matk_rate)

      :pre_renewal ->
        apply_rate(apply_rate(base + equip_flat, matk_rate) + status_flat, amp_rate)
    end
  end

  defp soft_magic_defense(stats, base) do
    case stats.modifiers do
      %{defense_statuses: %{sc_berserk: _, sc_ska: _}} -> 0
      %{defense_statuses: %{sc_ska: _}} -> 90
      _modifiers -> apply_rate(base, Stats.get_status_modifier(stats, :mdef2_rate))
    end
  end

  defp override(value, stats, key), do: Map.get(stats.modifiers.status_effects, key, value)

  # The item part of a hand's ATK, which the equipment `:atk` total also holds.
  defp hand_attack(nil), do: 0
  defp hand_attack(hand), do: hand.base_atk - hand.bonus_atk + hand.refine_atk

  # bAtk on a hand with no weapon still raises that hand's weapon ATK.
  defp bare_hand_atk(nil, stats, key),
    do: WeaponHand.weapon_atk(0, Stats.get_equipment_modifier(stats, key))

  defp bare_hand_atk(%WeaponHand{}, _stats, _key), do: 0

  defp weapon_bonus_atk(stats) do
    hand_bonus(stats.right_hand) + hand_bonus(stats.left_hand) +
      bare_hand_atk(stats.right_hand, stats, :weapon_atk) +
      bare_hand_atk(stats.left_hand, stats, :left_weapon_atk)
  end

  defp hand_bonus(nil), do: 0
  defp hand_bonus(hand), do: hand.bonus_atk

  defp calculate_critical(
         base_rate,
         passive_critical,
         flat_critical,
         critical_rate,
         right_hand
       ) do
    roll_rate =
      (base_rate + passive_critical + flat_critical * 10)
      |> apply_critical_rate(critical_rate)
      |> apply_katar_critical(right_hand)

    {div(roll_rate, 10), roll_rate}
  end

  defp apply_critical_rate(critical, rate), do: div(critical * (100 + rate), 100)

  defp apply_katar_critical(critical, %WeaponHand{subtype: :katar}), do: critical * 2
  defp apply_katar_critical(critical, _right_hand), do: critical

  # A two-handed weapon is the right hand's only; the left hand's Star Crumbs
  # come from a weapon worn in the left hand alone.
  @spec forged_star_damage([map()], :right_hand | :left_hand) :: non_neg_integer()
  defp forged_star_damage(worn_items, hand) do
    Enum.reduce(worn_items, 0, fn item, damage ->
      with true <- star_hand(EquipLocation.bitmask_to_location_atoms(item.equip)) == hand,
           {:ok, %ItemCraft{kind: :forged} = craft} <- ItemCraft.from_map(item.craft) do
        damage + ItemCraft.star_damage(craft)
      else
        _unforged_or_other_slot -> damage
      end
    end)
  end

  defp star_hand(locations) do
    cond do
      :right_hand in locations -> :right_hand
      :left_hand in locations -> :left_hand
      true -> nil
    end
  end

  # The left hand's weapon type: its own weapon, or for a two-handed weapon the
  # same type, which then occupies both hands.
  defp left_weapon_type(%Stats{left_hand: %WeaponHand{subtype: subtype}}), do: subtype
  defp left_weapon_type(stats), do: equipped_weapon_type(stats)

  defp calculate_trait_slots(stats, formulas, values) do
    bonuses = %{
      patk: Stats.get_status_modifier(stats, :patk) + Stats.get_equipment_modifier(stats, :patk),
      smatk:
        Stats.get_status_modifier(stats, :smatk) + Stats.get_equipment_modifier(stats, :smatk),
      res: Stats.get_status_modifier(stats, :res) + Stats.get_equipment_modifier(stats, :res),
      mres: Stats.get_status_modifier(stats, :mres) + Stats.get_equipment_modifier(stats, :mres),
      hplus:
        Stats.get_status_modifier(stats, :hplus) + Stats.get_equipment_modifier(stats, :hplus),
      crate:
        Stats.get_status_modifier(stats, :crit_rate) +
          Stats.get_equipment_modifier(stats, :crit_rate)
    }

    formulas.trait_slots(values, bonuses)
  end

  defp formula_values(stats) do
    %{
      str: Stats.get_effective_stat(stats, :str),
      agi: Stats.get_effective_stat(stats, :agi),
      vit: Stats.get_effective_stat(stats, :vit),
      int: Stats.get_effective_stat(stats, :int),
      dex: Stats.get_effective_stat(stats, :dex),
      luk: Stats.get_effective_stat(stats, :luk),
      pow: Stats.get_effective_stat(stats, :pow),
      sta: Stats.get_effective_stat(stats, :sta),
      wis: Stats.get_effective_stat(stats, :wis),
      spl: Stats.get_effective_stat(stats, :spl),
      con: Stats.get_effective_stat(stats, :con),
      crt: Stats.get_effective_stat(stats, :crt),
      base_level: stats.progression.base_level
    }
  end

  defp equipped_weapon_type(%Stats{right_hand: %WeaponHand{subtype: subtype}}), do: subtype
  defp equipped_weapon_type(%Stats{equipment: equipment}), do: Stats.weapon_type(equipment)

  # Only what the worn items, ammunition and combos give of a stat adds to the
  # maximum HP or SP: not what their cards, options, a pet or a temporary card do.
  defp equipment_primary_stat_bonus(stats, stat_name) do
    Stats.get_equipment_modifier(stats, stat_name) +
      Stats.get_equipment_modifier(stats, :all_stats) -
      Stats.card_bonus(stats, stat_name)
  end

  @doc """
  Calculates ASPD under the active ruleset.

  Renewal takes the quicken maximum, conditionally adds Assassin Cross, then
  applies the Berserk/Madness floor. Classic adds the strongest Berserk/Madness
  percentage after its quicken maximum. Ordinary flat and rate bonuses remain
  additive outside those groups.
  """
  @spec calculate_aspd(Stats.t()) :: integer()
  def calculate_aspd(%Stats{} = stats) do
    weapon_atom = equipped_weapon_type(stats)

    case AvailableJobs.job_id_to_name(stats.progression.job_id) do
      {:ok, job_name} ->
        weapon_delay = get_weapon_aspd(job_name, weapon_atom)

        weapon_delay =
          if Stats.shield?(stats.equipment) do
            apply_shield_penalty(weapon_delay, job_name)
          else
            weapon_delay
          end

        inputs = %{
          agi: Stats.get_effective_stat(stats, :agi),
          dex: Stats.get_effective_stat(stats, :dex),
          weapon_delay: weapon_delay,
          left_weapon_delay: left_weapon_delay(stats, job_name),
          ranged?: weapon_atom in @ranged_weapons,
          flat_bonus:
            aspd_status_flat_bonus(stats) + Stats.get_equipment_modifier(stats, :aspd) +
              Passives.aspd_bonus(stats),
          rate_bonus: aspd_percent_bonus(stats),
          penalty_rate: aspd_penalty_rate(stats),
          max_aspd: AttackSpeed.max_aspd(stats.progression.job_id)
        }

        Mechanics.player_formulas().aspd(inputs)

      err ->
        raise "Failed to get job name for ASPD calculation: #{inspect(err)}"
    end
  end

  # Classic Comfort competes with quicken in thousandths, before rounding motion.
  defp aspd_penalty_rate(stats) do
    penalty = Stats.get_status_modifier(stats, :aspd_penalty_rate)
    quicken = 10 * Stats.get_status_modifier(stats, :aspd_rate_max)
    comfort = Stats.get_status_modifier(stats, :comfort_rate)
    penalty - max(0, comfort - quicken)
  end

  defp aspd_status_flat_bonus(stats) do
    quicken = Stats.get_status_modifier(stats, :aspd_fixed_max)
    song = Stats.get_status_modifier(stats, :aspd_assncross)
    quicken = if quicken < song, do: quicken + song, else: quicken
    strongest = Stats.get_status_modifier(stats, :aspd_rate_strongest)
    group = if GameMode.mode() == :renewal, do: max(quicken, strongest), else: 0

    group + Stats.get_status_modifier(stats, :aspd)
  end

  defp left_weapon_delay(
         %Stats{right_hand: %WeaponHand{}, left_hand: %WeaponHand{subtype: subtype}},
         job_name
       ),
       do: get_weapon_aspd(job_name, subtype)

  defp left_weapon_delay(_stats, _job_name), do: nil

  defp get_job_stats_for_level(job_name, base_level) do
    case JobManagement.get_base_stats_for_level(job_name, base_level) do
      {:ok, base_stats} ->
        base_stats

      _ ->
        raise "Failed to get job stats for level #{base_level} of job #{job_name}"
    end
  end

  defp calculate_max_hp(base_hp, effective_vit, pool_class, stats) do
    inputs = %{
      base_hp: base_hp,
      vit: effective_vit,
      equipment_vit: equipment_primary_stat_bonus(stats, :vit),
      flat_bonus: get_hp_bonus_flat(stats),
      equipment_rate:
        Stats.get_equipment_modifier(stats, :max_hp_rate) +
          Stats.get_status_modifier(stats, :max_hp_equip_rate),
      modifier_rate: Stats.get_status_modifier(stats, :max_hp_rate)
    }

    Mechanics.player_formulas().max_hp(Map.merge(inputs, pool_class))
  end

  defp calculate_max_sp(base_sp, effective_int, pool_class, stats) do
    inputs = %{
      base_sp: base_sp,
      int: effective_int,
      equipment_int: equipment_primary_stat_bonus(stats, :int),
      flat_bonus: get_sp_bonus_flat(stats),
      equipment_rate:
        Stats.get_equipment_modifier(stats, :max_sp_rate) +
          Stats.get_status_modifier(stats, :max_sp_equip_rate),
      item_rate: Stats.get_status_modifier(stats, :max_sp_item_rate),
      modifier_rate:
        Stats.get_status_modifier(stats, :max_sp_rate) + stats.modifiers.passive.max_sp_rate
    }

    Mechanics.player_formulas().max_sp(Map.merge(inputs, pool_class))
  end

  # Percentage bonuses that accumulate as a delta off 100 (`bAtkRate`,
  # `bMatkRate`). Zero is the common case and must be exact, not a float round-trip.
  @spec apply_rate(integer(), number()) :: integer()
  defp apply_rate(value, 0), do: value
  defp apply_rate(value, rate), do: div(value * (100 + rate), 100)

  defp get_weapon_aspd(job_name, weapon_atom) do
    case JobManagement.get_base_aspd(job_name, weapon_atom) do
      {:ok, aspd} ->
        aspd

      _ ->
        raise "Failed to get base ASPD for job #{job_name} and weapon type #{inspect(weapon_atom)}"
    end
  end

  defp apply_shield_penalty(base_aspd, job_name) do
    case JobManagement.get_base_aspd(job_name, :shield) do
      {:ok, shield_penalty} -> base_aspd + shield_penalty
      _ -> base_aspd
    end
  end

  # Equipment stores :aspd_rate as a full rate (100 = neutral), while status
  # effects store a summable percent delta; both feed the formula's speed channel.
  defp aspd_percent_bonus(%Stats{modifiers: modifiers} = stats) do
    equipment_percent = Map.get(modifiers.equipment, :aspd_rate, 100) - 100
    status_percent = Map.get(modifiers.status_effects, :aspd_rate, 0)

    group =
      if GameMode.mode() == :pre_renewal do
        Stats.get_status_modifier(stats, :aspd_rate_max) +
          Stats.get_status_modifier(stats, :aspd_rate_strongest)
      else
        0
      end

    equipment_percent + status_percent + group + Passives.aspd_rate_bonus(stats)
  end

  defp get_hp_bonus_flat(%Stats{} = stats),
    do:
      Stats.get_equipment_modifier(stats, :max_hp) + Stats.get_status_modifier(stats, :max_hp) +
        Passives.max_hp_bonus(stats)

  defp get_sp_bonus_flat(%Stats{} = stats),
    do:
      Stats.get_equipment_modifier(stats, :max_sp) + Stats.get_status_modifier(stats, :max_sp) +
        Passives.max_sp_bonus(stats)
end
