defmodule Aesir.ZoneServer.Config do
  @moduledoc """
  Accessors for zone-server runtime configuration (`config :zone_server, ...`).

  Centralizes tunables that were previously duplicated as per-module constants so
  there is a single source of truth in `config/zone_server/main.exs`.
  """

  alias Aesir.ZoneServer.Unit.Vending

  @default_pet_legacy_formula false
  @default_pet_catch_rate 100
  @default_pet_distance_check 5
  @default_pet_hide_check true
  @default_pet_rename false
  @default_pet_friendly_rate 100
  @default_pet_hungry_delay_rate 100
  @default_pet_equip_required true
  @default_pet_unequip_destroy true
  @default_pet_attack_support false
  @default_pet_damage_support false
  @default_pet_support_min_friendly 900
  @default_pet_status_support false
  @default_pet_support_rate 100
  @default_pet_attack_exp_to_master false
  @default_pet_attack_exp_rate 100
  @default_pet_lv_rate 0
  @default_pet_max_stats 99
  @default_pet_max_atk1 500
  @default_pet_max_atk2 1000
  @default_pet_disable_in_gvg false
  @default_pet_ignore_infinite_def true
  @default_pet_master_dead false
  @default_pet_autofeed_always true
  @default_pet_walk_speed 1
  @default_feature_pet_evolution true
  @default_feature_pet_autofeed true
  @default_feature_pet_autofeed_rate 89
  @default_view_range 20
  @default_vending_rules %{
    max_price: 1_000_000_000,
    allow_over_max: true,
    tax: 500,
    tax_min: 100_000_000,
    show_buyer_name: true
  }
  @default_frost_joker_area_size 14
  @default_max_party 12
  @default_party_share_level 15
  @default_party_even_share_bonus 0
  @default_exp_bonus_attacker 25
  @default_exp_bonus_max_attacker 12
  @default_item_first_get_time 3000
  @default_item_second_get_time 2000
  @default_item_third_get_time 2000
  @default_mvp_item_first_get_time 10_000
  @default_mvp_item_second_get_time 10_000
  @default_mvp_item_third_get_time 2000
  @default_first_attack_loot_bonus 30
  @default_death_penalty_type 1
  @default_death_penalty_base 100
  @default_death_penalty_job 100
  @default_death_penalty_maxlv 0
  @default_zeny_penalty 0
  @default_natural_break_rate 0
  @default_boss_respawn_delay_percentage 100
  @default_boss_respawn_reconcile_on_boot true
  @default_woe_castle_mobs_on_boot true
  @default_monster_class_change_full_recover true
  @default_assist_range 11
  @default_dead_branch_active true
  @default_exp_rate 100
  @default_item_rate 100
  @default_drop_min 1
  @default_drop_max 10_000
  @default_max_base_level 999
  @default_max_job_level 999
  @default_woe_emperium_respawn_ms 500
  @default_woe_castle_release_ms 7000
  @default_woe_schedule [{2, {21, 0}, {23, 0}}, {4, {21, 0}, {23, 0}}, {6, {16, 0}, {18, 0}}]

  @doc "Allow unique character name prefixes for GM movement."
  @spec partial_name_scan?() :: boolean()
  def partial_name_scan?, do: Application.get_env(:zone_server, :partial_name_scan, true)

  @doc "Whether warping a corpse restores restart HP and SP."
  @spec revive_onwarp?() :: boolean()
  def revive_onwarp?, do: Application.get_env(:zone_server, :revive_onwarp, true)

  @doc "Restriction mask for newly muted characters."
  @spec manner_system() :: non_neg_integer()
  def manner_system, do: Application.get_env(:zone_server, :manner_system, 15)

  @doc "Maximum monsters per command, or zero for no limit."
  @spec atcommand_spawn_quantity_limit() :: non_neg_integer()
  def atcommand_spawn_quantity_limit,
    do: Application.get_env(:zone_server, :atcommand_spawn_quantity_limit, 100)

  @doc """
  Player view range: the cell radius a client is told about.

  Used for entity visibility, combat/skill/effect broadcasts, and the radius
  within which a client may acquire an attack or skill target.
  """
  @spec view_range() :: pos_integer()
  def view_range, do: Application.get_env(:zone_server, :view_range, @default_view_range)

  @doc """
  Whether a hit a unit deals in person lands after the attacker's attack motion
  (`true`, the official setting) or at once, as soon as it is calculated.
  """
  @spec delay_battle_damage?() :: boolean()
  def delay_battle_damage?, do: Application.get_env(:zone_server, :delay_battle_damage, true)

  @doc "Percentage of the normal flinch duration shown when a player takes damage."
  @spec player_damage_delay_rate() :: non_neg_integer()
  def player_damage_delay_rate,
    do: Application.get_env(:zone_server, :player_damage_delay_rate, 100)

  @doc "Runtime vending price, listing balance, tax and buyer-name policy."
  @spec vending_rules() :: Vending.rules()
  def vending_rules do
    Map.merge(@default_vending_rules, Application.get_env(:zone_server, :vending_rules, %{}))
  end

  @doc "Whether Comfort and Blessing may ignore the celestial day."
  @spec allow_skill_without_day?() :: boolean()
  def allow_skill_without_day?,
    do: Application.get_env(:zone_server, :allow_skill_without_day, false)

  @doc "Miracle chance per 20,000 before the agility check."
  @spec sg_miracle_skill_ratio() :: non_neg_integer()
  def sg_miracle_skill_ratio, do: Application.get_env(:zone_server, :sg_miracle_skill_ratio, 1)

  @doc "Miracle duration in milliseconds."
  @spec sg_miracle_skill_duration() :: pos_integer()
  def sg_miracle_skill_duration,
    do: Application.get_env(:zone_server, :sg_miracle_skill_duration, 3_600_000)

  @doc "Angel chance per 10,000."
  @spec sg_angel_skill_ratio() :: non_neg_integer()
  def sg_angel_skill_ratio, do: Application.get_env(:zone_server, :sg_angel_skill_ratio, 10)

  @doc "The half-width of Frost Joker's global square around its captured cast origin."
  @spec frost_joker_area_size() :: pos_integer()
  def frost_joker_area_size,
    do:
      Application.get_env(
        :zone_server,
        :frost_joker_area_size,
        @default_frost_joker_area_size
      )

  @doc """
  Maximum number of characters in a party (rAthena `MAX_PARTY`).
  """
  @spec max_party() :: pos_integer()
  def max_party, do: Application.get_env(:zone_server, :max_party, @default_max_party)

  @doc """
  Maximum online-member base-level spread allowed while even-share EXP is
  enabled (rAthena `inter_athena.conf party_share_level`).
  """
  @spec party_share_level() :: pos_integer()
  def party_share_level,
    do: Application.get_env(:zone_server, :party_share_level, @default_party_share_level)

  @doc """
  Percentage bonus applied to pooled EXP per extra party member beyond the
  first when even-share is enabled (rAthena `party.conf party_even_share_bonus`).
  """
  @spec party_even_share_bonus() :: non_neg_integer()
  def party_even_share_bonus,
    do:
      Application.get_env(:zone_server, :party_even_share_bonus, @default_party_even_share_bonus)

  @doc """
  Percentage bonus applied to a damage-based kill-EXP share per additional
  distinct attacker beyond the first (rAthena `battle.conf exp_bonus_attacker`).
  """
  @spec exp_bonus_attacker() :: non_neg_integer()
  def exp_bonus_attacker,
    do: Application.get_env(:zone_server, :exp_bonus_attacker, @default_exp_bonus_attacker)

  @doc """
  Maximum number of attackers counted toward `exp_bonus_attacker/0`'s bonus
  (rAthena `battle.conf exp_bonus_max_attacker`).
  """
  @spec exp_bonus_max_attacker() :: pos_integer()
  def exp_bonus_max_attacker,
    do:
      Application.get_env(
        :zone_server,
        :exp_bonus_max_attacker,
        @default_exp_bonus_max_attacker
      )

  @doc "First loot-owner exclusive pickup window for dropped items, in milliseconds."
  @spec item_first_get_time() :: pos_integer()
  def item_first_get_time,
    do: Application.get_env(:zone_server, :item_first_get_time, @default_item_first_get_time)

  @doc "Additional pickup window for the second loot owner, in milliseconds."
  @spec item_second_get_time() :: pos_integer()
  def item_second_get_time,
    do: Application.get_env(:zone_server, :item_second_get_time, @default_item_second_get_time)

  @doc "Additional pickup window for the third loot owner, in milliseconds."
  @spec item_third_get_time() :: pos_integer()
  def item_third_get_time,
    do: Application.get_env(:zone_server, :item_third_get_time, @default_item_third_get_time)

  @doc "First loot-owner exclusive pickup window for MVP drops, in milliseconds."
  @spec mvp_item_first_get_time() :: pos_integer()
  def mvp_item_first_get_time,
    do:
      Application.get_env(
        :zone_server,
        :mvp_item_first_get_time,
        @default_mvp_item_first_get_time
      )

  @doc "Additional pickup window for the second MVP loot owner, in milliseconds."
  @spec mvp_item_second_get_time() :: pos_integer()
  def mvp_item_second_get_time,
    do:
      Application.get_env(
        :zone_server,
        :mvp_item_second_get_time,
        @default_mvp_item_second_get_time
      )

  @doc "Additional pickup window for the third MVP loot owner, in milliseconds."
  @spec mvp_item_third_get_time() :: pos_integer()
  def mvp_item_third_get_time,
    do:
      Application.get_env(
        :zone_server,
        :mvp_item_third_get_time,
        @default_mvp_item_third_get_time
      )

  @doc "Bonus percentage of total damage credited to a mob's first loot attacker."
  @spec first_attack_loot_bonus() :: non_neg_integer()
  def first_attack_loot_bonus,
    do:
      Application.get_env(
        :zone_server,
        :first_attack_loot_bonus,
        @default_first_attack_loot_bonus
      )

  @doc """
  How a death costs EXP: 0 no penalty, 1 a
  percentage of the exp needed for the next level, 2 a percentage of the exp
  into the current level.
  """
  @spec death_penalty_type() :: 0..2
  def death_penalty_type,
    do: Application.get_env(:zone_server, :death_penalty_type, @default_death_penalty_type)

  @doc """
  Death EXP penalty rate on the base track, in 1/10000 (100 = 1%) of the exp
  needed for the next level (type 1) or of the exp into the level (type 2).
  """
  @spec death_penalty_base() :: non_neg_integer()
  def death_penalty_base,
    do: Application.get_env(:zone_server, :death_penalty_base, @default_death_penalty_base)

  @doc "Death EXP penalty rate on the job track, in 1/10000. See `death_penalty_base/0`."
  @spec death_penalty_job() :: non_neg_integer()
  def death_penalty_job,
    do: Application.get_env(:zone_server, :death_penalty_job, @default_death_penalty_job)

  @doc """
  Whether a character at its max level still loses EXP on death: 0 never,
  1 base, 2 job, 3 both.
  """
  @spec death_penalty_maxlv() :: 0..3
  def death_penalty_maxlv,
    do: Application.get_env(:zone_server, :death_penalty_maxlv, @default_death_penalty_maxlv)

  @doc "Zeny lost on death, in 1/10000 (100 = 1%) of the zeny held. Skipped on `nozenypenalty` maps."
  @spec zeny_penalty() :: non_neg_integer()
  def zeny_penalty, do: Application.get_env(:zone_server, :zeny_penalty, @default_zeny_penalty)

  @doc """
  Natural equipment-break rate rolled on a confirmed hit, in 1/10000 units
  (rAthena `battle.conf equip_natural_break_rate`; 100 = 1%). Default 0 disables
  natural breaking entirely. Collapses rAthena's `equip_self_break_rate` /
  `equip_skill_break_rate` multipliers into a single knob.
  """
  @spec natural_break_rate() :: non_neg_integer()
  def natural_break_rate,
    do: Application.get_env(:zone_server, :natural_break_rate, @default_natural_break_rate)

  @doc """
  Percentage applied to a boss's randomized respawn delay
  (`respawn_time + rand(respawn_variance)`) before the 1000 ms floor. Default
  100 leaves the imported delay unchanged; a value below 100 shortens boss
  respawns, above 100 lengthens them. Not applied to non-boss mobs.
  """
  @spec boss_respawn_delay_percentage() :: pos_integer()
  def boss_respawn_delay_percentage,
    do:
      Application.get_env(
        :zone_server,
        :boss_respawn_delay_percentage,
        @default_boss_respawn_delay_percentage
      )

  @doc "Whether to award MVP to the loot-priority player instead of the highest combat score."
  @spec mvp_to_loot_priority?() :: boolean()
  def mvp_to_loot_priority?, do: Application.get_env(:zone_server, :mvp_to_loot_priority, false)

  @doc "Whether boss spawns leave a tomb on death."
  @spec mvp_tomb_enabled?() :: boolean()
  def mvp_tomb_enabled?, do: Application.get_env(:zone_server, :mvp_tomb_enabled, true)

  @doc "Delay in milliseconds from a boss's death to announcing its tomb to nearby players."
  @spec mvp_tomb_delay() :: non_neg_integer()
  def mvp_tomb_delay, do: Application.get_env(:zone_server, :mvp_tomb_delay, 9_000)

  @doc """
  Whether persisted boss respawn deadlines are reconciled during boot.

  Disabled under test, where the OTP application starts before ExUnit installs
  the Ecto sandbox: a boot-time query would run unsandboxed against the real
  test database and its orphan cleanup would delete rows permanently.
  """
  @spec boss_respawn_reconcile_on_boot?() :: boolean()
  def boss_respawn_reconcile_on_boot?,
    do:
      Application.get_env(
        :zone_server,
        :boss_respawn_reconcile_on_boot,
        @default_boss_respawn_reconcile_on_boot
      )

  @doc """
  Whether castles are populated during the boot map sweep: an unowned castle
  gets its PvE mob pack and its Emperium, an owned one its hired guardians.

  Disabled under test: WoE integration tests boot their own per-test castle
  servers, and populating the boot-global maps from `MapManager`'s sweep would
  spawn duplicate mobs those tests do not expect.
  """
  @spec woe_castle_mobs_on_boot?() :: boolean()
  def woe_castle_mobs_on_boot?,
    do:
      Application.get_env(
        :zone_server,
        :woe_castle_mobs_on_boot,
        @default_woe_castle_mobs_on_boot
      )

  @doc """
  Whether a monster class change fully recovers the new form's HP.

  Enabled by default. Disabled, the new form keeps the pre-change HP
  percentage, never below 1 HP.
  """
  @spec monster_class_change_full_recover?() :: boolean()
  def monster_class_change_full_recover?,
    do:
      Application.get_env(
        :zone_server,
        :monster_class_change_full_recover,
        @default_monster_class_change_full_recover
      )

  @doc "Range in cells of a monster's call for help."
  @spec assist_range() :: 1..32
  def assist_range do
    case Application.get_env(:zone_server, :assist_range, @default_assist_range) do
      range when range in 1..32 -> range
      _ -> @default_assist_range
    end
  end

  @doc """
  Whether a monster summoned from a random group (Dead Branch, Poring Box, ...)
  starts aggressive (rAthena `dead_branch_active`).

  Enabled by default. Enabled, the summon holds `SC_MODECHANGE` adding the
  aggressive, can-move, can-attack and angry modes.
  """
  @spec dead_branch_active?() :: boolean()
  def dead_branch_active?,
    do: Application.get_env(:zone_server, :dead_branch_active, @default_dead_branch_active)

  @doc "Server base-EXP rate multiplier as a percentage (100 = 1x). Scales mob-kill base EXP."
  @spec base_exp_rate() :: non_neg_integer()
  def base_exp_rate, do: Application.get_env(:zone_server, :base_exp_rate, @default_exp_rate)

  @doc "Server job-EXP rate multiplier as a percentage (100 = 1x). Scales mob-kill job EXP."
  @spec job_exp_rate() :: non_neg_integer()
  def job_exp_rate, do: Application.get_env(:zone_server, :job_exp_rate, @default_exp_rate)

  @doc "Server MVP-EXP rate multiplier as a percentage (100 = 1x). Scales MVP bonus EXP."
  @spec mvp_exp_rate() :: non_neg_integer()
  def mvp_exp_rate, do: Application.get_env(:zone_server, :mvp_exp_rate, @default_exp_rate)

  @doc "Server quest/script-EXP rate multiplier as a percentage (100 = 1x). Scales `getexp` grants."
  @spec quest_exp_rate() :: non_neg_integer()
  def quest_exp_rate, do: Application.get_env(:zone_server, :quest_exp_rate, @default_exp_rate)

  @doc "Guild-EXP rate multiplier as a percentage (100 = 1x). Scales taxed member contributions."
  @spec guild_exp_rate() :: non_neg_integer()
  def guild_exp_rate, do: Application.get_env(:zone_server, :guild_exp_rate, @default_exp_rate)

  @doc "Maximum per-position guild EXP tax, as a percentage of member base EXP."
  @spec guild_exp_limit() :: non_neg_integer()
  def guild_exp_limit, do: Application.get_env(:zone_server, :guild_exp_limit, 50)

  @doc "Whether guild auras also buff the guild master (excluded by default)."
  @spec guild_aura_affects_master() :: boolean()
  def guild_aura_affects_master,
    do: Application.get_env(:zone_server, :guild_aura_affects_master, false)

  @doc """
  Maps a broad item type to its drop-rate category
  (`:common | :heal | :use | :equip | :card`), following rAthena's classification.
  """
  @spec drop_category(atom()) :: :common | :heal | :use | :equip | :card
  def drop_category(:healing), do: :heal
  def drop_category(type) when type in [:usable, :cash], do: :use
  def drop_category(type) when type in [:weapon, :armor, :pet_armor], do: :equip
  def drop_category(:card), do: :card
  def drop_category(_type), do: :common

  @doc """
  Drop-rate multiplier for a category as a percentage (100 = 1x). Categories are
  the `drop_category/1` values plus `:mvp` and `:treasure`.
  """
  @spec item_drop_rate(:common | :heal | :use | :equip | :card | :mvp | :treasure) ::
          non_neg_integer()
  def item_drop_rate(:heal), do: rate(:item_rate_heal)
  def item_drop_rate(:use), do: rate(:item_rate_use)
  def item_drop_rate(:equip), do: rate(:item_rate_equip)
  def item_drop_rate(:card), do: rate(:item_rate_card)
  def item_drop_rate(:mvp), do: rate(:item_rate_mvp)
  def item_drop_rate(:treasure), do: rate(:item_rate_treasure)
  def item_drop_rate(_common), do: rate(:item_rate_common)

  @doc """
  Per-category drop-rate floor and ceiling `{min, max}` in 1/10000 units, applied
  after the category rate multiplier and the level penalty.
  """
  @spec item_drop_bounds(:common | :heal | :use | :equip | :card | :mvp | :treasure) ::
          {pos_integer(), pos_integer()}
  def item_drop_bounds(:heal), do: bounds(:item_drop_heal_min, :item_drop_heal_max)
  def item_drop_bounds(:use), do: bounds(:item_drop_use_min, :item_drop_use_max)
  def item_drop_bounds(:equip), do: bounds(:item_drop_equip_min, :item_drop_equip_max)
  def item_drop_bounds(:card), do: bounds(:item_drop_card_min, :item_drop_card_max)
  def item_drop_bounds(:mvp), do: bounds(:item_drop_mvp_min, :item_drop_mvp_max)
  def item_drop_bounds(:treasure), do: bounds(:item_drop_treasure_min, :item_drop_treasure_max)
  def item_drop_bounds(_common), do: bounds(:item_drop_common_min, :item_drop_common_max)

  @doc """
  Absolute base-level ceiling enforced on top of each job's own max level table.
  The effective cap is `min(job_table_max, this)`.
  """
  @spec max_base_level() :: pos_integer()
  def max_base_level,
    do: Application.get_env(:zone_server, :max_base_level, @default_max_base_level)

  @doc """
  Absolute job-level ceiling enforced on top of each job's own max level table.
  The effective cap is `min(job_table_max, this)`.
  """
  @spec max_job_level() :: pos_integer()
  def max_job_level,
    do: Application.get_env(:zone_server, :max_job_level, @default_max_job_level)

  @doc """
  Delay before a captured castle's Emperium respawns during the siege, in
  milliseconds.
  """
  @spec woe_emperium_respawn_ms() :: pos_integer()
  def woe_emperium_respawn_ms,
    do:
      Application.get_env(
        :zone_server,
        :woe_emperium_respawn_ms,
        @default_woe_emperium_respawn_ms
      )

  @doc """
  Delay between a disbanded guild losing its castle and the castle being
  announced abandoned and repopulated as unowned, in milliseconds.
  """
  @spec woe_castle_release_ms() :: non_neg_integer()
  def woe_castle_release_ms,
    do: Application.get_env(:zone_server, :woe_castle_release_ms, @default_woe_castle_release_ms)

  @doc """
  Weekly WoE auto start/stop windows, as `{day, {h, m}, {h, m}}` tuples where
  `day` is the ISO weekday (1 = Monday, 7 = Sunday). A window is active from
  its start time (inclusive) until its stop time (exclusive); a stop at or
  before the start wraps past midnight. Consumed by
  `Woe.Scheduler.desired_state/2`.
  """
  @spec woe_schedule() :: [{1..7, {0..23, 0..59}, {0..23, 0..59}}]
  def woe_schedule,
    do: Application.get_env(:zone_server, :woe_schedule, @default_woe_schedule)

  @doc """
  Minimum GM level for chat-room privileges: joining a private room without its
  password, and immunity from being kicked by a room owner.
  """
  @spec chat_room_gm_level() :: non_neg_integer()
  def chat_room_gm_level, do: Application.get_env(:zone_server, :chat_room_gm_level, 60)

  @doc "Whether to use the legacy pet catch formula."
  @spec pet_legacy_formula?() :: boolean()
  def pet_legacy_formula?,
    do: Application.get_env(:zone_server, :pet_legacy_formula, @default_pet_legacy_formula)

  @doc "Pet catch rate as a percentage."
  @spec pet_catch_rate() :: integer()
  def pet_catch_rate,
    do: Application.get_env(:zone_server, :pet_catch_rate, @default_pet_catch_rate)

  @doc "Maximum catch distance in cells; zero disables the check."
  @spec pet_distance_check() :: integer()
  def pet_distance_check,
    do: Application.get_env(:zone_server, :pet_distance_check, @default_pet_distance_check)

  @doc "Whether hiding prevents catching pets."
  @spec pet_hide_check?() :: boolean()
  def pet_hide_check?,
    do: Application.get_env(:zone_server, :pet_hide_check, @default_pet_hide_check)

  @doc "Whether pets can be renamed more than once."
  @spec pet_rename?() :: boolean()
  def pet_rename?, do: Application.get_env(:zone_server, :pet_rename, @default_pet_rename)

  @doc "Pet intimacy gain from feeding as a percentage."
  @spec pet_friendly_rate() :: integer()
  def pet_friendly_rate,
    do: Application.get_env(:zone_server, :pet_friendly_rate, @default_pet_friendly_rate)

  @doc "Pet hunger delay rate as a percentage."
  @spec pet_hungry_delay_rate() :: integer()
  def pet_hungry_delay_rate,
    do: Application.get_env(:zone_server, :pet_hungry_delay_rate, @default_pet_hungry_delay_rate)

  @doc "Whether pet equipment is required for pet skills."
  @spec pet_equip_required?() :: boolean()
  def pet_equip_required?,
    do: Application.get_env(:zone_server, :pet_equip_required, @default_pet_equip_required)

  @doc "Whether to destroy pet equipment when inventory has no space."
  @spec pet_unequip_destroy?() :: boolean()
  def pet_unequip_destroy?,
    do: Application.get_env(:zone_server, :pet_unequip_destroy, @default_pet_unequip_destroy)

  @doc "Whether pets attack when their master attacks."
  @spec pet_attack_support?() :: boolean()
  def pet_attack_support?,
    do: Application.get_env(:zone_server, :pet_attack_support, @default_pet_attack_support)

  @doc "Whether pets attack when their master takes damage."
  @spec pet_damage_support?() :: boolean()
  def pet_damage_support?,
    do: Application.get_env(:zone_server, :pet_damage_support, @default_pet_damage_support)

  @doc "Minimum pet intimacy required for support."
  @spec pet_support_min_friendly() :: integer()
  def pet_support_min_friendly,
    do:
      Application.get_env(
        :zone_server,
        :pet_support_min_friendly,
        @default_pet_support_min_friendly
      )

  @doc "Whether pets use skills."
  @spec pet_status_support?() :: boolean()
  def pet_status_support?,
    do: Application.get_env(:zone_server, :pet_status_support, @default_pet_status_support)

  @doc "Pet battle support rate as a percentage."
  @spec pet_support_rate() :: integer()
  def pet_support_rate,
    do: Application.get_env(:zone_server, :pet_support_rate, @default_pet_support_rate)

  @doc "Whether the master receives experience from pet damage."
  @spec pet_attack_exp_to_master?() :: boolean()
  def pet_attack_exp_to_master?,
    do:
      Application.get_env(
        :zone_server,
        :pet_attack_exp_to_master,
        @default_pet_attack_exp_to_master
      )

  @doc "Experience rate from pet attacks as a percentage."
  @spec pet_attack_exp_rate() :: integer()
  def pet_attack_exp_rate,
    do: Application.get_env(:zone_server, :pet_attack_exp_rate, @default_pet_attack_exp_rate)

  @doc "Pet level as a percentage of master level; zero disables leveling."
  @spec pet_lv_rate() :: integer()
  def pet_lv_rate, do: Application.get_env(:zone_server, :pet_lv_rate, @default_pet_lv_rate)

  @doc "Maximum pet stats when pet leveling is enabled."
  @spec pet_max_stats() :: integer()
  def pet_max_stats, do: Application.get_env(:zone_server, :pet_max_stats, @default_pet_max_stats)

  @doc "Maximum minimum pet attack when pet leveling is enabled."
  @spec pet_max_atk1() :: integer()
  def pet_max_atk1, do: Application.get_env(:zone_server, :pet_max_atk1, @default_pet_max_atk1)

  @doc "Maximum maximum pet attack when pet leveling is enabled."
  @spec pet_max_atk2() :: integer()
  def pet_max_atk2, do: Application.get_env(:zone_server, :pet_max_atk2, @default_pet_max_atk2)

  @doc "Whether pets are disabled during guild wars."
  @spec pet_disable_in_gvg?() :: boolean()
  def pet_disable_in_gvg?,
    do: Application.get_env(:zone_server, :pet_disable_in_gvg, @default_pet_disable_in_gvg)

  @doc "Whether fixed pet skill damage ignores infinite defense."
  @spec pet_ignore_infinite_def?() :: boolean()
  def pet_ignore_infinite_def?,
    do:
      Application.get_env(
        :zone_server,
        :pet_ignore_infinite_def,
        @default_pet_ignore_infinite_def
      )

  @doc "Whether pets continue attacking when their master is dead."
  @spec pet_master_dead?() :: boolean()
  def pet_master_dead?,
    do: Application.get_env(:zone_server, :pet_master_dead, @default_pet_master_dead)

  @doc "Whether autofeed notices ignore the client setting."
  @spec pet_autofeed_always?() :: boolean()
  def pet_autofeed_always?,
    do: Application.get_env(:zone_server, :pet_autofeed_always, @default_pet_autofeed_always)

  @doc "Pet walk speed mode: master, default, or mob database."
  @spec pet_walk_speed() :: integer()
  def pet_walk_speed,
    do: Application.get_env(:zone_server, :pet_walk_speed, @default_pet_walk_speed)

  @doc "Whether pet evolution is enabled."
  @spec feature_pet_evolution?() :: boolean()
  def feature_pet_evolution?,
    do: Application.get_env(:zone_server, :feature_pet_evolution, @default_feature_pet_evolution)

  @doc "Whether pet autofeeding is enabled."
  @spec feature_pet_autofeed?() :: boolean()
  def feature_pet_autofeed?,
    do: Application.get_env(:zone_server, :feature_pet_autofeed, @default_feature_pet_autofeed)

  @doc "Hunger threshold for pet autofeeding."
  @spec feature_pet_autofeed_rate() :: integer()
  def feature_pet_autofeed_rate,
    do:
      Application.get_env(
        :zone_server,
        :feature_pet_autofeed_rate,
        @default_feature_pet_autofeed_rate
      )

  defp rate(key), do: Application.get_env(:zone_server, key, @default_item_rate)

  defp bounds(min_key, max_key) do
    {Application.get_env(:zone_server, min_key, @default_drop_min),
     Application.get_env(:zone_server, max_key, @default_drop_max)}
  end
end
