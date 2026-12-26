defmodule Aesir.ZoneServer.Mmo.Skill.Passive do
  @moduledoc """
  Capability behaviour for passive skills.

  A skill opts into this capability by declaring `@behaviour Skill.Passive` and
  implementing only the channels it participates in. All three callbacks are
  optional; `Skill.Passives` aggregates every learned passive and folds the
  channels each one implements (the rest are treated as no-ops).
  """

  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @typedoc """
  Context passed to passive callbacks, describing the player's current state
  relevant for passive skill computations.

  `learned_skills` carries every skill at its *effective* level (learned or
  equipment-granted, whichever is higher), as in the reference, so a passive
  term that reads another skill sees granted levels.
  """
  @type ctx :: %{
          optional(:character_id) => integer() | nil,
          weapon_type: atom(),
          base_level: pos_integer(),
          job_level: non_neg_integer(),
          job_id: non_neg_integer() | nil,
          max_hp: pos_integer(),
          max_sp: pos_integer(),
          vit: non_neg_integer(),
          int: non_neg_integer(),
          riding: boolean(),
          learned_skills: %{integer() => non_neg_integer()},
          statuses_active?: boolean(),
          taekwon_rest?: boolean()
        }

  @doc "Returns a flat ATK bonus contributed by this passive at the given level."
  @callback atk_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns the right-hand dual-wield damage rate percentage."
  @callback right_hand_damage_rate(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns the left-hand dual-wield damage rate percentage."
  @callback left_hand_damage_rate(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns the Katar secondary damage rate percentage."
  @callback katar_secondary_rate(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat critical bonus in rAthena tenths contributed by this passive at the given level."
  @callback critical_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat FLEE bonus contributed by this passive at the given level."
  @callback flee_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat DEX bonus contributed by this passive at the given level."
  @callback dex_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat STR bonus contributed by this passive at the given level."
  @callback str_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat HIT bonus contributed by this passive at the given level."
  @callback hit_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns the multiplicative hit-rate bonus percentage."
  @callback hit_rate_bonus_pct(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat attack-range bonus contributed by this passive at the given level."
  @callback range_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat max-weight bonus contributed by this passive at the given level."
  @callback max_weight_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat ASPD bonus contributed by this passive at the given level."
  @callback aspd_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Percent attack-speed rate bonus (classic ASPD model) while the passive applies."
  @callback aspd_rate_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat INT bonus contributed by this passive at the given level."
  @callback int_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat max HP bonus contributed by this passive at the given level."
  @callback max_hp_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a flat max SP bonus contributed by this passive at the given level."
  @callback max_sp_bonus(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns a MaxSP rate bonus contributed by this passive at the given level."
  @callback max_sp_rate_bonus(level :: pos_integer(), ctx()) :: integer()

  @typedoc "A lethal blow the holder dealt, as announced by the dying mob."
  @type kill_context :: %{
          kill_bf: :melee | :ranged | :magic,
          skill_id: integer() | nil,
          mob_level: non_neg_integer()
        }

  @doc "Returns the flat SP granted to the holder for a kill it landed."
  @callback kill_sp_gain(level :: pos_integer(), kill_context()) :: non_neg_integer()

  @doc """
  Returns a skill SP cost rate delta contributed by this passive at the given
  level. Negative values make skills cheaper; it sums with the status and
  equipment SP cost rates.
  """
  @callback sp_cost_rate(level :: pos_integer(), ctx()) :: integer()

  @doc """
  Returns a percent bonus applied to the base natural SP regen amount, as a
  separate multiplier before the status and equipment SP regen rates.
  """
  @callback sp_regen_rate(level :: pos_integer(), ctx()) :: integer()

  @doc "Returns the zeny cost reduction percentage contributed by this passive."
  @callback zeny_cost_reduction(level :: pos_integer(), ctx()) :: non_neg_integer()

  @doc "Returns the normal-hit item-steal chance contributed by this passive."
  @callback steal_proc(level :: pos_integer(), ctx :: map()) :: %{
              optional(:chance_permille) => non_neg_integer()
            }

  @doc "Returns the NPC shop buy discount percentage contributed by this passive."
  @callback shop_discount_pct(level :: pos_integer(), ctx :: map()) :: non_neg_integer()

  @doc "Returns the hidden movement speed rate percentage contributed by this passive."
  @callback hidden_move_speed(level :: pos_integer(), ctx :: map()) :: non_neg_integer()

  @doc """
  Returns the procs this passive triggers on a normal attack at the given level.

  Aggregated by `Skill.Passives.attack_procs/1` and queried in the normal-attack
  path. A `:multi_hit` value of `n` delivers the basic attack as `n` hits;
  `:chance` (1-100) is the percent chance the multi-hit rolls, defaulting to 100
  (always) when absent. `:hit_bonus` applies only when the proc succeeds.
  `:critical` permits the proc to crit, mirroring its skill DB Critical damage
  flag; absent or false suppresses criticals only on a successful proc.
  """
  @callback attack_proc(level :: pos_integer(), ctx()) :: %{
              optional(:multi_hit) => pos_integer(),
              optional(:chance) => 1..100,
              optional(:hit_bonus) => non_neg_integer(),
              optional(:critical) => boolean()
            }

  @typedoc """
  Immutable description of a confirmed ordinary (non-skill) player weapon hit,
  passed to `after_normal_hit` callbacks.

  Carries the target identity and the target position captured before the hit
  landed, so a target killed or despawned by the swing cannot erase them.
  """
  @type hit_context :: %{
          target_type: :mob | :player,
          target_id: pos_integer(),
          position: {integer(), integer()}
        }

  @doc """
  Runs after a player's confirmed ordinary weapon hit.

  Called exactly once per successful primary basic-attack swing, after the hit
  has landed. Never called for misses, perfect dodge, attack replacements,
  skill attacks, skill-unit attacks, or secondary splash hits. The return
  value is ignored; implementations act on their own (e.g. message-passing to
  the owning sessions).
  """
  @callback after_normal_hit(player_state :: PlayerState.t(), hit :: hit_context()) :: :ok

  @typedoc "A complete normal-attack replacement selected before hit calculation."
  @type attack_replacement :: :normal | {:skill_attack, keyword(), atom()}

  @doc "Returns a replacement for the pending normal attack, or `:normal`."
  @callback attack_replacement(level :: pos_integer(), ctx()) :: attack_replacement()

  @doc "Returns a map of regen contributions from this passive at the given level."
  @callback regen_contribution(level :: pos_integer(), ctx()) ::
              %{
                optional(:skill_hp_regen) => integer(),
                optional(:skill_sp_regen) => integer(),
                optional(:sitting_hp_regen) => integer(),
                optional(:sitting_sp_regen) => integer(),
                optional(:allow_while_moving) => boolean()
              }

  @doc """
  Returns a skill rider to apply after `target_skill` is used, or `:none` if
  this passive does not modify the given skill.
  """
  @callback skill_rider(
              target_skill :: atom(),
              target_skill_level :: pos_integer(),
              passive_level :: pos_integer(),
              ctx()
            ) :: :none | {:apply_status, atom(), keyword()}

  @optional_callbacks atk_bonus: 2,
                      right_hand_damage_rate: 2,
                      left_hand_damage_rate: 2,
                      katar_secondary_rate: 2,
                      critical_bonus: 2,
                      flee_bonus: 2,
                      dex_bonus: 2,
                      str_bonus: 2,
                      hit_bonus: 2,
                      hit_rate_bonus_pct: 2,
                      aspd_rate_bonus: 2,
                      range_bonus: 2,
                      max_weight_bonus: 2,
                      aspd_bonus: 2,
                      int_bonus: 2,
                      max_hp_bonus: 2,
                      max_sp_bonus: 2,
                      max_sp_rate_bonus: 2,
                      kill_sp_gain: 2,
                      sp_cost_rate: 2,
                      sp_regen_rate: 2,
                      zeny_cost_reduction: 2,
                      steal_proc: 2,
                      shop_discount_pct: 2,
                      hidden_move_speed: 2,
                      attack_proc: 2,
                      attack_replacement: 2,
                      after_normal_hit: 2,
                      regen_contribution: 2,
                      skill_rider: 4
end
