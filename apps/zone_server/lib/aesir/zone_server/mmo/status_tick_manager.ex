defmodule Aesir.ZoneServer.Mmo.StatusTickManager do
  @moduledoc """
  Runs every status's interval ticks and expiry on exact deadlines.

  Each live status owns one timer, armed at the earlier of its next tick and
  its expiry (`arm/3`, called by the interpreter after every store). When it
  fires, a tick that is due runs first and its next deadline is anchored to the
  tick's own deadline, not to the processing time; a tick run more than a second
  late anchors to the present instead. The entry is then re-read: an expiry that
  is due ends the status (a tick landing on the expiry runs before it) unless
  the status renews itself (`Interpreter.renewed?/3`), anything else re-arms
  from storage, so an expiry pushed later simply waits longer. A deadline whose
  stored generation changed is dropped and the replacement is armed from
  storage. A writer that shortens a stored deadline through
  `StatusStorage.update_status/4` must call `arm/3` afterwards.

  `force_tick/0` sweeps storage for everything already due (tests and
  diagnostics); `init/1` arms whatever storage holds, so a restarted manager
  loses no deadline.
  """

  use GenServer
  require Logger

  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @late_deadline_ms 1_000

  defmodule State do
    @moduledoc false
    use TypedStruct

    @type key :: {Unit.unit_type(), integer(), atom()}

    typedstruct do
      field :timers, %{key() => {reference(), pos_integer(), integer()}}, default: %{}
    end
  end

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)

    case name do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "Processes every status whose tick or expiry is already due."
  @spec force_tick() :: :ok
  def force_tick do
    GenServer.cast(server(), :force_tick)
  end

  @doc """
  Arms the deadline timer of a stored status entry.

  Re-arming the same generation at the same deadline is a no-op; a changed
  deadline replaces the pending timer. The current row decides the deadline,
  and an entry without a tick or an expiry disarms any
  pending timer.
  """
  @spec arm(Unit.unit_type(), integer(), StatusEntry.t()) :: :ok
  def arm(unit_type, unit_id, %StatusEntry{} = entry) do
    GenServer.cast(server(), {:arm, unit_type, unit_id, entry})
  end

  defp server do
    ProcessTree.get({__MODULE__, :server}) || __MODULE__
  end

  @impl true
  def init(_opts) do
    state =
      Enum.reduce(StatusStorage.get_all_statuses(), %State{}, fn
        {{unit_type, unit_id, _status_id}, entry}, state ->
          arm_entry(state, unit_type, unit_id, entry)
      end)

    {:ok, state}
  end

  @impl true
  def handle_info({:status_timer, key, generation, due_at}, state) do
    case Map.get(state.timers, key) do
      {_ref, ^generation, ^due_at} ->
        state = %{state | timers: Map.delete(state.timers, key)}
        {:noreply, process_deadline(state, key, generation, due_at)}

      _rearmed_or_cancelled ->
        {:noreply, state}
    end
  end

  def handle_info(:tick, state) do
    now_ms = System.monotonic_time(:millisecond)

    due =
      (StatusStorage.get_expired_statuses(now_ms) ++ StatusStorage.get_due_statuses(now_ms))
      |> Enum.uniq_by(fn {key, _entry} -> key end)

    state =
      Enum.reduce(due, state, fn {key, %StatusEntry{generation: generation}}, state ->
        process_deadline(state, key, generation, now_ms)
      end)

    {:noreply, state}
  end

  @impl true
  def handle_cast({:arm, unit_type, unit_id, %StatusEntry{type: status}}, state) do
    # A reused world id can have a lower generation than its previous holder.
    {:noreply, rearm(state, {unit_type, unit_id, status})}
  end

  def handle_cast(:force_tick, state) do
    send(self(), :tick)
    {:noreply, state}
  end

  # Timer bookkeeping

  defp arm_entry(
         state,
         unit_type,
         unit_id,
         %StatusEntry{type: status_id, generation: generation} = entry
       ) do
    key = {unit_type, unit_id, status_id}

    case {deadline(entry), Map.get(state.timers, key)} do
      {nil, nil} ->
        state

      {nil, {ref, _generation, _due_at}} ->
        Process.cancel_timer(ref)
        %{state | timers: Map.delete(state.timers, key)}

      {due_at, {_ref, ^generation, due_at}} ->
        state

      {due_at, pending} ->
        if pending, do: Process.cancel_timer(elem(pending, 0))
        delay = max(due_at - System.monotonic_time(:millisecond), 0)
        ref = Process.send_after(self(), {:status_timer, key, generation, due_at}, delay)
        %{state | timers: Map.put(state.timers, key, {ref, generation, due_at})}
    end
  end

  defp deadline(%StatusEntry{next_tick_at: next_tick_at, expires_at: expires_at}) do
    [next_tick_at, expires_at]
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  defp rearm(state, {unit_type, unit_id, status_id}) do
    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      %StatusEntry{} = entry -> arm_entry(state, unit_type, unit_id, entry)
      nil -> state
    end
  end

  # Deadline processing

  # Export must not split a tick's effect from the advance of its deadline.
  defp process_deadline(state, {type, id, _} = key, generation, due_at) do
    StatusStorage.with_claim(type, id, :deadline, fn ->
      UnitRegistry.with_status_target(type, id, fn ->
        process_current(state, key, generation, due_at)
      end)
    end)
  end

  defp process_current(state, {unit_type, unit_id, status_id} = key, generation, due_at) do
    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      %StatusEntry{generation: ^generation} = entry ->
        if UnitRegistry.unit_exists?(unit_type, unit_id) do
          dispatch_deadline(state, key, entry, due_at)
        else
          clear_orphaned_status(unit_type, unit_id, status_id)
          state
        end

      _replaced_or_removed ->
        rearm(state, key)
    end
  end

  # The owner consumes and re-arms this deadline in one session turn. If ownership
  # changes before delivery, import arms the still-due entry instead.
  defp dispatch_deadline(state, {:player, id, status}, %{next_tick_at: due} = entry, at)
       when status in [:sc_jailed, :sc_nochat] and due <= at do
    with {:ok, pid} <- UnitRegistry.get_player_pid(id) do
      send(pid, {:sanction_tick, entry.type, entry.generation, due})
    end

    state
  end

  defp dispatch_deadline(state, {type, id, _} = key, entry, at) do
    run_deadline(type, id, entry, at)
    rearm(state, key)
  end

  defp run_deadline(unit_type, unit_id, %StatusEntry{type: status_id} = entry, due_at) do
    if tick_due?(entry, due_at), do: run_tick(unit_type, unit_id, entry)

    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      %StatusEntry{generation: generation} = current when generation == entry.generation ->
        if expiry_due?(current, due_at), do: run_expiry(unit_type, unit_id, current)

      _replaced_or_removed ->
        :ok
    end
  end

  defp tick_due?(%StatusEntry{next_tick_at: next_tick_at}, due_at),
    do: is_integer(next_tick_at) and next_tick_at <= due_at

  defp expiry_due?(%StatusEntry{expires_at: expires_at}, due_at),
    do: is_integer(expires_at) and expires_at <= due_at

  defp run_tick(unit_type, unit_id, %StatusEntry{type: status_id} = entry) do
    Interpreter.process_tick_if_current(unit_type, unit_id, status_id, entry.generation)

    advance_next_tick(
      unit_type,
      unit_id,
      status_id,
      entry.generation,
      entry.next_tick_at,
      next_tick_deadline(entry)
    )

    notify_unit_session(unit_type, unit_id, status_id, :tick)
    if unit_type == :player, do: notify_player_session(unit_id)
  end

  @doc "Advance an owner-served minute with the same cadence as an interpreter tick."
  @spec next_tick(StatusEntry.t()) :: StatusEntry.t()
  def next_tick(entry),
    do: %{entry | next_tick_at: next_tick_deadline(entry), tick_count: entry.tick_count + 1}

  # The next tick is anchored to this tick's deadline, unless the tick ran more
  # than a second late, in which case it anchors to the present.
  defp next_tick_deadline(%StatusEntry{next_tick_at: next_tick_at, tick: tick}) do
    now_ms = System.monotonic_time(:millisecond)
    anchor = if now_ms - next_tick_at > @late_deadline_ms, do: now_ms, else: next_tick_at
    anchor + tick
  end

  # Compare-and-swap on the exact entry: a tick that replaced its own status, or a
  # concurrent re-application, leaves the newer entry untouched.
  defp advance_next_tick(unit_type, unit_id, status_id, generation, from, to) do
    case StatusStorage.get_status(unit_type, unit_id, status_id) do
      %StatusEntry{generation: ^generation, next_tick_at: ^from} = current ->
        updated = %{current | next_tick_at: to, tick_count: current.tick_count + 1}

        if StatusStorage.replace_status_if_current(
             unit_type,
             unit_id,
             status_id,
             current,
             updated
           ),
           do: :ok,
           else: advance_next_tick(unit_type, unit_id, status_id, generation, from, to)

      _replaced_or_advanced ->
        :ok
    end
  end

  defp run_expiry(unit_type, unit_id, %StatusEntry{type: status_id} = entry) do
    events =
      if Interpreter.renewed?(unit_type, unit_id, entry),
        do: [],
        else: Interpreter.expire_status_events_if_current(unit_type, unit_id, status_id, entry)

    if events != [] do
      Interpreter.run_timeout(unit_type, unit_id, status_id, entry)

      if unit_type == :player,
        do: notify_player_status_expiration(unit_id, events),
        else: notify_unit_session(unit_type, unit_id, status_id, :expired)
    end
  end

  # A unit can vanish without running its cleanup (killed session, node
  # restart), leaving its statuses behind in StatusStorage. They end as the
  # unit's removal would have ended them, and the manager keeps ticking.
  defp clear_orphaned_status(unit_type, unit_id, status_id) do
    Logger.warning("Ending orphaned status #{status_id} of missing #{unit_type} #{unit_id}")
    Interpreter.end_removed_unit_statuses(unit_type, unit_id)
  end

  # Expiration can change both stats and status-driven state such as walk speed.
  defp notify_player_status_expiration(player_id, events) do
    Enum.each(events, fn {status_id, event} ->
      PlayerEvents.notify(
        player_id,
        {:stats, {:status_changed, status_id, event}}
      )
    end)
  end

  defp notify_player_session(player_id) do
    PlayerEvents.notify(player_id, {:stats, :recalculate})
  end

  defp notify_unit_session(:homunculus, world_gid, status_id, event) do
    case UnitRegistry.get_unit(:homunculus, world_gid) do
      {:ok, {_module, _state, pid}} when is_pid(pid) ->
        GenServer.cast(pid, {:homunculus, {:status_changed, world_gid, status_id, event}})

      _ ->
        :ok
    end
  end

  defp notify_unit_session(_unit_type, _unit_id, _status_id, _event), do: :ok
end
