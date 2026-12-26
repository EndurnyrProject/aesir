defmodule Aesir.ZoneServer.Unit.Homunculus.HomunculusState do
  @moduledoc """
  Durable Homunculus gameplay state with its active world snapshot.

  The owning `PlayerSession` keeps this struct in its aggregate state. Runtime
  timer and movement bookkeeping belongs to `Runtime`, not this snapshot.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Homunculus.Ai.Config
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats

  @behaviour Unit

  @type lifecycle :: :active | :rested | :dead
  @type action_state :: :idle | :moving | :attacking | :casting | :dead
  @type race :: :demi_human | :brute | :formless
  @type movement_state :: :standing | :moving

  @regen_stats [:hp_regen_rate, :sp_regen_rate, :hp_regen_tick_rate, :sp_regen_tick_rate]
  @living_actions [:idle, :moving, :attacking, :casting]
  @type base_stats :: %{
          str: integer(),
          agi: integer(),
          vit: integer(),
          int: integer(),
          dex: integer(),
          luk: integer()
        }
  @type combat_stats :: %{
          atk: integer(),
          atk_min: integer(),
          atk_max: integer(),
          def: integer(),
          soft_def: integer(),
          hit: integer(),
          flee: integer(),
          perfect_dodge: integer(),
          critical: integer(),
          matk: integer(),
          matk_min: integer(),
          matk_max: integer(),
          mdef: integer(),
          soft_mdef: integer(),
          hp_regen_rate: integer(),
          sp_regen_rate: integer(),
          hp_regen_tick_rate: integer(),
          sp_regen_tick_rate: integer()
        }

  typedstruct enforce: true do
    field :id, pos_integer()
    field :owner_character_id, pos_integer()
    field :owner_session_pid, pid() | nil, default: nil
    field :class_id, pos_integer()
    field :name, String.t()
    field :rename_available, boolean(), default: true
    field :lifecycle, lifecycle(), default: :rested
    field :level, pos_integer(), default: 1
    field :exp, non_neg_integer(), default: 0
    field :skill_points, non_neg_integer(), default: 0
    field :hp, non_neg_integer(), default: 0
    field :max_hp, non_neg_integer(), default: 0
    field :raw_max_hp, non_neg_integer() | nil, default: nil
    field :sp, non_neg_integer(), default: 0
    field :max_sp, non_neg_integer(), default: 0
    field :raw_max_sp, non_neg_integer() | nil, default: nil
    field :str, integer(), default: 0
    field :raw_str, integer() | nil, default: nil
    field :agi, integer(), default: 0
    field :raw_agi, integer() | nil, default: nil
    field :vit, integer(), default: 0
    field :raw_vit, integer() | nil, default: nil
    field :int, integer(), default: 0
    field :raw_int, integer() | nil, default: nil
    field :dex, integer(), default: 0
    field :raw_dex, integer() | nil, default: nil
    field :luk, integer(), default: 0
    field :raw_luk, integer() | nil, default: nil
    field :hunger, non_neg_integer(), default: 32
    field :intimacy_hundredths, non_neg_integer(), default: 2_100
    field :active_remaining_ms, non_neg_integer(), default: 1_800_000
    field :learned_skills, %{optional(integer()) => pos_integer()}, default: %{}
    field :cooldowns, map(), default: %{}
    field :ai_config, Config.t()
    field :world_gid, pos_integer() | nil, default: nil
    field :map_name, String.t() | nil, default: nil
    field :x, integer() | nil, default: nil
    field :y, integer() | nil, default: nil
    field :dir, 0..7, default: 0
    field :action_state, action_state(), default: :idle
    field :movement_state, movement_state(), default: :standing
    field :standby?, boolean(), default: false
    field :target, Ref.t() | nil, default: nil
    # Monotonic ms, 0 when none: until when a cast holds its walk, and its skills.
    field :walk_delay_until, integer(), default: 0
    field :act_delay_until, integer(), default: 0
    field :casting, map() | nil, default: nil
    field :race, race(), default: :formless
    field :element, {Unit.entity_element(), pos_integer()}, default: {:neutral, 1}
    field :size, Unit.entity_size(), default: :medium
    field :attack_range, pos_integer(), default: 1
    field :attack_delay_ms, pos_integer(), default: 500
    field :raw_attack_delay_ms, pos_integer() | nil, default: nil
    field :owner_walk_speed, pos_integer(), default: 150

    field :combat_stats, combat_stats(),
      default: %{
        atk: 0,
        atk_min: 0,
        atk_max: 0,
        def: 0,
        soft_def: 0,
        hit: 0,
        flee: 0,
        perfect_dodge: 0,
        critical: 0,
        matk: 0,
        matk_min: 0,
        matk_max: 0,
        mdef: 0,
        soft_mdef: 0,
        hp_regen_rate: 0,
        sp_regen_rate: 0,
        hp_regen_tick_rate: 0,
        sp_regen_tick_rate: 0
      }
  end

  @doc "Holds the Homunculus's walk for `duration` ms, never shortening a hold under way."
  @spec apply_walk_delay(t(), non_neg_integer(), integer()) :: t()
  def apply_walk_delay(%__MODULE__{walk_delay_until: 0} = state, duration, now),
    do: %{state | walk_delay_until: now + duration}

  def apply_walk_delay(%__MODULE__{walk_delay_until: until} = state, duration, now),
    do: %{state | walk_delay_until: max(until, now + duration)}

  @doc "Whether a walk delay still holds the Homunculus at the monotonic `now`."
  @spec walk_delayed?(t(), integer()) :: boolean()
  def walk_delayed?(%__MODULE__{walk_delay_until: 0}, _now), do: false
  def walk_delayed?(%__MODULE__{walk_delay_until: until}, now), do: until > now

  @doc "Cuts the hold on skill use to the walk delay, as a unit leaving its map does."
  @spec release_skills(t()) :: t()
  def release_skills(%__MODULE__{} = state),
    do: %{state | act_delay_until: state.walk_delay_until}

  @doc "Whether the delay of an earlier cast lets the Homunculus use a skill at the monotonic `now`."
  @spec act_ready?(t(), integer()) :: boolean()
  def act_ready?(%__MODULE__{act_delay_until: 0}, _now), do: true
  def act_ready?(%__MODULE__{act_delay_until: until}, now), do: now >= until

  @doc "Returns the Homunculus race for status and combat calculations."
  @impl Unit
  @spec get_race(t()) :: Unit.entity_race()
  def get_race(%__MODULE__{race: race}), do: race

  @doc "Returns the Homunculus defensive element and level."
  @impl Unit
  @spec get_element(t()) :: {Unit.entity_element(), integer()}
  def get_element(%__MODULE__{element: element}), do: element

  @doc "Returns whether the Homunculus has boss immunity."
  @impl Unit
  @spec is_boss?(t()) :: boolean()
  def is_boss?(%__MODULE__{}), do: false

  @doc "Returns the Homunculus size for combat calculations."
  @impl Unit
  @spec get_size(t()) :: Unit.entity_size()
  def get_size(%__MODULE__{size: size}), do: size

  @doc "Returns base, resource, and derived combat values for formulas."
  @impl Unit
  @spec get_stats(t()) :: map()
  def get_stats(%__MODULE__{} = state) do
    state
    |> base_stats()
    |> Map.merge(state.combat_stats)
    |> Map.merge(%{
      total_stats: base_stats(state),
      base_level: state.level,
      job_level: 1,
      hp: state.hp,
      max_hp: state.max_hp,
      sp: state.sp,
      max_sp: state.max_sp
    })
  end

  @doc "Returns the standard entity information map for the active snapshot."
  @impl Unit
  @spec get_entity_info(t()) :: map()
  def get_entity_info(%__MODULE__{} = state) do
    Unit.build_entity_info(__MODULE__, state)
    |> Map.put(:entity_type, :homunculus)
  end

  @doc "Returns the transient world identity for an active Homunculus."
  @impl Unit
  @spec get_unit_id(t()) :: integer()
  def get_unit_id(%__MODULE__{world_gid: world_gid}) when is_integer(world_gid) and world_gid > 0,
    do: world_gid

  @doc "Returns the Homunculus unit type."
  @impl Unit
  @spec get_unit_type(t()) :: :homunculus
  def get_unit_type(%__MODULE__{}), do: :homunculus

  @doc "Returns the owning player session process."
  @impl Unit
  @spec get_process_pid(t()) :: pid() | nil
  def get_process_pid(%__MODULE__{owner_session_pid: pid}), do: pid

  @doc "Returns Homunculus-specific status immunities."
  @impl Unit
  @spec get_custom_immunities(t()) :: [atom()]
  def get_custom_immunities(%__MODULE__{}), do: []

  @doc "Returns whether this is an active, living Homunculus snapshot."
  @impl Unit
  @spec living?(t()) :: boolean()
  def living?(%__MODULE__{lifecycle: :active, action_state: action_state, hp: hp})
      when action_state in @living_actions and is_integer(hp) and hp > 0,
      do: true

  def living?(%__MODULE__{}), do: false

  @doc "Returns whether this is a dead, resurrection-targetable Homunculus."
  @impl Unit
  @spec corpse?(t()) :: boolean()
  def corpse?(%__MODULE__{lifecycle: :dead, action_state: :dead, hp: 0}), do: true
  def corpse?(%__MODULE__{}), do: false

  @doc "Builds the typed combatant view, attributing social and rewards to the owner."
  @impl Unit
  @spec to_combatant(t()) :: Combatant.t()
  def to_combatant(%__MODULE__{} = state) do
    Combatant.new!(%{
      unit_id: get_unit_id(state),
      unit_type: :homunculus,
      social_root: {:player, state.owner_character_id},
      reward_root: {:player, state.owner_character_id},
      base_stats: struct!(BaseStats, base_stats(state)),
      combat_stats: struct!(CombatStats, Map.drop(state.combat_stats, @regen_stats)),
      max_hp: state.max_hp,
      max_sp: state.max_sp,
      homunculus_class_id: state.class_id,
      progression: %{base_level: state.level, job_level: 1},
      element: state.element,
      race: state.race,
      size: state.size,
      weapon: %{type: :fist, element: elem(state.element, 0), size: state.size},
      attack_range: state.attack_range,
      attack_delay_ms: state.attack_delay_ms,
      amotion: state.attack_delay_ms,
      dmotion: Combatant.damage_motion(state.agi),
      position: {state.x, state.y},
      map_name: state.map_name,
      class: :normal,
      equip_modifiers: %{},
      cast_defense_reduction: Catalog.cast_defense_reduction(cast_skill(state))
    })
  end

  defp cast_skill(%__MODULE__{casting: %{skill_id: id}}), do: id
  defp cast_skill(%__MODULE__{}), do: nil

  defp base_stats(%__MODULE__{} = state) do
    Map.take(Map.from_struct(state), [:str, :agi, :vit, :int, :dex, :luk])
  end
end
