defmodule Aesir.ZoneServer.Mmo.Combat.DelayedHit do
  @moduledoc """
  Hits that land on their target after the attacker's attack motion.

  A unit striking in person calculates, shows and pushes its hit at once, and
  lands it `delay/2` milliseconds later: the HP loss, the coma roll, the
  additional and on-hit effects. A landing runs in its caster's own session,
  which keeps a ledger of its pending landings in the process dictionary.
  Landings due in the same millisecond share one timer and land in scheduling
  order.

  At landing the hit is dropped when its target died or was replaced, left the
  caster's map, moved beyond the distance at scheduling plus 14 cells, or is a
  player under spawn invincibility, and when the caster itself is between maps.
  """

  use TypedStruct

  alias __MODULE__
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @travel_tolerance 14
  @ledger {__MODULE__, :ledger}
  @landing {__MODULE__, :landing}
  @dealt {__MODULE__, :dealt}

  @typedoc "The unit whose session owns a landing."
  @type caster :: {:player | :mob | :homunculus, integer()}

  typedstruct module: Impact, enforce: true do
    @typedoc "The target a hit was scheduled against and how far it may travel."
    field :token, reference()
    field :target, Ref.t()
    field :target_pid, pid()
    field :started_at, integer()
    field :max_distance, non_neg_integer()
  end

  typedstruct module: Landing, enforce: true do
    @typedoc """
    A scheduled landing: when (monotonic ms), whose, against what, and what
    landing does. `land` receives the caster's unit state at landing and the
    live target state, and returns the caster's updated unit state.
    """
    field :at, integer()
    field :caster, DelayedHit.caster()
    field :impact, Impact.t()
    field :land, (struct(), struct() -> struct())
  end

  @doc """
  The milliseconds between calculating a hit and landing it; 0 lands it now.

  `opts`: `:skill_id` of a skill hit, `:delivery` (`:unit` for a hit from a
  skill unit). Ground skills, skill-unit hits, Self-Destruction, an attack
  motion of at most 1 ms and the `delay_battle_damage` setting turned off all
  land at once.
  """
  @spec delay(Combatant.t(), keyword()) :: non_neg_integer()
  def delay(%Combatant{unit_type: :player, amotion: amotion}, opts)
      when is_integer(amotion) and amotion > 1 do
    if Config.delay_battle_damage?() and in_person?(opts), do: amotion, else: 0
  end

  def delay(%Combatant{}, _opts), do: 0

  defp in_person?(opts),
    do: Keyword.get(opts, :delivery) != :unit and not immediate_skill?(opts[:skill_id])

  defp immediate_skill?(nil), do: false

  defp immediate_skill?(skill_id) do
    case Catalog.by_id(skill_id) do
      {:ok, %{target_type: :ground}} -> true
      {:ok, %{name: :npc_selfdestruction}} -> true
      _other -> false
    end
  end

  @doc """
  Records the hit's target and the distance it may cover by landing: the
  distance from the attacker to `cell` (the target's cell after any push it
  was given) plus 14.
  """
  @spec capture(Combatant.t(), {integer(), integer()}, Combatant.t(), pid()) :: Impact.t()
  def capture(%Combatant{position: {x, y}}, {tx, ty}, %Combatant{} = target, pid) do
    %Impact{
      token: make_ref(),
      target: {target.unit_type, target.unit_id},
      target_pid: pid,
      started_at: System.monotonic_time(:millisecond),
      max_distance: Geometry.chebyshev_distance(x, y, tx, ty) + @travel_tolerance
    }
  end

  @doc """
  Schedules a landing in its caster's session: recorded at once when this
  process is that session, else sent to it. A caster that is gone drops it.
  """
  @spec schedule(Landing.t()) :: :ok
  def schedule(%Landing{caster: {type, id}} = landing) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, _state, pid}} when pid == self() ->
        track(landing)

      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        send(pid, {:combat, {:schedule_hit, landing}})
        :ok

      _gone ->
        :ok
    end
  end

  @doc """
  Records a landing in this process's ledger, arming one
  `{:combat, {:land_hits, at}}` timer per due millisecond.
  """
  @spec track(Landing.t()) :: :ok
  def track(%Landing{at: at} = landing) do
    ledger = Process.get(@ledger, %{})

    unless Map.has_key?(ledger, at),
      do: Process.send_after(self(), {:combat, {:land_hits, at}}, at, abs: true)

    Process.put(@ledger, Map.update(ledger, at, [landing], &(&1 ++ [landing])))
    :ok
  end

  @doc """
  Lands the batch due at `at`, in scheduling order, each against its caster's
  current state inside `session`. Each landing leaves the ledger before it runs
  and counts as pending until its own effects ran, so a recalculation they
  trigger is still held. A batch already landed lands nothing.
  """
  @spec land_due(integer(), SessionState.t()) :: SessionState.t()
  def land_due(at, session) do
    started? = is_nil(Process.get(@dealt))
    if started?, do: Process.put(@dealt, %{})
    landed = land_batch(at, session)
    if started?, do: Process.delete(@dealt)
    landed
  end

  defp land_batch(at, session) do
    case Process.get(@ledger, %{}) do
      %{^at => [landing | rest]} = ledger ->
        Process.put(
          @ledger,
          if(rest == [], do: Map.delete(ledger, at), else: %{ledger | at => rest})
        )

        previous = Process.put(@landing, landing)
        landed = land(landing, session)
        Process.put(@landing, previous)
        land_batch(at, landed)

      _none_due ->
        session
    end
  end

  defp land(%Landing{caster: {:player, _id}} = landing, %SessionState{game_state: player} = state) do
    with {:ok, _pid, target, _kind} <- resolve(landing.impact, player),
         {:ok, target} <- batch_view(landing.impact.target, target) do
      %{state | game_state: landing.land.(player, target)}
    else
      _discarded -> state
    end
  end

  # An earlier landing of the batch may have hit the target before its own
  # session took that hit (and published it): the target then has the lower
  # of the two HP values, and is dead at 0.
  defp batch_view(ref, target) do
    with hp when is_integer(hp) <- hp(target),
         remaining when is_integer(remaining) <- Map.get(Process.get(@dealt, %{}), ref) do
      if min(hp, remaining) > 0, do: {:ok, put_hp(target, min(hp, remaining))}, else: :dead
    else
      _unknown -> {:ok, target}
    end
  end

  @doc "The HP a unit state carries, nil when it carries none."
  @spec hp(struct()) :: integer() | nil
  def hp(%{stats: %{current_state: %{hp: hp}}}) when is_integer(hp), do: hp
  def hp(%{hp: hp}) when is_integer(hp), do: hp
  def hp(_target), do: nil

  defp put_hp(%{stats: %{current_state: %{hp: _}}} = target, hp),
    do: put_in(target.stats.current_state.hp, hp)

  defp put_hp(target, hp), do: %{target | hp: hp}

  @doc """
  Notes the HP a landing left `target` with (1 after a coma), so a later
  landing of the same batch reads it. Outside a batch it does nothing.
  """
  @spec record_remaining(Ref.t(), integer()) :: :ok
  def record_remaining(target, hp) do
    case Process.get(@dealt) do
      nil -> :ok
      remaining -> Process.put(@dealt, Map.put(remaining, target, hp))
    end

    :ok
  end

  @doc "Whether this process holds a pending (or landing) hit of `caster`."
  @spec pending?(caster()) :: boolean()
  def pending?(caster) do
    match?(%Landing{caster: ^caster}, Process.get(@landing)) or
      @ledger
      |> Process.get(%{})
      |> Enum.any?(fn {_at, batch} -> Enum.any?(batch, &(&1.caster == caster)) end)
  end

  @doc "Drops every pending landing of this process."
  @spec drop_all() :: :ok
  def drop_all do
    Process.delete(@ledger)
    :ok
  end

  @doc "Resolves the hit against the caster's current map and the live target."
  @spec resolve(Impact.t(), PlayerState.t()) :: {:ok, pid(), struct(), atom()} | :discard
  def resolve(
        %Impact{target: target, target_pid: pid, max_distance: reach},
        %PlayerState{} = source
      ) do
    with nil <- source.pending_map_load,
         {:ok, ^pid, unit, kind} <- TargetResolver.resolve(target),
         :ok <- TargetResolver.ensure_targetable(unit, kind),
         {:ok, ^kind, {x, y, map}} <- TargetResolver.resolve_target_position(target),
         true <-
           source.map_name == map and
             Geometry.chebyshev_distance(source.x, source.y, x, y) <= reach,
         false <- Invincibility.active?(unit) do
      {:ok, pid, unit, kind}
    else
      _unavailable -> :discard
    end
  end
end
