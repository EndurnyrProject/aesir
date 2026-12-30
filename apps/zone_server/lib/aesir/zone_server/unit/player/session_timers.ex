defmodule Aesir.ZoneServer.Unit.Player.SessionTimers do
  @moduledoc """
  The timers a player session arms for itself, kept so they can move with the
  player to a session on another node.

  A timer is known by a handle that stays the same across moves. The native
  timer sends only `{SessionTimers, handle}`; the message, its shape and its due
  time live in a table in the session's process dictionary, so code holding only
  a player state or a companion runtime can arm and cancel one. The session
  passes what it receives through `dispatch/1`, which gives each message back
  once: a cancelled timer never delivers, even when it had already fired.

  `export/0` stops the timers and hands the table over, `import/1` arms them
  again under the same handles. A timer that fired just before the export stays
  in flight: its message is on its way to the old session, which forwards it, and
  no new timer is armed for it.

  A process `init/0` did not mark as a session (a monster's session, a script)
  gets plain timers, whose handle is the native reference.
  """

  alias Aesir.Commons.Metrics

  @table {__MODULE__, :table}

  @typedoc """
  A timer as it moves between sessions. `due_at` is in the monotonic
  milliseconds of the node it was armed on; whoever imports it on another node
  converts it first.
  """
  @type pending :: %{
          handle: reference(),
          ref: reference() | nil,
          kind: :message | :timeout,
          msg: term(),
          due_at: integer(),
          state: :armed | :in_flight
        }

  @doc "Marks the calling process as a player session, with no timers."
  @spec init() :: :ok
  def init do
    Process.put(@table, %{})
    :ok
  end

  @doc "Delivers `msg` to the calling process after `delay` milliseconds."
  @spec send_after(term(), non_neg_integer()) :: reference()
  def send_after(msg, delay) do
    if session?(), do: arm(:message, msg, delay), else: Process.send_after(self(), msg, delay)
  end

  @doc "Delivers `{:timeout, handle, msg}` to the calling process after `delay` milliseconds."
  @spec start_timer(non_neg_integer(), term()) :: reference()
  def start_timer(delay, msg) do
    if session?(), do: arm(:timeout, msg, delay), else: :erlang.start_timer(delay, self(), msg)
  end

  @doc """
  Cancels a timer and returns the milliseconds it had left, or `false` when it
  had fired or is unknown. Its message is dropped if it is still to come.
  """
  @spec cancel(reference()) :: non_neg_integer() | false
  def cancel(handle) do
    case pop(handle) do
      nil -> Process.cancel_timer(handle)
      %{ref: nil} -> false
      %{ref: ref} -> Process.cancel_timer(ref)
    end
  end

  @doc "The milliseconds a timer has left, or `false` when it has fired or is unknown."
  @spec read(reference()) :: non_neg_integer() | false
  def read(handle) do
    case Process.get(@table) do
      %{^handle => %{ref: nil}} -> false
      %{^handle => %{ref: ref}} -> Process.read_timer(ref)
      _unknown -> Process.read_timer(handle)
    end
  end

  @doc """
  Turns a received message into what the session should handle: the timer's own
  message the first time, `:stale` for one already handled or cancelled, and
  `:not_a_timer` for anything else.
  """
  @spec dispatch(term()) :: {:deliver, term()} | :stale | :not_a_timer
  def dispatch({__MODULE__, handle}) do
    case pop(handle) do
      nil ->
        :stale

      %{kind: kind, msg: msg, due_at: due_at} ->
        record_lateness(msg, due_at)
        {:deliver, if(kind == :timeout, do: {:timeout, handle, msg}, else: msg)}
    end
  end

  def dispatch(_message), do: :not_a_timer

  @doc "Stops every timer of this session and returns them for the session that takes over."
  @spec export() :: [pending()]
  def export, do: @table |> Process.put(%{}) |> Map.values() |> Enum.map(&stop/1)

  @doc """
  Moves exported timers to a clock `delta` milliseconds ahead of the one they
  were armed on, with the landing time a delayed hit's timer names.
  """
  @spec rebase([pending()], integer()) :: [pending()]
  def rebase(pending, delta) do
    Enum.map(pending, fn entry ->
      %{entry | due_at: entry.due_at + delta, msg: rebase_message(entry.msg, delta)}
    end)
  end

  defp rebase_message({:combat, {:land_hits, at}}, delta), do: {:combat, {:land_hits, at + delta}}
  defp rebase_message(msg, _delta), do: msg

  @doc "Takes over another session's timers, arming those that had not fired for their due time."
  @spec import([pending()]) :: :ok
  def import(pending) do
    timers = Map.new(pending, &{&1.handle, resume(&1)})
    Process.put(@table, Map.merge(Process.get(@table), timers))
    :ok
  end

  defp session?, do: Process.get(@table) != nil

  defp arm(kind, msg, delay) do
    handle = make_ref()
    due_at = System.monotonic_time(:millisecond) + delay
    entry = %{handle: handle, ref: nil, kind: kind, msg: msg, due_at: due_at, state: :armed}
    Process.put(@table, Map.put(Process.get(@table), handle, start(entry, delay)))
    handle
  end

  defp start(entry, delay),
    do: %{entry | ref: Process.send_after(self(), {__MODULE__, entry.handle}, delay)}

  defp pop(handle) do
    case Process.get(@table) do
      %{^handle => entry} = timers ->
        Process.put(@table, Map.delete(timers, handle))
        entry

      _unknown ->
        nil
    end
  end

  # Still in flight from an earlier move.
  defp stop(%{ref: nil} = entry), do: entry

  defp stop(entry) do
    state = if Process.cancel_timer(entry.ref), do: :armed, else: :in_flight
    %{entry | ref: nil, state: state}
  end

  defp resume(%{state: :in_flight} = entry), do: entry

  defp resume(%{state: :armed} = entry),
    do: start(entry, max(entry.due_at - System.monotonic_time(:millisecond), 0))

  # Measured here from the entry, so no message carries a time of its own.
  defp record_lateness({:combat, {:auto_attack, _target_id}}, due_at) do
    if Metrics.enabled?(), do: Metrics.timer("combat", due_at)
  end

  defp record_lateness(_msg, _due_at), do: :ok
end
