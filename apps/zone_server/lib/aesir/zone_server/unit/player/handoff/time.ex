defmodule Aesir.ZoneServer.Unit.Player.Handoff.Time do
  @moduledoc """
  Moves the instants a player arrives with to this node's clock.

  Every node reads its own monotonic clock, and two of them share no origin. The
  arriving session measures how far apart the two are (`measure/1`), pulls the
  export and moves its own copy once (`rebase/2`). What passed between the export
  and the arrival counts, since a deadline stays at the same moment in time. The
  source keeps its copy, still in its own time, in case the arrival fails.

  A message an old session forwards can hold an instant too: `local/1` moves the
  one it names together with the node it was read on.

  Only the fields listed here hold instants. Durations, counters, generations
  and wall times are left alone.
  """

  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit, as: HomunculusStateCommit
  alias Aesir.ZoneServer.Unit.Player.Handoff.Export
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  # A measure takes five reads and 1 s at most, whatever comes first.
  @attempts 5
  @measure_us 1_000_000
  @read_timeout_ms 200
  # The doubt is half the round trip plus 1 ms for rounding, 20 ms at most.
  @widest_round_trip_us 38_000

  @typedoc "Reads another node's clock (microseconds), waiting at most so many milliseconds."
  @type read :: (node(), pos_integer() -> integer() | :error)

  @typedoc "This node's clock (microseconds)."
  @type clock :: (-> integer())

  @typedoc "An instant with the node whose clock it was read on."
  @type foreign :: {integer(), node()}

  @doc """
  The milliseconds this node's clock is ahead of `source`'s, at most 20 ms off.
  Takes the first good read. Five bad or failed ones, or no good one within 1 s
  of the start, are a failure: an answer that comes later than that is not used.
  """
  @spec measure(node(), read(), clock()) :: {:ok, integer()} | {:error, :handoff_failed}
  def measure(source, read \\ &read/2, clock \\ &clock/0)
  def measure(source, _read, _clock) when source == node(), do: {:ok, 0}

  def measure(source, read, clock) do
    deadline = clock.() + @measure_us

    Enum.reduce_while(1..@attempts, {:error, :handoff_failed}, fn _attempt, failed ->
      before = clock.()
      left_ms = div(deadline - before, 1_000)
      reading = if left_ms > 0, do: read.(source, min(left_ms, @read_timeout_ms)), else: :error
      later = clock.()

      cond do
        later > deadline ->
          {:halt, failed}

        is_integer(reading) and later - before <= @widest_round_trip_us ->
          {:halt, {:ok, round(((before + later) / 2 - reading) / 1_000)}}

        true ->
          {:cont, failed}
      end
    end)
  end

  defp clock, do: System.monotonic_time(:microsecond)

  defp read(source, timeout) do
    :erpc.call(source, :erlang, :monotonic_time, [:microsecond], timeout)
  catch
    :error, {:erpc, _reason} -> :error
  end

  @doc "A forwarded instant on this node's clock, if its own node's can be measured."
  @spec local(foreign(), read(), clock()) :: {:ok, integer()} | {:error, :handoff_failed}
  def local({at, source}, read \\ &read/2, clock \\ &clock/0) do
    with {:ok, delta} <- measure(source, read, clock), do: {:ok, at + delta}
  end

  @doc "Moves every instant of an export by `delta` milliseconds. Never apply it twice."
  @spec rebase(Export.t(), integer()) :: Export.t()
  def rebase(%Export{} = export, delta) do
    %{
      export
      | session: rebase_session(export.session, delta),
        statuses: Enum.map(export.statuses, &StatusStorage.rebase_unit(&1, delta)),
        timers: SessionTimers.rebase(export.timers, delta)
    }
  end

  defp rebase_session(%SessionState{} = state, delta) do
    homunculus = rebase_homunculus(state.homunculus, state.homunculus_runtime, delta)

    state =
      state
      |> shift([:canlog_at, :input_at, :equip_lock_until], delta)
      |> HomunculusStateCommit.replace_detached(homunculus)

    %{
      state
      | progress_bar: shift(state.progress_bar, [:deadline], delta),
        npc_timer: shift(state.npc_timer, [:deadline], delta),
        pending_trade_invite: shift(state.pending_trade_invite, [:expires_at], delta),
        game_state: rebase_player(state.game_state, delta),
        homunculus_runtime: rebase_runtime(state.homunculus_runtime, delta),
        pet_runtime:
          shift(state.pet_runtime, [:next_walk_at_ms, :can_move_at_ms, :can_act_at_ms], delta)
    }
  end

  defp rebase_player(%PlayerState{spirit_spheres: spheres} = player, delta) do
    delays = [:act_delay_until, :walk_delay_until, :attack_lock_until, :last_attack_timestamp]

    player =
      player
      |> shift([:last_warp_at, :last_emote_at], delta)
      |> shift_set(delays, delta)

    entries = Enum.map(spheres.entries, &shift(&1, [:expires_at], delta))

    %{
      player
      | skill_cooldowns: shift_values(player.skill_cooldowns, delta),
        combo: shift_set(player.combo, [:deadline], delta),
        taekwon_combo: shift(player.taekwon_combo, [:deadline], delta),
        spirit_spheres: %{spheres | entries: entries},
        spirit_sphere_timer_plan: shift(player.spirit_sphere_timer_plan, [:expires_at], delta),
        pending_step: shift_step(player.pending_step, delta),
        casting: shift(player.casting, [:started_at, :fixed_until, :total_until], delta)
    }
  end

  # A companion out of play keeps its cooldowns as remainders, not deadlines.
  defp rebase_homunculus(nil, _runtime, _delta), do: nil

  defp rebase_homunculus(%HomunculusState{} = homunculus, runtime, delta) do
    homunculus = shift_set(homunculus, [:walk_delay_until, :act_delay_until], delta)

    if runtime.clocks_online,
      do: %{homunculus | cooldowns: shift_values(homunculus.cooldowns, delta)},
      else: homunculus
  end

  defp rebase_runtime(%Runtime{} = runtime, delta) do
    instants = [
      :active_deadline_ms,
      :hp_regen_deadline_ms,
      :sp_regen_deadline_ms,
      :last_basic_attack_at_ms
    ]

    runtime = shift(runtime, instants, delta)
    %{runtime | movement_step: shift_step(runtime.movement_step, delta)}
  end

  defp shift(nil, _keys, _delta), do: nil
  defp shift(holder, keys, delta), do: update(holder, keys, &if(&1, do: &1 + delta))

  # For the fields where 0 means none is set.
  defp shift_set(holder, keys, delta),
    do: update(holder, keys, &if(&1 in [nil, 0], do: &1, else: &1 + delta))

  defp shift_values(deadlines, delta),
    do: Map.new(deadlines, fn {key, deadline} -> {key, deadline + delta} end)

  defp shift_step(nil, _delta), do: nil
  defp shift_step(step, delta), do: put_elem(step, 0, elem(step, 0) + delta)

  defp update(holder, keys, move),
    do: Enum.reduce(keys, holder, fn key, holder -> Map.update!(holder, key, move) end)
end
