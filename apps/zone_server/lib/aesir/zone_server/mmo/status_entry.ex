defmodule Aesir.ZoneServer.Mmo.StatusEntry do
  @moduledoc """
  Struct for representing a status effect entry.

  Status effects in Ragnarok Online have specific parameters that determine their behavior:
  - val1-val4: Context-dependent values with different meanings per status type
  - tick: How often the status effect should be processed (in milliseconds)
  - flag: Special flags for status behavior
  - source_id: Who/what applied the status
  - state: Custom state data for complex statuses
  - phase: Current phase of multi-phase status effects
  - generation: Identifies this application across in-place rewrites
  - replaced_generation: The generation of the same-type entry this one
    replaced in place (a refresh), nil when it started with none held
  """

  use TypedStruct

  alias Aesir.ZoneServer.Unit

  @typedoc "How a status change requests reconciliation of the holder's stats."
  @type owner_refresh :: :auto | :notify | :defer

  @typedoc """
  Parameters for applying a status effect.

  - `val1-val4`: Context-dependent values with different meanings per status type
  - `tick`: How often the status effect should be processed (in milliseconds, defaults to 0)
  - `flag`: Special flags for status behavior (defaults to 0); see `no_icon_flag/0`
  - `caster_id`: ID of the entity that applied the status (defaults to nil)
  - `duration`: How long the status lasts in milliseconds (defaults to nil for permanent)
  - `source_id`: Alias for caster_id for backward compatibility (defaults to nil)
  - `state`: Custom state data for complex statuses (defaults to empty map)
  - `phase`: Current phase for multi-phase status effects (defaults to nil)
  - `loaded`: Marks the restore of a persisted status, skipping the apply
    gates (defaults to false)
  - `first_tick`: Milliseconds until a ticking status's first tick; a restore
    passes the time that was left until its next tick when saved (defaults to
    one interval)
  - `success_rate`: Base application chance as a percentage before resistance
    (defaults to 100)
  - `resistance_roll`: Injectable roll given the final per-10000 rate by the
    status defense (defaults to `Resistance.roll_rate/1`)
  - `no_rate_def`: Rolls `success_rate` without the target's rate defense
    (`SCSTART_NORATEDEF`, defaults to false)
  - `no_tick_def`: Keeps the given duration (`SCSTART_NOTICKDEF`, defaults to false)
  - `bypass_resistance`: Bypasses ordinary chance/stat resistance and duration
    reduction only; does not bypass hard immunity, prevention, or conflicts
    (defaults to false)
  - `owner_refresh`: Controls player stat reconciliation after a successful direct
    application. `:notify` publishes an asynchronous owner refresh, `:defer` leaves
    recalculation to the owning session, and `:auto` notifies only when called outside
    that session. Applications default to `:auto`
  """
  @type status_params :: [
          val1: integer(),
          val2: integer(),
          val3: integer(),
          val4: integer(),
          tick: integer(),
          flag: integer(),
          caster_id: integer() | nil,
          duration: integer() | :infinite | nil,
          source_id: integer() | nil,
          source_type: Unit.unit_type() | nil,
          state: map(),
          phase: atom() | nil,
          loaded: boolean(),
          first_tick: non_neg_integer() | nil,
          success_rate: number(),
          resistance_roll: (integer() -> boolean()),
          no_rate_def: boolean(),
          no_tick_def: boolean(),
          no_avoid: boolean(),
          start_delay: non_neg_integer(),
          bypass_resistance: boolean(),
          owner_refresh: owner_refresh()
        ]

  typedstruct do
    field :type, atom()
    field :val1, integer()
    field :val2, integer()
    field :val3, integer()
    field :val4, integer()
    field :tick, integer()
    field :flag, integer()
    field :source_id, integer()
    field :source_type, Unit.unit_type()
    field :state, map()
    field :phase, atom()
    field :started_at, integer()
    field :expires_at, integer()
    field :next_tick_at, integer()
    field :tick_count, non_neg_integer()
    field :generation, pos_integer()
    field :replaced_generation, pos_integer()
  end

  @doc """
  A generation above every earlier one: a new application's, or a mark that
  tells the statuses started before it from those started after.
  """
  @spec next_generation() :: pos_integer()
  def next_generation, do: System.unique_integer([:monotonic, :positive])

  @doc """
  Creates a new status entry with the given parameters.
  """
  @spec new(
          atom(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer() | nil,
          integer() | nil,
          map() | nil,
          atom() | nil
        ) :: t()
  # credo:disable-for-next-line Credo.Check.Refactor.FunctionArity
  def new(
        type,
        val1,
        val2,
        val3,
        val4,
        tick,
        flag,
        duration \\ nil,
        source_id \\ nil,
        state \\ %{},
        phase \\ nil
      ) do
    now_ms = System.monotonic_time(:millisecond)

    expires_at =
      if duration && duration > 0 do
        now_ms + duration
      else
        nil
      end

    %__MODULE__{
      type: type,
      val1: val1,
      val2: val2,
      val3: val3,
      val4: val4,
      tick: tick,
      flag: flag,
      source_id: source_id,
      state: state || %{},
      phase: phase,
      started_at: now_ms,
      expires_at: expires_at,
      next_tick_at: if(tick > 0, do: now_ms + tick, else: nil),
      tick_count: 0
    }
  end

  @doc """
  The first tick deadline of a status applied at `now_ms` with interval `tick`:
  `first_tick` milliseconds later when the params give it, one interval later
  otherwise, and `nil` for a tickless status.
  """
  @spec first_tick_at(integer(), status_params(), integer()) :: integer() | nil
  def first_tick_at(tick, _status_params, _now_ms) when tick <= 0, do: nil

  def first_tick_at(tick, status_params, now_ms) do
    case Keyword.get(status_params, :first_tick) do
      nil -> now_ms + tick
      first_tick when is_integer(first_tick) and first_tick >= 0 -> now_ms + first_tick
    end
  end

  @doc """
  Checks if a status has expired.
  """
  @spec expired?(t(), integer()) :: boolean()
  def expired?(%__MODULE__{expires_at: nil}, _now_ms), do: false
  def expired?(%__MODULE__{expires_at: expires_at}, now_ms), do: expires_at <= now_ms

  @doc """
  Checks if a status is due for a tick update. Tickless statuses never are.
  """
  @spec tick_due?(t(), integer()) :: boolean()
  def tick_due?(%__MODULE__{next_tick_at: nil}, _now_ms), do: false
  def tick_due?(%__MODULE__{next_tick_at: next_tick_at}, now_ms), do: next_tick_at <= now_ms

  @no_icon 0x10

  @doc "The `flag` bit that keeps an entry's icon off the client's status bar."
  @spec no_icon_flag() :: pos_integer()
  def no_icon_flag, do: @no_icon

  @doc "Whether the entry was started without its status icon."
  @spec no_icon?(t()) :: boolean()
  def no_icon?(%__MODULE__{flag: flag}) when is_integer(flag),
    do: Bitwise.band(flag, @no_icon) != 0

  def no_icon?(%__MODULE__{}), do: false

  @doc """
  Extracts status parameters from a keyword list with defaults.

  This is a helper function for the refactored apply_status functions
  to convert keyword lists to individual parameter values.
  """
  @spec extract_params(status_params()) :: {
          val1 :: integer(),
          val2 :: integer(),
          val3 :: integer(),
          val4 :: integer(),
          tick :: integer(),
          flag :: integer(),
          caster_id :: integer() | nil,
          duration :: integer() | :infinite | nil,
          state :: map(),
          phase :: atom() | nil
        }
  def extract_params(status_params \\ []) do
    defaults = [
      val1: 0,
      val2: 0,
      val3: 0,
      val4: 0,
      tick: 0,
      flag: 0,
      caster_id: nil,
      duration: nil,
      state: %{},
      phase: nil
    ]

    params = Keyword.merge(defaults, status_params)

    # Handle source_id as alias for caster_id for backward compatibility
    caster_id = params[:caster_id] || params[:source_id]

    {
      params[:val1],
      params[:val2],
      params[:val3],
      params[:val4],
      params[:tick],
      params[:flag],
      caster_id,
      params[:duration],
      params[:state],
      params[:phase]
    }
  end

  @doc """
  Resolves the unit type of a status' caster.

  An explicit `:source_type` in the params always wins. Without one, a status
  whose caster is the target itself (or has no caster) shares the target's
  type; a cross-unit caster defaults to `:player`, since players are the only
  casters that do not pass `:source_type` explicitly (mob skills do).
  """
  @spec resolve_source_type(Unit.unit_type(), integer(), integer() | nil, status_params()) ::
          Unit.unit_type()
  def resolve_source_type(unit_type, unit_id, caster_id, status_params) do
    case Keyword.get(status_params, :source_type) do
      nil when caster_id in [nil, unit_id] -> unit_type
      nil -> :player
      source_type -> source_type
    end
  end
end
