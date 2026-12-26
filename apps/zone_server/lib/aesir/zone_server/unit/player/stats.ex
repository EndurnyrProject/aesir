defmodule Aesir.ZoneServer.Unit.Player.Stats.Modifiers do
  @moduledoc """
  The per-source stat modifier maps carried by `Aesir.ZoneServer.Unit.Player.Stats`.

  Defined outside the `Stats` module so `%Modifiers{}` can serve as the struct
  default for `stats.modifiers` — a nested module's struct cannot be used as a
  field default within the module that defines it.

  In `status_effects`, what a food adds to a stat sits under `{:own, stat}`,
  apart from every other status, which adds to `stat`
  (`Stats.get_own_stat/2`). `{:own_percent, stat}` is a percentage of the own
  stat, and `{:zeroed, stat}` is set while a status holds the stat at 0.

  In `equipment`, `{:card, stat}` repeats the part of `stat` that comes from
  cards, random options, a temporary card and the pet, which such a percentage
  leaves out.
  """

  use TypedStruct

  typedstruct do
    field :equipment, map(), default: %{}
    field :status_effects, map(), default: %{}
    field :chase_walk_haste, non_neg_integer(), default: 0
    field :job_bonuses, map(), default: %{}
    field :passive, map(), default: %{}
    field :defense_statuses, map(), default: %{}
    field :statuses_active?, boolean(), default: false
  end
end

