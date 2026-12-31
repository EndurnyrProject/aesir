defmodule Aesir.ZoneServer.Mmo.Skill.Unit.Group do
  @moduledoc """
  Struct representing a single ground skill-unit group.

  A group is created once per ground cast (rAthena `skill_unit_group`). It holds
  the footprint cell-set occupied on the map, indexed creation/tick/expiry
  timestamps, optional target identity, visibility, bounded lifecycle policy,
  and per-skill mutable state (e.g. Storm Gust's accumulated hit counts).

  One row per cast is stored in the `:skill_units` ETS table keyed by `group_id`;
  `Skill.Unit.Storage` keeps its secondary keys synchronized.

  A group with a `unit_range` acts as one unit per footprint cell on every
  manager tick (`Skill.Unit.UnitTimer`): each cell affects the units within
  `unit_range` cells of it, line-of-sight checked from the cell when
  `path_check` is set, and a `no_overlap` field shares each unit's strike
  interval with every other group of its skill. A `single_pass` field's cell
  acts on its first pass only, struck or not, and then stays inert until the
  group expires; `state.passed_cells` holds the cells already passed.

  `cell_entries` records when a cell's unit entered its 8x8 map block, for the
  cells that moved into another block since placement; every other cell entered
  with the group: its placement stamp is the `group_id` itself, a monotonic
  unique integer taken when the group is built for the cast (not when it is
  registered with the manager), from the same counter a moved cell's fresh
  stamp comes from (`block_entry/2`).

  `vacating` lists the cells a song or dance is about to give up, from before
  their occupants leave it until the write that drops the cells.

  `handler` carries the group's tick/trigger module for casters that bypass
  `Skill.Catalog` (e.g. mob ground skills built without a catalog entry). When
  `nil`, `Skill.Unit.Manager` resolves the handler from `skill_name` via
  `Skill.Catalog.ground_module_for/1`.

  `cast_ended_at` is the cast-end time, read before the placement's layout.
  `created_at` is read after layout and family cleanup, before the cell
  checks. The group's timers, including any duration inherited before
  cleanup, start at this stamp.
  """

  use TypedStruct

  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Ref

  @typedoc "A single map cell occupied by the skill-unit footprint."
  @type cell :: {non_neg_integer(), non_neg_integer()}

  @typedoc "Extensible skill state; Hunter traps embed typed lifecycle metadata at `:trap`."
  @type skill_state :: %{optional(:trap) => TrapState.t(), optional(term()) => term()}

  @typedoc "Controls whether a group is materialized and which observers receive it."
  @type visibility :: :public | :party_only | :none

  typedstruct do
    field :group_id, non_neg_integer(), enforce: true
    field :skill_id, non_neg_integer() | nil, default: nil
    field :skill_name, atom(), enforce: true
    field :level, non_neg_integer() | nil, default: nil
    field :caster_id, integer() | nil, default: nil
    field :caster_type, Unit.unit_type() | nil, default: nil
    field :party_id, integer() | nil, default: nil
    field :target_id, integer() | nil, default: nil
    field :target_type, Unit.unit_type() | nil, default: nil
    field :map_name, String.t() | nil, default: nil
    field :center, cell() | nil, default: nil
    field :origin, cell() | nil, default: nil
    field :cells, [cell()], default: []
    field :cast_ended_at, integer() | nil, default: nil
    field :created_at, integer() | nil, default: nil
    field :next_tick_at, integer() | nil, default: nil
    field :expires_at, integer() | nil, default: nil
    field :interval, pos_integer() | nil, default: nil
    field :unit_range, non_neg_integer() | nil, default: nil
    field :no_overlap, boolean(), default: false
    field :single_pass, boolean(), default: false
    field :path_check, boolean(), default: false
    field :field_all_targets, boolean(), default: false
    field :lifecycle_policy, LifecyclePolicy.t(), default: %LifecyclePolicy{}
    field :caster_dead?, boolean(), default: false
    field :redirect_pid, pid() | nil, default: nil
    field :visibility, visibility(), default: :public
    field :state, skill_state(), default: %{}
    field :cell_entries, %{optional(cell()) => integer()}, default: %{}
    field :vacating, [cell()], default: []
    field :handler, module() | nil, default: nil
  end

  @doc "Whether this group owns real cells and appears in the map index."
  @spec materialized?(t()) :: boolean()
  def materialized?(%__MODULE__{visibility: :public}), do: true
  def materialized?(%__MODULE__{visibility: :party_only}), do: true
  def materialized?(%__MODULE__{visibility: :none}), do: false

  @doc "Whether this group is delivered to every observer in range."
  @spec public?(t()) :: boolean()
  def public?(%__MODULE__{visibility: :public}), do: true
  def public?(%__MODULE__{}), do: false

  @doc "Whether this group is visible to an observer and their current party."
  @spec visible_to?(t(), integer(), integer() | nil) :: boolean()
  def visible_to?(%__MODULE__{visibility: :public}, _observer_id, _observer_party_id), do: true
  def visible_to?(%__MODULE__{visibility: :none}, _observer_id, _observer_party_id), do: false

  def visible_to?(
        %__MODULE__{visibility: :party_only, caster_type: :player, caster_id: caster_id},
        observer_id,
        _observer_party_id
      )
      when observer_id == caster_id,
      do: true

  def visible_to?(
        %__MODULE__{visibility: :party_only, party_id: party_id},
        _observer_id,
        observer_party_id
      )
      when is_integer(party_id) and party_id > 0 and party_id == observer_party_id,
      do: true

  def visible_to?(%__MODULE__{}, _observer_id, _observer_party_id), do: false

  @doc "Whether this group is a Land Protector field (suppresses other ground units)."
  @spec land_protector?(t()) :: boolean()
  def land_protector?(%__MODULE__{state: %{land_protector: true}}), do: true
  def land_protector?(%__MODULE__{}), do: false

  @doc """
  Whether this group's unit narrowed its reach to its own cell after going off
  (an Ankle Snare that sprang, caught or not), so it covers that cell as a
  zero-range unit.
  """
  @spec zero_unit_range?(t()) :: boolean()
  def zero_unit_range?(%__MODULE__{state: %{zero_unit_range: true}}), do: true
  def zero_unit_range?(%__MODULE__{}), do: false

  @doc "Whether this group is a pre-renewal Basilica sanctuary field."
  @spec basilica?(t()) :: boolean()
  def basilica?(%__MODULE__{state: %{basilica: true}}), do: true
  def basilica?(%__MODULE__{}), do: false

  @doc """
  Whether this group is exempt from Land Protector destruction and suppression.

  Set by skills whose group is scheduling bookkeeping rather than a real ground
  unit (Meteor Storm's impact marker), which rAthena never materializes as
  skill units at all.
  """
  @spec ignores_land_protector?(t()) :: boolean()
  def ignores_land_protector?(%__MODULE__{state: %{ignore_land_protector: true}}), do: true
  def ignores_land_protector?(%__MODULE__{}), do: false

  @doc """
  When the unit on `cell` entered its map block, comparable across groups: the
  larger entered more recently.
  """
  @spec block_entry(t(), cell()) :: integer()
  def block_entry(%__MODULE__{cell_entries: entries, group_id: group_id}, cell),
    do: Map.get(entries, cell, group_id)

  @doc """
  Whether this group's footprint moves with its caster (a pre-renewal song or
  dance field), keeping its center on the caster's cell.
  """
  @spec follows_caster?(t()) :: boolean()
  def follows_caster?(%__MODULE__{state: %{follows_caster: true}}), do: true
  def follows_caster?(%__MODULE__{}), do: false

  @doc """
  Whether this group's units act only on the unit pass that finds them expired,
  just before the group is reaped (Meteor Storm lands as its unit ends).
  """
  @spec strikes_on_expiry?(t()) :: boolean()
  def strikes_on_expiry?(%__MODULE__{state: %{strike_on_expiry: true}}), do: true
  def strikes_on_expiry?(%__MODULE__{}), do: false

  @doc """
  How many times this group replaced its units with new ones in place (Fire
  Pillar's waiting unit by its active one); a replaced unit is a new unit with
  a new cell id.
  """
  @spec unit_generation(t()) :: non_neg_integer()
  def unit_generation(%__MODULE__{state: state}), do: Map.get(state, :unit_generation, 0)

  @doc """
  Whether this group's ground unit may damage its own caster (Grand Cross),
  overriding the default targeting exclusion of the caster from its own unit.
  """
  @spec hits_caster?(t()) :: boolean()
  def hits_caster?(%__MODULE__{state: %{hits_caster: true}}), do: true
  def hits_caster?(%__MODULE__{}), do: false

  @doc """
  The unit an on-hit effect of this group on `struck` comes from: the group's
  caster, or, when the hit was reflected and so strikes that caster, the
  reflector the effect was given as its `source`.
  """
  @spec effect_source(t(), Ref.t(), Combatant.t()) :: Ref.t()
  def effect_source(%__MODULE__{caster_type: type, caster_id: id}, {type, id}, source),
    do: {source.unit_type, source.unit_id}

  def effect_source(%__MODULE__{caster_type: type, caster_id: id}, _struck, _source),
    do: {type, id}
end
