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
  The player's session checks its invincibility again when the damage arrives,
  since another hit may have killed and revived it meanwhile.
  A dead monster's session lands its pending hits from where it fell.

  Damage a unit returns for a hit it was dealt (Reflect Shield, equipment
  returns) lands from the returning unit's session the same way, except that
  a returning unit gone by then still lands it, as damage its target deals
  itself (`orphan`).
  """

  use TypedStruct

  alias __MODULE__
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat.Combatant
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit, as: HomunculusStateCommit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Ref
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @travel_tolerance 14
  @non_player_cap 1_000
  @ledger {__MODULE__, :ledger}
  @landing {__MODULE__, :landing}
  @dealt {__MODULE__, :dealt}

  @typedoc "The unit whose session owns a landing."
  @type caster :: {:player | :mob | :homunculus, integer()}

  @typedoc "A landed Homunculus hit's effect on its owning session."
  @type counter :: (SessionState.t() -> SessionState.t())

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
    live target state, and returns the caster's updated unit state or a
    Homunculus counter to apply to its owner's current session. `orphan`,
    when set, lands the hit at its due time once its caster is gone.
    """
    field :at, integer()
    field :caster, DelayedHit.caster()
    field :impact, Impact.t()
    field :land, (struct(), struct() -> struct() | {:counter, DelayedHit.counter()})
    field :orphan, (-> any()) | nil, enforce: false, default: nil
  end

  @doc """
  The milliseconds between calculating a hit and landing it; 0 lands it now.

  `opts`: `:skill_id` of a skill hit, `:delivery` (`:unit` for a hit from a
  skill unit). Ground skills, skill-unit hits, Self-Destruction, an attack
  motion of at most 1 ms and the `delay_battle_damage` setting turned off all
  land at once. A monster's delay is capped at one second.
  """
  @spec delay(Combatant.t(), keyword()) :: non_neg_integer()
  def delay(%Combatant{unit_type: :player, amotion: amotion}, opts)
      when is_integer(amotion) and amotion > 1 do
    if Config.delay_battle_damage?() and in_person?(opts), do: amotion, else: 0
  end

  def delay(%Combatant{unit_type: :homunculus, amotion: amotion}, opts)
      when is_integer(amotion) and amotion > 1 do
    if Config.delay_battle_damage?() and in_person?(opts),
      do: min(amotion, @non_player_cap),
      else: 0
  end

  def delay(%Combatant{unit_type: :mob, unit_id: id}, opts) do
    with true <- Config.delay_battle_damage?() and in_person?(opts),
         amotion when is_integer(amotion) and amotion > 1 <- mob_motion(id) do
      min(amotion, @non_player_cap)
    else
      _immediate -> 0
    end
  end

  def delay(%Combatant{}, _opts), do: 0

  # A monster's skill hit waits its status attack motion, which keeps a
  # database motion under the 100 ms its normal attack is held to.
  defp mob_motion(id) do
    case UnitRegistry.get_unit(:mob, id) do
      {:ok, {_module, %MobState{calculated: %{amotion: amotion}}, _pid}} -> amotion
      _gone -> nil
    end
  end

  @doc """
  The milliseconds before the damage a unit returns for a hit lands: the
  attacker's attack motion, 0 for a ground skill's hit, an attack motion of at
  most 1 ms or the `delay_battle_damage` setting turned off. Unless the
  returning unit (`reflector_type`) is a player, it is capped at one second.
  """
  @spec return_delay(Combatant.t(), atom(), integer() | nil) :: non_neg_integer()
  def return_delay(%Combatant{} = attacker, reflector_type, skill_id) do
    with true <- Config.delay_battle_damage?() and not ground_skill?(skill_id),
         motion when is_integer(motion) and motion > 1 <- motion(attacker) do
      if reflector_type == :player, do: motion, else: min(motion, @non_player_cap)
    else
      _immediate -> 0
    end
  end

  defp motion(%Combatant{unit_type: :mob, unit_id: id}), do: mob_motion(id)
  defp motion(%Combatant{amotion: amotion}), do: amotion

  defp ground_skill?(skill_id),
    do: is_integer(skill_id) and match?({:ok, %{target_type: :ground}}, Catalog.by_id(skill_id))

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
  def capture(%Combatant{} = attacker, cell, %Combatant{} = target, pid) do
    %Impact{
      token: make_ref(),
      target: {target.unit_type, target.unit_id},
      target_pid: pid,
      started_at: System.monotonic_time(:millisecond),
      max_distance: reach(attacker, cell)
    }
  end

  @doc "Measures reach to the pushed cell without restarting the hit's travel time."
  @spec update_reach(Impact.t(), Combatant.t(), {integer(), integer()}) :: Impact.t()
  def update_reach(%Impact{} = impact, %Combatant{} = attacker, cell) do
    %{impact | max_distance: reach(attacker, cell)}
  end

  defp reach(%Combatant{position: {x, y}}, {tx, ty}),
    do: Geometry.chebyshev_distance(x, y, tx, ty) + @travel_tolerance

  @doc """
  Schedules a landing in its caster's session: recorded at once when this
  process is that session, else sent to it, on whichever node it is now. A
  caster that is gone drops it, or hands it to `orphan/1`.
  """
  @spec schedule(Landing.t()) :: :ok
  def schedule(%Landing{caster: {type, id}} = landing) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, {_module, _state, pid}} when pid == self() ->
        track(landing)

      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        send(pid, {:combat, {:schedule_hit, landing}})
        :ok

      _not_here ->
        case type == :player && UnitRegistry.moved_to(id) do
          pid when is_pid(pid) ->
            send(pid, {:combat, {:schedule_hit, landing}})
            :ok

          _gone ->
            orphan(landing)
        end
    end
  end

  @doc """
  Lands a landing whose caster is gone at its due time, through its `orphan`
  function, outside any session and on the node its target is on. A landing
  without one is dropped.
  """
  @spec orphan(Landing.t()) :: :ok
  def orphan(%Landing{orphan: nil}), do: :ok

  def orphan(%Landing{at: at, orphan: orphan, impact: %Impact{target_pid: pid}}) do
    wait = max(at - System.monotonic_time(:millisecond), 0)

    {:ok, _pid} =
      Task.start(fn ->
        Process.sleep(wait)
        :erpc.call(node(pid), orphan)
      end)

    :ok
  end

  @doc """
  Records a landing in this process's ledger, arming one
  `{:combat, {:land_hits, at}}` timer per due millisecond.
  """
  @spec track(Landing.t()) :: :ok
  def track(%Landing{at: at} = landing) do
    ledger = Process.get(@ledger, %{})

    unless Map.has_key?(ledger, at) do
      wait = max(at - System.monotonic_time(:millisecond), 0)
      SessionTimers.send_after({:combat, {:land_hits, at}}, wait)
    end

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
  @spec land_due(integer(), MobState.t()) :: MobState.t()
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

  # A Homunculus lands from its owner's session, as it stands now or, once it
  # left the world, from where it last stood.
  defp land(%Landing{caster: {:homunculus, gid}} = landing, %SessionState{} = state) do
    with {:ok, homunculus, active?} <- homunculus_view(state, gid),
         true <- not active? or homunculus.map_name == state.game_state.map_name,
         {:ok, _pid, target, _kind} <- resolve(landing.impact, homunculus),
         {:ok, target} <- batch_view(landing.impact.target, target) do
      case landing.land.(homunculus, target) do
        {:counter, counter} ->
          counter.(state)

        landed when active? and landed != homunculus ->
          HomunculusStateCommit.commit(state, landed)

        _unchanged ->
          state
      end
    else
      _discarded -> state
    end
  end

  defp land(%Landing{caster: {:mob, _id}} = landing, %MobState{} = mob) do
    with {:ok, _pid, target, _kind} <- resolve(landing.impact, mob),
         {:ok, target} <- batch_view(landing.impact.target, target) do
      landing.land.(mob, target)
    else
      _discarded -> mob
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

  @doc "Whether this process is landing a delayed hit now."
  @spec landing?() :: boolean()
  def landing?, do: Process.get(@landing) != nil

  @doc "Whether any hit in this session is waiting to land or still applying its effects."
  @spec pending?() :: boolean()
  def pending?, do: landing?() or map_size(Process.get(@ledger, %{})) > 0

  @doc "Whether this process holds a pending (or landing) hit of `caster`."
  @spec pending?(caster()) :: boolean()
  def pending?(caster) do
    match?(%Landing{caster: ^caster}, Process.get(@landing)) or
      @ledger
      |> Process.get(%{})
      |> Enum.any?(fn {_at, batch} -> Enum.any?(batch, &(&1.caster == caster)) end)
  end

  @doc "When this process's last pending landing is due, nil when none is."
  @spec last_due() :: integer() | nil
  def last_due do
    case Map.keys(Process.get(@ledger, %{})) do
      [] -> nil
      due -> Enum.max(due)
    end
  end

  @doc """
  Drops every pending landing of this process, as its caster leaves the
  world; each one with an `orphan` still lands (`orphan/1`).
  """
  @spec drop_all() :: :ok
  def drop_all do
    for {_at, batch} <- Process.delete(@ledger) || %{}, landing <- batch, do: orphan(landing)
    :ok
  end

  @doc "Resolves the hit against the caster's current map and the live target."
  @spec resolve(Impact.t(), PlayerState.t() | MobState.t() | HomunculusState.t()) ::
          {:ok, pid(), struct(), atom()} | :discard
  def resolve(
        %Impact{target: target, target_pid: pid, max_distance: reach},
        source
      ) do
    with nil <- map_load(source),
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

  defp map_load(%PlayerState{pending_map_load: pending}), do: pending
  defp map_load(_source), do: nil

  defp homunculus_view(%SessionState{homunculus: %HomunculusState{world_gid: gid} = h}, gid),
    do: {:ok, h, true}

  defp homunculus_view(
         %SessionState{departed_homunculus: %HomunculusState{world_gid: gid} = h},
         gid
       ),
       do: {:ok, h, false}

  defp homunculus_view(_state, _gid), do: :gone
end