defmodule Aesir.ZoneServer.Unit.Player.Stats do
  @moduledoc """
  Player statistics for individual character sessions.

  Extends the base `Unit.Stats` with the player-specific layers: progression,
  worn equipment, the per-source modifier maps, equipment proc registrations,
  and resolved weapon hands. This module owns the struct, its construction from
  a `Character`, the `Equipment` queries (weapon type, shield), and the readers
  the rest of the server uses to look a stat up with every modifier applied.

  The recompute pipeline lives in `Stats.Calculator`; the equipment fold that
  feeds it lives in `Stats.EquipmentFold`; sprite views live in `Appearance`.
  """

  use TypedStruct

  import Bitwise

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Commons.Models.ItemOptions
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipLocation
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.Player.WeaponHand
  alias Aesir.ZoneServer.Unit.Stats

  @riding_option_bit Option.id(:riding)

  @stats [:str, :agi, :vit, :int, :dex, :luk, :pow, :sta, :wis, :spl, :con, :crt]
  @max_stat 65_535

  # `bonus bAllStats,n` grants n to each of the six primary stats only; the
  # trait stats (POW/STA/WIS/SPL/CON/CRT) have their own `bAllTraitStats`.
  @primary_stats [:str, :agi, :vit, :int, :dex, :luk]

  defmodule PlayerProgression do
    @moduledoc false

    use TypedStruct

    typedstruct do
      field :base_level, non_neg_integer()
      field :job_level, non_neg_integer()
      field :base_exp, non_neg_integer()
      field :job_exp, non_neg_integer()
      field :job_id, non_neg_integer()
      field :job_change_levels, %{String.t() => pos_integer()}, default: %{}
      field :skill_point, non_neg_integer()
      field :status_point, non_neg_integer()
      field :trait_point, non_neg_integer(), default: 0
      field :learned_skills, %{integer() => non_neg_integer()}, default: %{}
    end
  end

  defmodule Equipment do
    @moduledoc false

    use TypedStruct

    @typedoc """
    Worn equipment derived from the equipped inventory items, keyed by equip
    location. Each populated field holds the item id worn at that location; an
    empty slot is `nil`. This is rebuilt from the inventory whenever equipment
    changes.

    This structure answers "what is worn where" for look and weapon-type
    resolution only. Per-item metadata (refine, cards, forged data) deliberately
    lives on `worn_items` instead, which is the stat and bonus reduction.
    """
    typedstruct do
      field :head_top, non_neg_integer()
      field :head_mid, non_neg_integer()
      field :head_low, non_neg_integer()
      field :armor, non_neg_integer()
      field :right_hand, non_neg_integer()
      field :left_hand, non_neg_integer()
      field :garment, non_neg_integer()
      field :costume_head_top, non_neg_integer()
      field :costume_head_mid, non_neg_integer()
      field :costume_head_low, non_neg_integer()
      field :costume_garment, non_neg_integer()
      field :shoes, non_neg_integer()
      field :right_accessory, non_neg_integer()
      field :left_accessory, non_neg_integer()
      field :ammo, non_neg_integer()
    end
  end

  @typedoc """
  Stable identity of one autobonus registration: an inventory row and the
  statement's lexical slot, or `{:pet, ordinal}` for the pet's registrations in
  the order they were first registered.
  """
  @type autobonus_key :: {pos_integer(), non_neg_integer()} | {:pet, non_neg_integer()}

  @typedoc """
  What the session paid of the charges a status claimed: the status generation
  they count under and their running total.
  """
  @type debits :: {generation :: pos_integer(), total :: non_neg_integer()} | nil

  @typedoc """
  Identity of the source that owns an autobonus registration: the host item,
  a socketed card, a random option slot (by slot index and option id; its
  registration's `item_id` is the host's), or the pet by its class.
  """
  @type autobonus_source_identity ::
          {:host, pos_integer()}
          | {:card, 0..3, pos_integer()}
          | {:option, 0..4, integer()}
          | {:pet, pos_integer()}

  @typedoc "An evaluated autobonus registration of a worn item (with `item_id`) or the pet."
  @type autobonus_registration :: %{
          optional(:item_id) => pos_integer(),
          source_identity: autobonus_source_identity(),
          refine: non_neg_integer(),
          source_order: {non_neg_integer(), non_neg_integer()},
          trigger: :attack | :when_hit | {:on_skill, pos_integer()},
          rate: pos_integer(),
          duration_ms: pos_integer(),
          battle_flag: non_neg_integer(),
          primary: EquipScript.compiled(),
          secondary: EquipScript.compiled(),
          secondary_effects: [EquipScript.effect()]
        }

  @typedoc """
  The pet's bonus program, run last in the equipment fold with `inputs`
  (the `:pet` map read by `pet_info`) merged in. `skill_bonus` is the pet's
  active skill bonus, `nil` while it is off.
  """
  @type pet_bonus :: %{
          program: EquipScript.compiled(),
          inputs: %{pet: %{atom() => integer() | String.t()}},
          skill_bonus: {atom(), integer()} | nil
        }

  @typedoc "Stable identity of a worn row's unequip script: the item's own (`nil`) or a card slot's."
  @type unequip_source_key :: {pos_integer(), 0..3 | nil}

  @typedoc """
  An unequip script's evaluated effects, or its program when it reads the
  wearer's current state and so runs when the row comes off
  (`EquipmentFold.unequip_effects/3`), with the host's refine level and the
  worn-source order.
  """
  @type unequip_cleanup ::
          %{
            refine: non_neg_integer(),
            source_order: {non_neg_integer(), -1..3},
            effects: [EquipScript.effect()]
          }
          | %{
              refine: non_neg_integer(),
              source_order: {non_neg_integer(), -1..3},
              program: EquipScript.compiled()
            }

  @typedoc """
  Cached inventory identity and metadata used by equipment refolds.

  A nullable row id is retained only for compatibility with legacy callers. Any
  row contributing an autobonus, a put-on script or an unequip script must have a
  positive id.
  """
  @type worn_item :: %{
          id: pos_integer() | nil,
          nameid: integer(),
          refine: non_neg_integer(),
          equip: non_neg_integer(),
          card0: integer(),
          card1: integer(),
          card2: integer(),
          card3: integer(),
          craft: map() | nil,
          random_options: ItemOptions.t(),
          equipped_on: String.t() | nil
        }

  @typedoc """
  Player-specific stats structure extending the base unit stats.

  Includes all common unit stats plus player-specific fields:
  - Equipment tracking
  - Experience and job progression
  - Multiple modifier sources
  """
  typedstruct do
    field :base_stats, Stats.BaseStats.t()
    # Common stats from Unit.Stats
    field :derived_stats, Stats.DerivedStats.t()
    field :combat_stats, Stats.CombatStats.t()
    field :current_state, Stats.CurrentState.t()

    # Player-specific fields
    field :progression, PlayerProgression.t()
    field :equipment, Equipment.t()
    field :modifiers, Modifiers.t(), default: %Modifiers{}

    # Minimal identity of worn inventory rows (id, nameid, refine, cards, craft), cached by
    # `apply_equipment_modifiers/2` so a recompute without an equipped-items
    # list can still re-evaluate the on_equip programs - their level inputs
    # (BaseLevel/JobLevel) change without any equipment change.
    field :worn_items, [worn_item()], default: []

    # Derived proc registrations, live generations, and unequip script
    # sources. Rebuilt or pruned by the deterministic equipment fold.
    field :equip_autobonuses, %{autobonus_key() => autobonus_registration()}, default: %{}
    field :active_autobonuses, %{autobonus_key() => pos_integer()}, default: %{}
    # The side effects of the scripts a full calculation runs (the active
    # autobonus programs, then the worn items', cards', options' and pet's
    # scripts), appended by each equipment fold and performed once by the
    # commit that publishes the stats (`Player.StateCommit`).
    field :script_effects, [EquipScript.effect()], default: []
    # A full recalculation a pending delayed hit is holding: set instead of
    # recalculating, cleared by the next full calculation (`Calculator`).
    field :recalc_held, boolean(), default: false
    field :unequip_effects, %{unequip_source_key() => unequip_cleanup()}, default: %{}
    field :right_hand, WeaponHand.t()
    field :left_hand, WeaponHand.t()

    # Skills granted by worn equipment (`skill <id>,<lv>` in an `on_equip`
    # script), as `%{skill_id => level}`. Rebuilt alongside `modifiers.equipment`
    # on every recompute; read by the skill-list view and player cast authority
    # so an equip-granted skill is castable while worn.
    field :granted_skills, %{integer() => non_neg_integer()}, default: %{}

    # The TaeKwon ranker's temporary skill levels (`SkillTree.ranker_tree/2`),
    # rebuilt by every full recalculation from the board as it stands then.
    # Never persisted: the learned levels underneath are kept.
    field :ranker_skills, %{integer() => pos_integer()}, default: %{}

    # The skills a held soul link lends (`SkillTree.link_tree/2`) and the
    # `generation` they were read at: only a full recalculation reads them
    # again. Never persisted.
    field :link_skills, %{integer() => pos_integer()}, default: %{}
    field :link_skills_generation, non_neg_integer()

    # Denormalized copy of the `:riding` bit of `PlayerState.option`, the
    # single writer's authoritative in-memory value. `MountHandler` keeps this
    # field in sync with the option bit before triggering the status-driven
    # recalc that mount/dismount goes through, so `calculate_combat_stats/1`
    # (which only ever sees a `Stats` struct, never `PlayerState`) can gate
    # mounted passive bonuses (e.g. `KnSpearmastery`) without threading the
    # option bit through every `calculate_stats/3` call site.
    field :riding, boolean(), default: false

    # The owner's pet bonus program with the pet's live `:pet` input, kept
    # current by `Pet.StateCommit`; `nil` while no pet object exists.
    field :pet_bonus, pet_bonus()

    # Bumped by a recalculation whose full-recalculation inputs changed
    # (`recalculation_basis`, a hash of them): allocated stats, job and
    # levels, learned passive skills, worn items, riding, the map, and the
    # held statuses that force a full recalculation; and by
    # `force_full_recalculation/1` for events that are one regardless.
    field :generation, non_neg_integer(), default: 0
    field :recalculation_basis, non_neg_integer()
  end

  @doc """
  Creates a Stats struct from a Character model.
  """
  @spec from_character(map()) :: t()
  def from_character(%Character{} = character) do
    base_stats = %Stats.BaseStats{
      str: character.str,
      agi: character.agi,
      vit: character.vit,
      int: character.int,
      dex: character.dex,
      luk: character.luk,
      pow: character.pow,
      sta: character.sta,
      wis: character.wis,
      spl: character.spl,
      con: character.con,
      crt: character.crt
    }

    progression = %PlayerProgression{
      base_level: character.base_level,
      job_level: character.job_level,
      base_exp: character.base_exp,
      job_exp: character.job_exp,
      job_id: character.class || 0,
      job_change_levels: character.job_change_levels,
      skill_point: character.skill_point,
      status_point: character.status_point,
      trait_point: character.trait_point,
      learned_skills: Learned.from_character(character.learned_skills)
    }

    current_state = %Stats.CurrentState{
      hp: character.hp,
      sp: character.sp,
      ap: character.ap
    }

    stats = %__MODULE__{
      base_stats: base_stats,
      progression: progression,
      current_state: current_state,
      equipment: %Equipment{},
      modifiers: %Modifiers{
        equipment: %{},
        status_effects: %{},
        job_bonuses: %{},
        passive: %{}
      },
      riding: riding?(character.option)
    }

    Calculator.calculate_stats(stats)
  end

  defp riding?(option) when is_integer(option), do: (option &&& @riding_option_bit) != 0
  defp riding?(_option), do: false

  @doc """
  Whether two snapshots differ in anything other than the recalculation
  `generation` and what is keyed by it, the test for "this recalculation changed
  something the client sees".
  """
  @spec changed?(t(), t()) :: boolean()
  def changed?(%__MODULE__{} = left, %__MODULE__{} = right),
    do: unversioned(left) != unversioned(right)

  defp unversioned(stats) do
    %{
      stats
      | generation: 0,
        recalculation_basis: nil,
        link_skills_generation: nil,
        script_effects: []
    }
  end

  @doc """
  Marks a full recalculation for an event that is one whatever it changes
  (setting or removing the cart below Pushcart 10, a skill reset that refunds
  points, a Super Novice's first death): bumps `generation`, which restarts the
  equipment regeneration intervals. The caller then runs the full calculation,
  at once or held, as only that rebuilds what is keyed by the generation.
  """
  @spec force_full_recalculation(t()) :: t()
  def force_full_recalculation(%__MODULE__{} = stats),
    do: %{stats | generation: stats.generation + 1}

  @doc """
  Converts player stats to formula map format for status effect calculations.
  """
  @spec to_formula_map(t()) :: map()
  def to_formula_map(%__MODULE__{} = stats) do
    total = total_stats(stats)

    formula = %{
      # Base stats
      str: stats.base_stats.str,
      agi: stats.base_stats.agi,
      vit: stats.base_stats.vit,
      int: stats.base_stats.int,
      dex: stats.base_stats.dex,
      luk: stats.base_stats.luk,
      # Fully calculated primary stats, for formulas that must see job, equipment
      # and status contributions rather than the allocated points alone.
      total_stats: total,
      # Trait stats
      pow: stats.base_stats.pow,
      sta: stats.base_stats.sta,
      wis: stats.base_stats.wis,
      spl: stats.base_stats.spl,
      con: stats.base_stats.con,
      crt: stats.base_stats.crt,
      # HP/SP
      max_hp: stats.derived_stats.max_hp,
      max_sp: stats.derived_stats.max_sp,
      hp: stats.current_state.hp,
      sp: stats.current_state.sp,
      coat_debits: stats.current_state.coat_debits,
      # Level - use base_level from progression
      level: stats.progression.base_level,
      base_level: stats.progression.base_level,
      job_level: stats.progression.job_level,
      job_id: stats.progression.job_id,
      # Combat stats
      atk: stats.combat_stats.atk,
      matk: stats.combat_stats.matk,
      matk_min: stats.combat_stats.matk_min,
      matk_max: stats.combat_stats.matk_max,
      heal_matk_min: stats.combat_stats.heal_matk_min,
      heal_matk_max: stats.combat_stats.heal_matk_max,
      def: stats.combat_stats.def,
      mdef: stats.combat_stats.mdef,
      hit: stats.combat_stats.hit,
      flee: stats.combat_stats.flee,
      critical: stats.combat_stats.critical,
      hplus: stats.combat_stats.hplus,
      heal_power: get_equipment_modifier(stats, :heal_power),
      aspd: stats.derived_stats.aspd
    }

    case stats.equipment do
      %Equipment{} = equipment -> Map.put(formula, :weapon_type, weapon_type(equipment))
      nil -> formula
    end
  end

  @doc """
  Builds the worn `Equipment` struct from a list (or indexed map) of equipped
  inventory items.

  Each item's `equip` bitmask is decoded into location atoms via
  `EquipLocation.bitmask_to_location_atoms/1` and a map carrying its `nameid`
  and card slots is placed at each resulting location. A two-handed weapon
  (right + left hand) lands in both hand slots so weapon-type resolution reads
  it from `right_hand`.
  """
  @spec equipment_from_inventory([InventoryItem.t()] | %{optional(any()) => InventoryItem.t()}) ::
          Equipment.t()
  def equipment_from_inventory(equipped_items) do
    equipped_items
    |> normalize_items()
    |> Enum.reduce(%Equipment{}, &place_item/2)
  end

  defp place_item(%InventoryItem{equip: equip, nameid: nameid}, equipment) do
    equip
    |> EquipLocation.bitmask_to_location_atoms()
    |> Enum.reduce(equipment, fn location, acc -> put_location(acc, location, nameid) end)
  end

  defp put_location(equipment, location, nameid) do
    if Map.has_key?(equipment, location),
      do: Map.put(equipment, location, nameid),
      else: equipment
  end

  @doc """
  The player's reach in cells: the equipped weapon's own range plus every
  attack-range bonus their learned passives grant (Vulture's Eye grants one
  cell per level while a bow is wielded).

  Every reach question reads this one value - the basic-attack gate, the
  move-to-attack approach, the combatant snapshot the damage layer sees, and a
  skill declaring the weapon's own range - so a range passive can never apply
  to some of them and not others.
  """
  @spec attack_range(t() | nil) :: non_neg_integer()
  def attack_range(stats), do: weapon_range(stats) + passive_range(stats)

  @doc "Returns the equipped weapons' reach before passive bonuses."
  @spec weapon_range(t() | nil) :: pos_integer()
  def weapon_range(%{modifiers: %{equipment: equipment}}) do
    max(max(Map.get(equipment, :rh_range, 0), Map.get(equipment, :lh_range, 0)), 1)
  end

  def weapon_range(_stats), do: 1

  @spec passive_range(t() | nil) :: integer()
  defp passive_range(%{modifiers: %{passive: passive}}) when is_map(passive),
    do: Map.get(passive, :range, 0)

  defp passive_range(_stats), do: 0

  @doc """
  Returns the equipped weapon type atom (the right-hand item's `subtype`), or
  `:fist` when no weapon is worn or the item cannot be resolved.
  """
  @spec weapon_type(Equipment.t()) :: atom()
  def weapon_type(%Equipment{right_hand: nil}), do: :fist

  def weapon_type(%Equipment{right_hand: nameid}) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, %ItemDefinition{subtype: subtype}} when is_atom(subtype) and not is_nil(subtype) ->
        subtype

      _ ->
        :fist
    end
  end

  @doc """
  Returns the weapon types a weapon requirement is checked against: the
  right hand's type (`:fist` when unarmed), the left hand's alone when only
  the left hand holds a weapon, and both when dual-wielding. A shield is not a
  weapon.
  """
  @spec wielded_weapon_types(Equipment.t()) :: [atom()]
  def wielded_weapon_types(%Equipment{} = equipment) do
    case {weapon_type(equipment), left_weapon_type(equipment)} do
      {right, nil} -> [right]
      {:fist, left} -> [left]
      {right, left} -> [right, left]
    end
  end

  defp left_weapon_type(%Equipment{left_hand: nil}), do: nil

  defp left_weapon_type(%Equipment{left_hand: nameid}) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, %ItemDefinition{type: :weapon, subtype: subtype}} -> subtype
      _not_a_weapon -> nil
    end
  end

  @doc """
  Returns true when a shield is worn: a left-hand item that is not itself a
  weapon (a two-hander occupies the left hand but is a weapon, not a shield).
  """
  @spec shield?(Equipment.t()) :: boolean()
  def shield?(%Equipment{left_hand: nil}), do: false

  def shield?(%Equipment{left_hand: nameid}) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, %ItemDefinition{type: type}} -> type != :weapon
      _ -> false
    end
  end

  @doc """
  Returns `:ok` when a shield is worn, `{:error, :requires_shield}` otherwise.

  The shared cast gate for the shield-only skills. Player-only: a mob caster has
  no equipment, so each shield skill skips this check on its mob validation path.
  """
  @spec validate_shield(Equipment.t()) :: :ok | {:error, :requires_shield}
  def validate_shield(%Equipment{} = equipment) do
    if shield?(equipment), do: :ok, else: {:error, :requires_shield}
  end

  @doc """
  Returns `{weight, refine}` for the equipped left-hand shield, or `nil` when no
  shield is worn.

  `weight` is the shield's item-DB weight in raw units (ten times the in-game
  weight); the shield damage base divides it by ten. `refine` is read from the
  equipped inventory row, since refinement is per-instance and absent from the
  item definition. `inventory` is any enumerable of `InventoryItem`s (e.g. the
  player's inventory values).
  """
  @spec shield_stats(Equipment.t(), Enumerable.t()) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def shield_stats(%Equipment{left_hand: nil}, _inventory), do: nil

  def shield_stats(%Equipment{left_hand: nameid} = equipment, inventory) do
    if shield?(equipment) do
      {item_weight(nameid), left_hand_refine(inventory)}
    else
      nil
    end
  end

  @doc "Returns raw item weight and equipped refine for the right-hand weapon, or nil if unarmed."
  @spec right_hand_weapon_stats(Equipment.t(), [InventoryItem.t()]) ::
          {non_neg_integer(), non_neg_integer()} | nil
  def right_hand_weapon_stats(%Equipment{right_hand: nil}, _inventory), do: nil

  def right_hand_weapon_stats(%Equipment{right_hand: nameid}, inventory) do
    refine =
      Enum.find_value(inventory, 0, fn %InventoryItem{
                                         nameid: item_id,
                                         equip: equip,
                                         refine: value
                                       } ->
        if item_id == nameid and :right_hand in EquipLocation.bitmask_to_location_atoms(equip),
          do: value
      end)

    {item_weight(nameid), refine}
  end

  defp item_weight(nameid) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, %ItemDefinition{weight: weight}} -> weight
      _ -> 0
    end
  end

  defp left_hand_refine(inventory) do
    Enum.find_value(inventory, 0, fn %InventoryItem{equip: equip, refine: refine} ->
      if :left_hand in EquipLocation.bitmask_to_location_atoms(equip), do: refine
    end)
  end

  @doc false
  @spec normalize_items([InventoryItem.t()] | %{optional(any()) => InventoryItem.t()}) ::
          [InventoryItem.t()]
  def normalize_items(items) when is_list(items), do: items

  def normalize_items(items) when is_map(items) do
    items
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @spec total_stats(t()) :: %{atom() => integer()}
  defp total_stats(%__MODULE__{} = stats),
    do: Map.new(@primary_stats, &{&1, get_effective_stat(stats, &1)})

  @doc """
  Gets the effective value of a stat: the player's own (`get_own_stat/2`) plus
  what held statuses add, capped to 0..65535 again, or 0 under a status that
  sets it to 0 (Curse: LUK).
  """
  @spec get_effective_stat(t(), atom()) :: 0..65_535
  def get_effective_stat(%__MODULE__{} = stats, stat_name) when stat_name in @stats do
    if get_status_flag(stats, {:zeroed, stat_name}) do
      0
    else
      own = get_own_stat(stats, stat_name)

      cap_stat(
        own + own_percent_bonus(stats, stat_name, own) + get_status_modifier(stats, stat_name)
      )
    end
  end

  defp own_percent_bonus(stats, stat_name, own) do
    case get_status_modifier(stats, {:own_percent, stat_name}) do
      0 ->
        0

      percent ->
        div((own - card_bonus(stats, stat_name) - food_bonus(stats, stat_name)) * percent, 100)
    end
  end

  @doc "The part of a stat's equipment bonus that comes from card-like sources (`{:card, stat}`)."
  @spec card_bonus(t(), atom()) :: integer()
  def card_bonus(stats, stat_name)

  def card_bonus(stats, stat_name) when stat_name in @primary_stats,
    do:
      get_equipment_modifier(stats, {:card, stat_name}) +
        get_equipment_modifier(stats, {:card, :all_stats})

  def card_bonus(stats, stat_name), do: get_equipment_modifier(stats, {:card, stat_name})

  defp food_bonus(stats, stat_name), do: get_status_modifier(stats, {:own, stat_name})

  @doc """
  Adds a debit to the running total of the ones made for a status `generation`
  (`coat_debits`, `fragment_debits`). A newer generation starts a new total; a
  debit from an older one than recorded leaves the record alone.
  """
  @spec record_debit(debits(), pos_integer(), pos_integer()) :: debits()
  def record_debit({generation, total}, generation, amount), do: {generation, total + amount}

  def record_debit({newer, _total} = debits, generation, _amount) when newer > generation,
    do: debits

  def record_debit(_older_or_none, generation, amount), do: {generation, amount}

  @doc "The running total recorded for a status `generation`, 0 for any other."
  @spec debited(debits(), pos_integer()) :: non_neg_integer()
  def debited({generation, total}, generation), do: total
  def debited(_other, _generation), do: 0

  @doc """
  Gets the player's own value of a stat, the one statuses add to: allocated
  points, job, passive skill, equipment and card bonuses and held foods, capped
  to 0..65535.
  """
  @spec get_own_stat(t(), atom()) :: 0..65_535
  def get_own_stat(%__MODULE__{} = stats, stat_name) when stat_name in @stats do
    base_value = Map.get(stats.base_stats, stat_name, 0)

    job_bonus = Map.get(stats.modifiers.job_bonuses, stat_name, 0)
    equipment_bonus = Map.get(stats.modifiers.equipment, stat_name, 0)
    passive_bonus = stats.modifiers |> Map.get(:passive, %{}) |> Map.get(stat_name, 0)

    cap_stat(
      base_value + job_bonus + equipment_bonus + food_bonus(stats, stat_name) + passive_bonus +
        all_stats_bonus(stats, stat_name)
    )
  end

  defp cap_stat(value), do: value |> max(0) |> min(@max_stat)

  defp all_stats_bonus(%__MODULE__{} = stats, stat_name) when stat_name in @primary_stats do
    get_equipment_modifier(stats, :all_stats)
  end

  defp all_stats_bonus(%__MODULE__{}, _stat_name), do: 0

  @doc """
  Gets all status effect modifiers for a specific stat or property.
  This is useful for applying specific types of modifiers from status effects.

  ## Parameters
  - stats: The Stats struct
  - modifier_key: The modifier to look up (e.g., :hit, :flee, :aspd_rate)

  ## Returns
  The combined value of all modifiers for the given key, or 0 if none exist
  """
  @spec get_status_modifier(t(), atom() | {atom(), atom()}) :: number()
  def get_status_modifier(%__MODULE__{} = stats, modifier_key) do
    Map.get(stats.modifiers.status_effects, modifier_key, 0)
  end

  @doc """
  Gets a boolean status-effect flag (e.g. `:ignore_size_penalty`), defaulting to
  `false` when no active status contributes it.

  Status modifiers are not all numeric: a few statuses contribute `true` as a
  switch rather than a magnitude, so those keys must be read through this
  accessor instead of `get_status_modifier/2`.
  """
  @spec get_status_flag(t(), atom() | {atom(), atom()}) :: boolean()
  def get_status_flag(%__MODULE__{} = stats, modifier_key) do
    Map.get(stats.modifiers.status_effects, modifier_key, false) == true
  end

  @doc """
  Gets the combined equipment modifier for a given key, or 0 if none exist. The
  key is a flat atom (e.g. `:atk`, `:def`, `:matk`) or a parameterized tuple
  (e.g. `{:add_item_heal, item_id}`).
  """
  @spec get_equipment_modifier(t(), atom() | {atom(), term()}) :: number()
  def get_equipment_modifier(%__MODULE__{} = stats, modifier_key) do
    Map.get(stats.modifiers.equipment, modifier_key, 0)
  end

  @doc "Incoming magic damage reduction from equipment and statuses, clamped to 0..100 in both modes."
  @spec magic_reduction_percent(t()) :: 0..100
  def magic_reduction_percent(%__MODULE__{} = stats) do
    (get_equipment_modifier(stats, :no_magic_damage) +
       get_status_modifier(stats, :no_magic_damage))
    |> max(0)
    |> min(100)
  end

  @doc """
  Gets the combined percentage bonus applied to HP recovery from consumable items.
  """
  @spec get_item_heal_rate(t()) :: number()
  def get_item_heal_rate(%__MODULE__{} = stats) do
    get_equipment_modifier(stats, :item_heal_rate) + get_status_modifier(stats, :item_heal_rate)
  end

  @doc """
  The skills granted by the wearer's currently worn equipment (the `on_equip`
  `skill` command), as `%{skill_id => level}`. Empty when nothing worn grants a
  skill.
  """
  @spec granted_skills(t()) :: %{integer() => non_neg_integer()}
  def granted_skills(%__MODULE__{granted_skills: granted}) when is_map(granted), do: granted
  def granted_skills(%__MODULE__{}), do: %{}

  @doc """
  The skills the player holds for now rather than learned, as
  `%{skill_id => level}`: the worn equipment's grants, the TaeKwon ranker's
  levels and the skills a soul link lends, the higher level winning. Such a
  skill is castable at its level and cannot be raised while held.

  Accepts the bare-map `stats` shape some callers carry, where a missing map
  counts as nothing held.
  """
  @spec temporary_skills(t() | map()) :: %{integer() => non_neg_integer()}
  def temporary_skills(stats) when is_map(stats) do
    for source <- [:granted_skills, :ranker_skills, :link_skills], reduce: %{} do
      held ->
        Map.merge(held, Map.get(stats, source) || %{}, fn _skill_id, one, other ->
          max(one, other)
        end)
    end
  end

  @doc """
  The player's current level in a skill: the higher of its learned level and the
  level it holds for now (`temporary_skills/1`), `0` when it has neither. Every
  game rule that asks "what level does the player have" reads this; only
  learning (skill points, prerequisites, resets, persistence) reads the learned
  map alone.

  Accepts the bare-map `stats` shape some callers carry, where a missing
  progression or grant map counts as nothing learned or granted.
  """
  @spec skill_level(t() | map(), integer()) :: non_neg_integer()
  def skill_level(stats, skill_id) when is_map(stats) and is_integer(skill_id),
    do: max(learned_level(stats, skill_id), Map.get(temporary_skills(stats), skill_id, 0))

  @doc """
  Every skill the player has at its `skill_level/2`, as `%{skill_id => level}`:
  the learned map joined with the held one, the higher level winning, without
  zero-level entries.
  """
  @spec effective_skills(t() | map()) :: %{integer() => pos_integer()}
  def effective_skills(stats) when is_map(stats) do
    stats
    |> learned_map()
    |> Map.merge(temporary_skills(stats), fn _skill_id, learned, granted ->
      max(learned, granted)
    end)
    |> Map.reject(fn {_skill_id, level} -> level in [nil, 0] end)
  end

  defp learned_level(stats, skill_id), do: Learned.learned_level(learned_map(stats), skill_id)

  defp learned_map(%{progression: %{learned_skills: learned}}) when is_map(learned), do: learned
  defp learned_map(_stats), do: %{}
end
