defmodule Aesir.ZoneServer.Unit.Mob.MobState do
  @moduledoc """
  Represents the state of a mob entity in the game world.
  Implements the Entity behaviour for status effect calculations.
  Similar to PlayerState but for monsters with AI and combat capabilities.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItem
  alias Aesir.ZoneServer.Mmo.Mechanics
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.HitStop
  alias Aesir.ZoneServer.Unit.Mob.Calculated
  alias Aesir.ZoneServer.Unit.Mob.Stats
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.Stats.BaseStats
  alias Aesir.ZoneServer.Unit.Stats.CombatStats

  @behaviour Aesir.ZoneServer.Unit

  @typedoc """
  The mob skill state: `:berserk`/`:angry` attack (angry when aggressive),
  `:rush`/`:follow` chase (follow when aggressive), `:idle`, `:walk` (random
  walk), `:loot` and `:dead`.
  """
  @type skill_state :: :idle | :walk | :loot | :dead | :berserk | :angry | :rush | :follow
  @type movement_state :: :standing | :moving | :returning

  @typedoc "One typed contributor's cumulative damage and its hit-time reward owner."
  @type typed_contribution() :: %{
          contributor: Ref.t(),
          source_type: atom(),
          reward_owner_id: integer() | nil,
          damage: non_neg_integer(),
          first_hit_order: non_neg_integer()
        }

  @typedoc "Reward contribution for one character and contributor class, in first-entry order."
  @type contribution() :: %{
          contributor: Ref.t(),
          source_type: atom(),
          reward_owner_id: pos_integer(),
          contributor_class: :normal | :homunculus | :pet,
          damage: non_neg_integer(),
          damage_tanked: non_neg_integer()
        }

  @typedoc "The attack type and skill of an attacker's last damaging hit."
  @type hit_record() :: {:melee | :ranged | :magic, integer() | nil}

  @typedoc "A live monster instance: identity, movement, AI, combat and lifecycle state."
  typedstruct enforce: true do
    # Core identification
    field :instance_id, integer()
    field :mob_id, integer()
    field :level, non_neg_integer() | nil, default: nil
    field :mob_data, MobDefinition.t()
    field :base, Calculated.t() | nil, default: nil
    field :calculated, Calculated.t() | nil, default: nil
    field :spawn_ref, MobSpawn.t()
    field :process_pid, pid() | nil, default: nil

    # Position & Movement
    field :x, integer()
    field :y, integer()
    field :map_name, String.t()
    field :dir, integer(), default: 0

    # Movement state machine
    field :movement_state, movement_state(), default: :standing
    field :walk_path, list(), default: []
    field :walk_delay_until, integer(), default: 0
    # Where a move request made while walking redirects the walk once the
    # pending step lands.
    field :walk_target, {integer(), integer()} | nil, default: nil
    # The step the walk scheduled last, read by the hit stop (`HitStop`).
    field :pending_step, HitStop.step(), default: nil
    # An escape walk that damage cannot stop; it ends when the walk does.
    field :can_escape, boolean(), default: false
    # Whether the walk paths in a straight line (diagonal first) instead of
    # around obstacles, for its start and every re-path.
    field :walk_easy, boolean(), default: false
    # Consecutive walk steps an icewall cell held the mob on; any step taken
    # resets it. Read only by the walk for now.
    field :walk_fail_count, non_neg_integer(), default: 0
    # The script NPC whose trigger area the mob last fired `OnTouchNPC` for
    # (the source's areanpc_id); cleared on a step onto a cell outside every
    # NPC trigger and warp area.
    field :areanpc_id, non_neg_integer() | nil, default: nil
    # A chase walk (the source's attack_continue): entering its path puts the
    # mob in its rush state before the first cell's skill check.
    field :chase_walk, boolean(), default: false
    # The end (ms) of the fake cast bar a monster shows while it moves, kept
    # until Speed Up ends it.
    field :trickcasting, integer() | nil, default: nil

    # AI state
    field :skill_state, skill_state(), default: :idle
    # Whether the mob is in its aggressive (angry) mode: set from the angry
    # mode on every entry into a non-attack, non-chase state, cleared by an
    # attacked event, a provoke and a search that finds a target in attack
    # range. Picks `:angry`/`:follow` over `:berserk`/`:rush` in `set_state/2`.
    field :aggressive, boolean(), default: false
    # The target of the mob's standing attack order and the time (ms) its
    # attack timer fires; set when the AI orders an attack, cleared when it
    # stops attacking (target unlock, chase start, a refused order).
    field :attack_target, Ref.t() | nil, default: nil
    field :attack_timer_at, integer() | nil, default: nil
    # Whether the attack order is a single swing ordered from outside the AI
    # (a counter) rather than a continuing attack; slaves do not follow it.
    field :single_attack, boolean(), default: false
    # The unit or floor item the mob is walking to, and the monotonic time (ms)
    # a chase walk held by the walk delay resumes at.
    field :chase_target, Ref.t() | {:item, pos_integer()} | nil, default: nil
    field :chase_resume_at, integer() | nil, default: nil
    # The unit whose provoke last locked the mob's target; a lock onto any
    # other unit clears it.
    field :provoke_flag, Ref.t() | nil, default: nil
    # The skill of the mob's last cast, until its next swing (the `afterskill`
    # condition).
    field :last_skill_id, integer() | nil, default: nil
    # The AI does not start a random walk before this time (ms).
    field :next_walktime, integer() | nil, default: nil
    # The last think (ms) at which the mob could move; an immobile mob unlocks
    # its target 2 s after it.
    field :last_canmove, integer() | nil, default: nil
    # The last think (ms) that ran the periodic skill check in a non-attack state.
    field :last_skillcheck, integer() | nil, default: nil
    # The players that have had the mob in their active range since it was
    # placed on its map; a mob no player has spotted neither wanders nor uses
    # idle skills under the lazy AI.
    field :spotted_by, MapSet.t(integer()), default: MapSet.new()
    field :ai_awake, boolean(), default: true
    field :ai_timer_ref, reference() | nil, default: nil
    # The cell the mob actually spawned on.
    field :spawn_point, {integer(), integer()} | nil, default: nil
    field :target_ref, Ref.t() | nil, default: nil
    field :loot_target_id, pos_integer() | nil, default: nil
    field :looted_items, [GroundItem.t()], default: []
    # The pending attacked event: the retaliation target of the last landed hit
    # (and of the last "norm" hit, a normal attack on the mob in its attack
    # state from within its attack range + 1), consumed by the next AI think.
    field :attacked_ref, Ref.t() | nil, default: nil
    field :norm_attacked_ref, Ref.t() | nil, default: nil
    # Rude attacks counted by the AI's target-change step; the `rudeattacked`
    # skill condition reads it.
    field :attacked_count, non_neg_integer(), default: 0
    # Per-skill cooldown gate: `skill_id => expires_at` in the same
    # millisecond timestamp domain as the melee `last_attack_time` delay. The
    # `casting` map (`%{row: row, complete_at: ms, timer_ref: ref}`) marks an
    # in-progress cast; `timer_ref` is the pending `{:casting, :complete}` timer
    # so an interruption can cancel it. `master_id` links a summoned slave back
    # to its summoner's instance id.
    field :skill_cooldowns, %{optional(integer()) => integer()}, default: %{}
    field :casting, map() | nil, default: nil
    field :taekwon_combo, TaekwonCombo.t() | nil, default: nil
    field :master_id, integer() | nil, default: nil
    field :last_linktime, integer(), default: 0
    field :can_summon, boolean(), default: false
    field :owner_player_id, integer() | nil, default: nil
    # The summon class a player-owned monster belongs to (`:sphere`, `:flora`).
    # It selects which spawn-time stat adjustments apply and whether the summon
    # lends its master's equipment procs to its attacks.
    field :summon_kind, atom() | nil, default: nil
    field :guild_id, non_neg_integer(), default: 0
    field :no_exp, boolean(), default: false
    field :no_drops, boolean(), default: false
    # True until the first AI tick after spawn has run skill selection; that
    # tick selects with the `:spawn` event so `onspawn` rows can fire.
    field :spawn_tick_pending?, boolean(), default: true
    field :last_ai_tick, integer() | nil, default: nil
    field :aggro_list, map(), default: %{}
    field :aggro_order, [integer()], default: []
    field :typed_aggro_list, %{optional(Ref.t()) => typed_contribution()}, default: %{}
    field :typed_aggro_order, [Ref.t()], default: []
    field :contributions, [contribution()], default: []
    field :last_action_time, integer() | nil, default: nil
    field :act_delay_until, integer() | nil, default: nil
    field :last_attack_time, integer() | nil, default: nil
    # The (absolute) time (ms) an established attack delay ends. A delay is
    # stamped when it starts, so a later attack-speed change cannot move it.
    field :attack_delay_until, integer() | nil, default: nil
    # The AI does not think before this time (ms): after an attack or a cast's
    # end it rests for its attack motion.
    field :next_think_at, integer() | nil, default: nil

    # Combat state
    field :hp, integer()
    field :sp, integer()
    field :is_dead, boolean(), default: false
    field :reborn, boolean(), default: false
    field :tomb_killer, String.t() | nil, default: nil

    # Spatial awareness
    field :view_range, integer(), default: 12
    field :visible_entities, MapSet.t(), default: %MapSet{}

    # Lifecycle
    field :spawned_at, integer()
    field :last_damage_time, integer() | nil, default: nil
    field :respawn_delay, integer(), default: 0
    field :deferred_epoch, non_neg_integer(), default: 0
    field :warmth, map() | nil, default: nil

    # Status effects
    field :status_effects, map(), default: %{}

    # Skill interaction flags
    field :stolen_from, boolean(), default: false
    field :coin_stolen, boolean(), default: false

    # Attack-type of recent damaging hits, keyed by the typed attacker ref
    # (e.g. `{:player, id}` / the raw attacker id form the combat path uses).
    # Written just before each hit is applied so the death path can read the
    # killing blow's classification (`:melee | :ranged | :magic`) to grant the
    # attacker's on-kill HP/SP gain equipment bonuses. Keyed by attacker so
    # simultaneous attackers never read each other's classification.
    field :last_hit_types, %{optional(term()) => hit_record()}, default: %{}

    # OnMyMobDead owner event (rAthena): a raw "Name::OnLabel" ref threaded
    # through from the summoning op's `event:` opt, resolved only at death
    # time. `nil` for every ordinary spawn -- exactly today's behavior.
    field :owner_event, String.t() | nil, default: nil

    # The display name a script spawn gave the monster (rAthena `md->name`);
    # `nil` shows the current form's database Name.
    field :name, String.t() | nil, default: nil
  end

  # rAthena copies a spawn name into a `char[NAME_LENGTH]` buffer (23 bytes + NUL).
  @name_max_bytes 23
  @damage_log_limit 20

  @doc """
  Creates a new mob state instance.
  """
  @spec new(integer(), MobDefinition.t(), MobSpawn.t(), String.t(), integer(), integer()) :: t()
  def new(instance_id, mob_data, spawn_ref, map_name, x, y) do
    current_time = System.system_time(:second)

    state = %__MODULE__{
      instance_id: instance_id,
      mob_id: mob_data.id,
      level: mob_data.level,
      mob_data: mob_data,
      spawn_ref: spawn_ref,
      map_name: map_name,
      x: x,
      y: y,
      spawn_point: {x, y},
      hp: max(mob_data.hp, 1),
      sp: mob_data.sp,
      spawned_at: current_time,
      last_ai_tick: current_time,
      status_effects: %{},
      view_range: mob_data.skill_range,
      respawn_delay: spawn_ref.respawn_time,
      aggressive: :angry in (mob_data.modes || [])
    }

    base = Stats.base(state)
    %{state | base: base, calculated: base, sp: base.max_sp}
  end

  @doc "The runtime level, which can differ from the current form's database level."
  @spec get_level(t()) :: non_neg_integer()
  def get_level(%__MODULE__{level: level}) when is_integer(level), do: level
  def get_level(%__MODULE__{mob_data: data}), do: data.level

  @impl Aesir.ZoneServer.Unit
  def get_race(%__MODULE__{mob_data: mob_data}) do
    mob_data.race
  end

  @impl Aesir.ZoneServer.Unit
  def get_element(%__MODULE__{calculated: %Calculated{def_ele: element, ele_lv: level}}) do
    {element, level}
  end

  def get_element(%__MODULE__{mob_data: %{element: element}}), do: element

  @doc "The monster class the mob runs as, from its calculated mode."
  @spec monster_class(t()) :: MobMode.class()
  def monster_class(%__MODULE__{calculated: %Calculated{class: class}}), do: class
  def monster_class(%__MODULE__{mob_data: %{modes: modes}}), do: MobMode.class(modes || [])
  def monster_class(%__MODULE__{}), do: :normal

  @doc "The monster's calculated mode atoms."
  @spec modes(t()) :: [atom()]
  def modes(%__MODULE__{} = state), do: mode_atoms(state)

  @doc "Whether the monster's calculated mode includes `mode`."
  @spec mode?(t(), atom()) :: boolean()
  def mode?(%__MODULE__{} = state, mode), do: mode in mode_atoms(state)

  @impl Aesir.ZoneServer.Unit
  def is_boss?(%__MODULE__{} = mob_state), do: monster_class(mob_state) == :boss

  @doc "Whether the monster resists being knocked back: the knockback-immune mode."
  @impl Aesir.ZoneServer.Unit
  def knockback_immune?(%__MODULE__{calculated: %Calculated{mode: mode}}),
    do: :knockback_immune in MobMode.from_mask(mode)

  def knockback_immune?(%__MODULE__{}), do: false

  @doc """
  Whether the monster is status-immune (MD_STATUSIMMUNE): the boss, guardian
  and battlefield classes.
  """
  @spec status_immune?(t()) :: boolean()
  def status_immune?(%__MODULE__{calculated: %Calculated{mode: mode}}),
    do: :status_immune in MobMode.from_mask(mode)

  def status_immune?(%__MODULE__{}), do: false

  @doc "Whether the monster has detector mode, seeing through Hiding and Cloaking."
  @spec detector?(t()) :: boolean()
  def detector?(%__MODULE__{calculated: %Calculated{mode: mode}}),
    do: :detector in MobMode.from_mask(mode)

  def detector?(%__MODULE__{}), do: false

  @impl Aesir.ZoneServer.Unit
  def get_size(%__MODULE__{mob_data: mob_data}) do
    mob_data.size
  end

  @impl Aesir.ZoneServer.Unit
  def get_stats(%__MODULE__{calculated: calculated} = mob) do
    # The status-effect view of a mob: published primary stats, vitals, level
    # and the calculated combat numbers. Derived combat stats live in
    # `to_combatant/1`.
    %{
      str: calculated.str,
      agi: calculated.agi,
      vit: calculated.vit,
      int: calculated.int,
      dex: calculated.dex,
      luk: calculated.luk,
      # A mob carries no job, equipment or allocated split: its stats are calculated.
      total_stats: primary_stats(calculated),
      base_level: get_level(mob),
      job_level: 1,
      hp: mob.hp,
      max_hp: calculated.max_hp,
      sp: mob.sp,
      max_sp: calculated.max_sp,
      atk: calculated.batk,
      matk: calculated.matk_max,
      def: calculated.def,
      mdef: calculated.mdef
    }
  end

  @spec primary_stats(map()) :: %{atom() => integer()}
  defp primary_stats(stats) do
    %{
      str: stats.str,
      agi: stats.agi,
      vit: stats.vit,
      int: stats.int,
      dex: stats.dex,
      luk: stats.luk
    }
  end

  @impl Aesir.ZoneServer.Unit
  def get_entity_info(%__MODULE__{} = mob) do
    Unit.build_entity_info(__MODULE__, mob)
    |> Map.put(:entity_type, :mob)
  end

  @impl Aesir.ZoneServer.Unit
  def get_process_pid(%__MODULE__{process_pid: pid}), do: pid

  @impl Aesir.ZoneServer.Unit
  def get_unit_id(%__MODULE__{instance_id: instance_id}) do
    instance_id
  end

  @impl Aesir.ZoneServer.Unit
  def get_unit_type(_mob) do
    :mob
  end

  @impl Aesir.ZoneServer.Unit
  def get_custom_immunities(%__MODULE__{} = mob) do
    modes = mode_atoms(mob)
    immunities = if :status_immune in modes, do: [:status_immune], else: []

    immunities =
      if :plant in modes do
        # Plant-type mobs are immune to many status effects
        [:stun, :freeze, :stone, :sleep | immunities]
      else
        immunities
      end

    immunities =
      if :undead in modes do
        # Undead mobs have special immunities
        [:blessing, :increase_agi, :decrease_agi | immunities]
      else
        immunities
      end

    immunities
  end

  @impl Aesir.ZoneServer.Unit
  def living?(%__MODULE__{is_dead: false, hp: hp}) when is_integer(hp) and hp > 0, do: true
  def living?(%__MODULE__{}), do: false

  @impl Aesir.ZoneServer.Unit
  def corpse?(%__MODULE__{}), do: false

  defp owner_root(%__MODULE__{owner_player_id: owner}) when is_integer(owner),
    do: {:player, owner}

  defp owner_root(%__MODULE__{}), do: nil

  @impl Aesir.ZoneServer.Unit
  def to_combatant(%__MODULE__{} = mob_state) do
    mob_data = mob_state.mob_data
    calculated = mob_state.calculated
    {heal_matk_min, heal_matk_max} = heal_matk(mob_state, calculated)
    owner_root = owner_root(mob_state)

    Combatant.new!(%{
      unit_id: mob_state.instance_id,
      unit_type: :mob,
      social_root: owner_root || {:mob, mob_state.instance_id},
      master_root: owner_root,
      reward_root: nil,
      summon_kind: mob_state.summon_kind,
      guild_id: mob_state.guild_id,
      base_stats: %BaseStats{
        str: calculated.str,
        agi: calculated.agi,
        vit: calculated.vit,
        int: calculated.int,
        dex: calculated.dex,
        luk: calculated.luk
      },
      combat_stats: %CombatStats{
        hit: calculated.hit,
        flee: calculated.flee,
        perfect_dodge: calculated.flee2,
        def: calculated.def,
        soft_def: calculated.def2,
        atk: calculated.batk,
        atk_min: min(calculated.watk_min, calculated.watk_max),
        atk_max: calculated.watk_max,
        matk: calculated.matk_max,
        matk_min: calculated.matk_min,
        matk_max: calculated.matk_max,
        heal_matk_min: heal_matk_min,
        heal_matk_max: heal_matk_max,
        mdef: calculated.mdef,
        soft_mdef: calculated.mdef2,
        ignore_size_penalty: false,
        max_weapon_damage: false
      },
      max_hp: calculated.max_hp,
      max_sp: calculated.max_sp,
      progression: %{
        base_level: get_level(mob_state),
        job_level: 1
      },
      element: {calculated.def_ele, calculated.ele_lv},
      race: calculated.race,
      race2: mob_data.race_groups,
      size: calculated.size,
      weapon: %{
        type: :fist,
        element: calculated.attack_element,
        size: calculated.size
      },
      attack_range: mob_data.attack_range,
      attack_delay_ms: get_attack_delay(mob_state),
      amotion: get_attack_motion(mob_state),
      dmotion: calculated.dmotion,
      position: {mob_state.x, mob_state.y},
      map_name: mob_state.map_name,
      class: calculated.class,
      status_immune: status_immune?(mob_state),
      detector: detector?(mob_state),
      ignore_modes:
        Enum.filter(MobMode.from_mask(calculated.mode), &(&1 in Combatant.ignore_modes())),
      monster_id: mob_state.mob_id,
      proc_owner_id: proc_owner_id(mob_state),
      equip_modifiers: %{},
      cast_defense_reduction: Catalog.cast_defense_reduction(timed_cast_skill(mob_state))
    })
  end

  # Only a cast whose bar runs counts: a cast pinned at its start before its
  # timer is armed, or one with no cast time, has none.
  defp timed_cast_skill(%__MODULE__{casting: %{row: %{skill_id: id}, timer_ref: ref}})
       when is_reference(ref),
       do: id

  defp timed_cast_skill(%__MODULE__{}), do: nil

  # A player-owned summon attacks with its master's equipment procs. Monster
  # classes the reference excludes lend nothing, and `summon_kind` is nil for
  # every ordinary spawn.
  defp proc_owner_id(%__MODULE__{summon_kind: kind, owner_player_id: owner})
       when is_atom(kind) and is_integer(owner),
       do: owner

  defp proc_owner_id(%__MODULE__{}), do: nil

  # Renewal Heal adds the database MATK on top of the base bounds again, as
  # weapon MATK with no variance for a monster. The bounds come from the
  # calculated INT and the runtime level, never from the amplified cached MATK band.
  defp heal_matk(mob_state, calculated) do
    data = %{mob_state.mob_data | level: get_level(mob_state)}
    {minimum, maximum} = Mechanics.mob_formulas().magic_attack_bounds(data, calculated.int)
    {minimum + mob_state.mob_data.matk, maximum + mob_state.mob_data.matk}
  end

  # State Management Functions

  @doc """
  Sets the process PID for this mob state.
  """
  @spec set_process_pid(t(), pid()) :: t()
  def set_process_pid(%__MODULE__{} = state, pid) when is_pid(pid) do
    %{state | process_pid: pid}
  end

  @doc """
  Tags this mob state with an OnMyMobDead owner event ref (rAthena
  "Name::OnLabel"), resolved only when the mob dies.
  """
  @spec set_owner_event(t(), String.t() | nil) :: t()
  def set_owner_event(%__MODULE__{} = state, owner_event) do
    %{state | owner_event: owner_event}
  end

  @doc """
  Sets the monster's display name from the script spawn's name argument
  (`monster`), resolving special names as in the reference.

  `"--en--"` shows the form's database Name and `"--ja--"` its JapaneseName
  (the Name when it has none). Any other name is capped at 23 bytes, the
  `NAME_LENGTH` buffer rAthena copies it into. `nil` leaves the name unchanged.
  """
  @spec set_name(t(), String.t() | nil) :: t()
  def set_name(%__MODULE__{} = state, nil), do: state
  def set_name(%__MODULE__{} = state, "--en--"), do: %{state | name: nil}

  def set_name(%__MODULE__{mob_data: mob_data} = state, "--ja--"),
    do: %{state | name: mob_data.japanese_name || mob_data.name}

  def set_name(%__MODULE__{} = state, name) when is_binary(name),
    do: %{state | name: cap_name(name)}

  @doc "The name players see for the monster: its spawn name, else its form's database Name."
  @spec display_name(t()) :: String.t()
  def display_name(%__MODULE__{name: nil, mob_data: mob_data}), do: mob_data.name
  def display_name(%__MODULE__{name: name}), do: name

  # Keeps whole graphemes so a cut never leaves invalid UTF-8 on the wire.
  defp cap_name(name) when byte_size(name) <= @name_max_bytes, do: name

  defp cap_name(name) do
    name
    |> String.graphemes()
    |> Enum.reduce_while("", fn grapheme, acc ->
      capped = acc <> grapheme
      if byte_size(capped) <= @name_max_bytes, do: {:cont, capped}, else: {:halt, acc}
    end)
  end

  @doc "Advances the generation used to invalidate deferred work."
  @spec advance_deferred_epoch(t()) :: t()
  def advance_deferred_epoch(%__MODULE__{deferred_epoch: epoch} = state) do
    %{state | deferred_epoch: epoch + 1}
  end

  @doc """
  Updates position and handles movement state transitions.
  """
  @spec update_position(t(), integer(), integer()) :: t()
  def update_position(%__MODULE__{} = state, new_x, new_y) do
    %{state | x: new_x, y: new_y}
  end

  @doc """
  Sets a movement path and starts moving.
  """
  @spec set_path(t(), [{integer(), integer()}]) :: t()
  def set_path(%__MODULE__{} = state, path) when is_list(path) do
    if path != [] do
      %{
        state
        | walk_path: path,
          movement_state: :moving
      }
    else
      %{
        state
        | walk_path: path,
          movement_state: :standing
      }
    end
  end

  @doc """
  Stops movement and clears the path.
  """
  @spec stop_movement(t()) :: t()
  def stop_movement(%__MODULE__{} = state) do
    %{
      state
      | walk_path: [],
        movement_state: :standing,
        walk_target: nil,
        walk_easy: false,
        chase_walk: false,
        pending_step: nil
    }
  end

  @spec apply_walk_delay(t(), non_neg_integer(), integer()) :: t()
  def apply_walk_delay(%__MODULE__{} = state, duration, now) do
    %{
      state
      | walk_delay_until: max(active_walk_delay(state.walk_delay_until, now), now + duration)
    }
  end

  @spec walk_delayed?(t(), integer()) :: boolean()
  def walk_delayed?(%__MODULE__{walk_delay_until: 0}, _now), do: false
  def walk_delayed?(%__MODULE__{walk_delay_until: until}, now), do: until > now

  defp active_walk_delay(0, now), do: now
  defp active_walk_delay(until, _now), do: until

  @doc """
  Sets the skill state: an attack state (`:berserk`/`:angry`) or a chase state
  (`:rush`/`:follow`) resolves to its angry form when the mob is aggressive;
  any other state first resets `aggressive` from the angry mode.
  """
  @spec set_state(t(), skill_state()) :: t()
  def set_state(%__MODULE__{aggressive: aggressive} = state, attack)
      when attack in [:berserk, :angry],
      do: %{state | skill_state: if(aggressive, do: :angry, else: :berserk)}

  def set_state(%__MODULE__{aggressive: aggressive} = state, chase)
      when chase in [:rush, :follow],
      do: %{state | skill_state: if(aggressive, do: :follow, else: :rush)}

  def set_state(%__MODULE__{} = state, skill_state)
      when skill_state in [:idle, :walk, :loot, :dead] do
    %{state | skill_state: skill_state, aggressive: :angry in mode_atoms(state)}
  end

  # The mode bits a status can alter live in the calculated snapshot, never in
  # the immutable form definition.
  defp mode_atoms(%__MODULE__{calculated: %Calculated{mode: mode}}),
    do: MobMode.from_mask(mode)

  defp mode_atoms(%__MODULE__{mob_data: %{modes: modes}}), do: modes || []
  defp mode_atoms(%__MODULE__{}), do: []

  @doc """
  Resets the mob as it leaves its map for a warp: the attack and chase orders,
  the attacked event and the spotting players are dropped, its attack and walk
  delays end and the mob goes idle. Its target, and the norm attacked event,
  stay.
  """
  @spec leave_map(t()) :: t()
  def leave_map(%__MODULE__{} = state) do
    %{
      stop_attack(set_state(state, :idle))
      | chase_target: nil,
        chase_resume_at: nil,
        attacked_ref: nil,
        spotted_by: MapSet.new(),
        last_attack_time: nil,
        attack_delay_until: nil,
        walk_delay_until: 0
    }
  end

  @doc "Whether the mob is in a chase state."
  @spec chasing?(t()) :: boolean()
  def chasing?(%__MODULE__{skill_state: skill_state}), do: skill_state in [:rush, :follow]

  @doc "Whether the mob's attack timer is armed."
  @spec attacking?(t()) :: boolean()
  def attacking?(%__MODULE__{attack_timer_at: at}), do: at != nil

  @doc "Records the continuing attack order on `target_ref`."
  @spec set_attack_target(t(), Ref.t()) :: t()
  def set_attack_target(%__MODULE__{} = state, target_ref),
    do: %{state | attack_target: target_ref, single_attack: false}

  @doc "Arms the attack timer to fire at `at` (ms)."
  @spec arm_attack_timer(t(), integer()) :: t()
  def arm_attack_timer(%__MODULE__{} = state, at), do: %{state | attack_timer_at: at}

  @doc "Drops the standing attack order and its timer."
  @spec stop_attack(t()) :: t()
  def stop_attack(%__MODULE__{} = state),
    do: %{state | attack_target: nil, attack_timer_at: nil, single_attack: false}

  @doc """
  Sets the combat target.
  """
  @spec set_target(t(), Ref.t() | integer() | nil) :: t()
  def set_target(%__MODULE__{} = state, target_id) when is_integer(target_id),
    do: %{state | target_ref: {:player, target_id}}

  def set_target(%__MODULE__{} = state, target_ref), do: %{state | target_ref: target_ref}

  @doc """
  Stores an attacked event: `attacker_ref` becomes the pending attacker (and the
  norm attacker when `norm?`), and the mob leaves its aggressive mode; its
  skill state stays as it is until it next changes.
  """
  @spec set_attacked(t(), Ref.t(), boolean()) :: t()
  def set_attacked(%__MODULE__{} = state, attacker_ref, norm?) do
    norm_ref = if norm?, do: attacker_ref, else: state.norm_attacked_ref
    %{state | attacked_ref: attacker_ref, norm_attacked_ref: norm_ref, aggressive: false}
  end

  @doc "The mob's skill state."
  @spec skill_state(t()) :: skill_state()
  def skill_state(%__MODULE__{skill_state: skill_state}), do: skill_state

  @doc "Clears the pending attacked event."
  @spec clear_attacked(t()) :: t()
  def clear_attacked(%__MODULE__{} = state),
    do: %{state | attacked_ref: nil, norm_attacked_ref: nil}

  @doc """
  Records the attack-type classification and skill id (`nil` for a basic
  attack) of an incoming hit, keyed by its attacker, so the death path can grant
  the killer the matching on-kill HP/SP gains. Overwrites any prior entry for
  the same attacker.
  """
  @spec note_hit_type(t(), term(), :melee | :ranged | :magic, integer() | nil) :: t()
  def note_hit_type(%__MODULE__{last_hit_types: types} = state, attacker, bf, skill_id) do
    %{state | last_hit_types: Map.put(types, attacker, {bf, skill_id})}
  end

  @doc """
  Returns the recorded attack-type classification of `attacker`'s most recent
  hit, or `:other` when none was recorded (no gain-eligible blow).
  """
  @spec hit_type(t(), term()) :: :melee | :ranged | :magic | :other
  def hit_type(%__MODULE__{last_hit_types: types}, attacker) do
    case Map.get(types, attacker) do
      {bf, _skill_id} -> bf
      nil -> :other
    end
  end

  @doc """
  Returns the skill id of `attacker`'s most recent recorded hit, or `nil` for a
  basic attack or when none was recorded.
  """
  @spec hit_skill(t(), term()) :: integer() | nil
  def hit_skill(%__MODULE__{last_hit_types: types}, attacker) do
    case Map.get(types, attacker) do
      {_bf, skill_id} -> skill_id
      nil -> nil
    end
  end

  @doc """
  Records the per-skill cooldown gate: stores `expires_at` for `skill_id`.
  `expires_at` is a millisecond timestamp in the same domain the caller uses
  for `skill_ready?/3`, following `Aesir.ZoneServer.Mmo.Skill.Cooldown`'s
  clock-agnostic lazy-comparison model (no time is read here).
  """
  @spec put_skill_cooldown(t(), integer(), integer()) :: t()
  def put_skill_cooldown(%__MODULE__{skill_cooldowns: cooldowns} = state, skill_id, expires_at) do
    %{state | skill_cooldowns: Map.put(cooldowns, skill_id, expires_at)}
  end

  @doc "Drops every per-skill cooldown gate: the monster may immediately reuse any skill."
  @spec clear_skill_cooldowns(t()) :: t()
  def clear_skill_cooldowns(%__MODULE__{} = state), do: %{state | skill_cooldowns: %{}}

  @doc """
  Returns `true` when `skill_id` has no cooldown entry or `now` has reached
  the recorded `expires_at`. `now` is a millisecond timestamp in the same
  domain as `put_skill_cooldown/3`.
  """
  @spec skill_ready?(t(), integer(), integer()) :: boolean()
  def skill_ready?(%__MODULE__{skill_cooldowns: cooldowns}, skill_id, now) do
    case Map.fetch(cooldowns, skill_id) do
      :error -> true
      {:ok, expires_at} -> now >= expires_at
    end
  end

  @doc """
  Sets the in-progress cast descriptor (`%{row: row, complete_at: ms,
  timer_ref: ref}`), or `nil` to indicate no cast. `timer_ref` is the pending
  `{:casting, :complete}` timer, kept so a status effect that prevents skill
  use can interrupt it. The target is not captured here; it is re-resolved fresh at
  `{:casting, :complete}` so a stale target aborts instead of firing.
  """
  @spec set_casting(t(), map() | nil) :: t()
  def set_casting(%__MODULE__{} = state, casting) do
    %{state | casting: casting}
  end

  @doc """
  Clears the in-progress cast descriptor.
  """
  @spec clear_casting(t()) :: t()
  def clear_casting(%__MODULE__{} = state) do
    %{state | casting: nil}
  end

  @doc """
  Links this mob to its summoner by instance id (used by slave summons for
  owner-death events and the `slavele` skill condition).
  """
  @spec set_master(t(), integer() | nil) :: t()
  def set_master(%__MODULE__{} = state, master_id) do
    %{state | master_id: master_id}
  end

  @doc """
  Configures player summon ownership, reward policy, optional HP override, and
  an optional flat DEF/MDEF stat bonus.

  `guardian_recalculation` runs the full post-spawn calculation a guardian's
  spawn performs, which folds its base attack-speed adjustment into its motion.
  """
  @spec configure_summon(t(), keyword()) :: t()
  def configure_summon(%__MODULE__{} = state, opts) do
    state =
      %{
        state
        | owner_player_id: Keyword.get(opts, :owner_player_id),
          summon_kind: Keyword.get(opts, :summon_kind),
          guild_id: Keyword.get(opts, :guild_id, 0),
          no_exp: Keyword.get(opts, :no_exp, false),
          no_drops: Keyword.get(opts, :no_drops, false)
      }

    level = if state.level in 1..275, do: state.level, else: state.mob_data.level
    state = %{state | level: level}
    base = Stats.prepare_base(state, opts)
    seeded = %{state | base: base}

    calculated =
      if Keyword.get(opts, :guardian_recalculation, false),
        do: Stats.recalculate_spawn(seeded),
        else: base

    %{seeded | calculated: calculated, hp: calculated.max_hp, sp: calculated.max_sp}
  end

  @doc """
  Adopts `definition` as the monster's current form: the form identity and data
  change, while the runtime level is kept when it is a level the monster may
  hold and the replacement's level is adopted otherwise. A spawn name is
  replaced with the new form's own name.
  """
  @spec change_form(t(), MobDefinition.t()) :: t()
  def change_form(%__MODULE__{} = state, %MobDefinition{} = definition) do
    level = if state.level in 1..275, do: state.level, else: definition.level

    %{state | mob_id: definition.id, mob_data: definition, level: level, name: nil}
  end

  @doc """
  Marks the mob as having been stolen from.
  """
  @spec mark_stolen(t()) :: t()
  def mark_stolen(%__MODULE__{} = state) do
    %{state | stolen_from: true}
  end

  @doc """
  Marks the mob as having had its zeny stolen.
  """
  @spec mark_coin_stolen(t()) :: t()
  def mark_coin_stolen(%__MODULE__{} = state) do
    %{state | coin_stolen: true}
  end

  @doc """
  Adds or updates aggro for a target.
  """
  @spec add_aggro(t(), integer(), integer()) :: t()
  def add_aggro(
        %__MODULE__{aggro_list: aggro_list, aggro_order: aggro_order} = state,
        target_id,
        damage
      ) do
    current_aggro = Map.get(aggro_list, target_id, 0)
    updated_aggro = Map.put(aggro_list, target_id, current_aggro + damage)

    updated_aggro_order =
      if target_id in aggro_order, do: aggro_order, else: [target_id | aggro_order]

    %{state | aggro_list: updated_aggro, aggro_order: updated_aggro_order}
  end

  @doc "Records cumulative damage and hit-time reward ownership by exact typed contributor."
  @spec add_typed_aggro(t(), Ref.t(), integer() | nil, integer()) :: t()
  def add_typed_aggro(
        %__MODULE__{typed_aggro_list: aggro, typed_aggro_order: order} = state,
        {source_type, _id} = contributor_ref,
        reward_owner_id,
        damage
      ) do
    {updated, updated_order} =
      case Map.fetch(aggro, contributor_ref) do
        {:ok, entry} ->
          {Map.put(aggro, contributor_ref, %{entry | damage: entry.damage + damage}), order}

        :error ->
          entry = %{
            contributor: contributor_ref,
            source_type: source_type,
            reward_owner_id: reward_owner_id,
            damage: damage,
            first_hit_order: length(order)
          }

          {Map.put(aggro, contributor_ref, entry), [contributor_ref | order]}
      end

    %{state | typed_aggro_list: updated, typed_aggro_order: updated_order}
    |> record_contribution(contributor_ref, reward_owner_id, damage, 0)
  end

  @doc "Adds a landed hit to the reward log without giving the target aggro."
  @spec record_tanked(t(), Ref.t(), pos_integer(), non_neg_integer()) :: t()
  def record_tanked(mob, tank, owner_id, amount),
    do: record_contribution(mob, tank, owner_id, 0, amount)

  defp record_contribution(mob, _ref, nil, _damage, _tanked), do: mob

  defp record_contribution(mob, {source_type, _id} = ref, owner_id, damage, tanked) do
    contributor_class = if source_type in [:homunculus, :pet], do: source_type, else: :normal

    {before, rest} =
      Enum.split_while(mob.contributions, fn entry ->
        entry.reward_owner_id != owner_id or entry.contributor_class != contributor_class
      end)

    log =
      case rest do
        [entry | later] ->
          updated = %{
            entry
            | damage: entry.damage + damage,
              damage_tanked: entry.damage_tanked + tanked
          }

          before ++ [updated | later]

        [] ->
          entry = %{
            contributor: ref,
            source_type: source_type,
            reward_owner_id: owner_id,
            contributor_class: contributor_class,
            damage: damage,
            damage_tanked: tanked
          }

          Enum.take(before ++ [entry], -@damage_log_limit)
      end

    %{mob | contributions: log}
  end

  @doc "Ordered reward entries. Ownerless hits dilute shares but cannot take a reward slot."
  @spec reward_log(t()) :: [typed_contribution()]
  def reward_log(%__MODULE__{} = state) do
    ownerless = Enum.filter(typed_damage_log(state), &is_nil(&1.reward_owner_id))
    Enum.with_index(state.contributions, &Map.put(&1, :first_hit_order, &2)) ++ ownerless
  end

  @doc "Returns typed cumulative contributors in stable first-hit order."
  @spec typed_damage_log(t()) :: [typed_contribution()]
  def typed_damage_log(%__MODULE__{typed_aggro_list: aggro, typed_aggro_order: order}) do
    Enum.map(Enum.reverse(order), &Map.fetch!(aggro, &1))
  end

  @doc """
  Returns the rAthena-style damage log used for loot-owner ranking.
  """
  @spec damage_log(t()) :: [{integer(), integer()}]
  def damage_log(%__MODULE__{aggro_list: aggro_list, aggro_order: aggro_order}) do
    Enum.map(Enum.reverse(aggro_order), fn attacker_id ->
      {attacker_id, Map.fetch!(aggro_list, attacker_id)}
    end)
  end

  @doc "Returns the exact typed contributor with the highest aggro."
  @spec get_highest_typed_aggro_target(t()) :: Ref.t() | nil
  def get_highest_typed_aggro_target(%__MODULE__{} = state) do
    case Enum.max_by(typed_damage_log(state), & &1.damage, fn -> nil end) do
      %{contributor: target_ref} -> target_ref
      nil -> nil
    end
  end

  @doc """
  Gets the highest aggro target.
  """
  @spec get_highest_aggro_target(t()) :: integer() | nil
  def get_highest_aggro_target(%__MODULE__{aggro_list: aggro_list}) do
    case Enum.max_by(aggro_list, fn {_id, aggro} -> aggro end, fn -> nil end) do
      {target_id, _aggro} -> target_id
      nil -> nil
    end
  end

  @doc """
  Clears all aggro.
  """
  @spec clear_aggro(t()) :: t()
  def clear_aggro(%__MODULE__{} = state) do
    %{
      state
      | aggro_list: %{},
        aggro_order: [],
        typed_aggro_list: %{},
        typed_aggro_order: [],
        contributions: []
    }
  end

  @doc """
  Marks the mob as dead.
  """
  @spec set_dead(t()) :: t()
  def set_dead(%__MODULE__{} = state) do
    %{
      stop_attack(state)
      | is_dead: true,
        hp: 0,
        skill_state: :dead,
        taekwon_combo: nil,
        chase_target: nil,
        target_ref: nil,
        aggro_list: %{},
        aggro_order: [],
        typed_aggro_list: %{},
        typed_aggro_order: [],
        contributions: [],
        movement_state: :standing,
        walk_path: [],
        pending_step: nil,
        walk_target: nil
    }
  end

  @doc """
  Updates direction based on movement or target.
  """
  @spec update_direction(t(), integer()) :: t()
  def update_direction(%__MODULE__{} = state, new_dir) when new_dir in 0..7 do
    %{state | dir: new_dir}
  end

  # Public API Functions

  @doc """
  Gets the mob's current position.
  """
  @spec get_position(t()) :: {integer(), integer()}
  def get_position(%__MODULE__{x: x, y: y}), do: {x, y}

  @doc """
  Applies damage to the mob.
  """
  @spec apply_damage(t(), integer()) :: {t(), :alive | :dead}
  def apply_damage(%__MODULE__{hp: current_hp} = mob, damage) do
    new_hp = max(0, current_hp - damage)
    updated_mob = %{mob | hp: new_hp}

    if new_hp == 0 do
      {updated_mob, :dead}
    else
      {updated_mob, :alive}
    end
  end

  @doc """
  Checks if the mob should be aggressive towards players.
  """
  @spec aggressive?(t()) :: boolean()
  def aggressive?(%__MODULE__{calculated: %Calculated{mode: mode}}),
    do: :aggressive in MobMode.from_mask(mode)

  def aggressive?(%__MODULE__{mob_data: mob_data}), do: :aggressive in (mob_data.modes || [])

  @doc """
  Gets the mob's attack range.
  """
  @spec get_attack_range(t()) :: integer()
  def get_attack_range(%__MODULE__{mob_data: mob_data}) do
    mob_data.attack_range
  end

  @doc """
  Gets the mob's chase range.
  """
  @spec get_chase_range(t()) :: integer()
  def get_chase_range(%__MODULE__{mob_data: mob_data}) do
    mob_data.chase_range
  end

  @min_amotion 100
  @max_motion 8_000

  @doc """
  Gets the mob's attack delay in milliseconds: its database delay scaled by an
  `aspd_rate` bonus that only ever shortens it, kept between its attack motion
  and 8000.
  """
  @spec get_attack_delay(t()) :: integer()
  def get_attack_delay(%__MODULE__{calculated: %Calculated{adelay: adelay, amotion: amotion}}) do
    adelay |> max(amotion) |> min(@max_motion)
  end

  @doc """
  Starts the monster's attack delay from `now` (ms), never shortening a
  deadline an earlier delay already established.
  """
  @spec start_attack_delay(t(), integer()) :: t()
  def start_attack_delay(%__MODULE__{} = state, now) do
    deadline = now + get_attack_delay(state)

    %{
      state
      | last_attack_time: now,
        attack_delay_until: max(state.attack_delay_until || deadline, deadline)
    }
  end

  @doc """
  Gets the mob's attack motion in milliseconds: its calculated motion, kept
  between 100 and 8000.
  """
  @spec get_attack_motion(t()) :: integer()
  def get_attack_motion(%__MODULE__{calculated: %Calculated{amotion: amotion}}) do
    amotion |> max(@min_amotion) |> min(@max_motion)
  end

  @doc """
  Rests the mob's AI for its attack motion from `now` (ms), never shortening a
  longer rest.
  """
  @spec rest(t(), integer()) :: t()
  def rest(%__MODULE__{} = state, now) do
    %{state | next_think_at: max(now + get_attack_motion(state), state.next_think_at || now)}
  end

  @doc "Whether the mob's AI may think at `now` (ms)."
  @spec thinking?(t(), integer()) :: boolean()
  def thinking?(%__MODULE__{next_think_at: nil}, _now), do: true
  def thinking?(%__MODULE__{next_think_at: next}, now), do: now >= next
end
