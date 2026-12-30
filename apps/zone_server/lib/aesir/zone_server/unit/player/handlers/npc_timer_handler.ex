defmodule Aesir.ZoneServer.Unit.Player.Handlers.NpcTimerHandler do
  @moduledoc """
  The player's NPC timer slot: rAthena's `sd->npc_timer_id`, the one timer an
  NPC can attach to a player (`initnpctimer`/`startnpctimer` with the attach
  flag, see `Npc.Session`).

  A player holds at most one slot across every NPC. `start/4` arms it at the
  first `OnTimer<ms>` label of the NPC due after the NPC's stored timer value,
  and is a no-op while a slot is armed. `stop/1` cancels whatever slot is
  armed. When a label fires (`fire/2`), the next label is armed first, then the
  label runs attached to this player at once, never queued behind an open
  dialog: it takes the dialog lock, and an open dialog is kept beneath it until
  the label ends, detaches the player or pauses for them (`NpcInteractionHandler.attach/2`).
  If the open dialog's script is running between two waits, the label starts
  only once the script waits. The slot watches the NPC session it was started
  from: when that session stops (a script reload), the slot is dropped at once
  (`npc_down/2`), as the reference's NPC unload deletes every player's slot of
  the NPC. Labels are armed from the scheduled time of the one before, as the
  reference's timer loop passes the scheduled tick to the fire.

  The player can be on another node than the NPC. The slot then stays with the
  player's session, and each label runs on the NPC's node, only while the NPC
  session the slot came from still runs there (`Npc.Session.call_home/5`).

  On logout `quit/1` drops the slot and runs the NPC's `OnTimerQuit` label,
  if it declares one, attached to this player.
  """

  alias Aesir.ZoneServer.Npc.Events, as: NpcEvents
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @quit_label "OnTimerQuit"

  @typedoc """
  An armed slot: the fire `ref`, its `SessionTimers` `timer` and the
  monotonic `deadline` it is scheduled for, the NPC `gid`, the session pid it
  was started from and the `monitor` on it, and the labels still to fire,
  the armed one first.
  """
  @type slot :: %{
          ref: reference(),
          timer: reference(),
          deadline: integer(),
          gid: non_neg_integer(),
          npc_pid: pid() | nil,
          monitor: reference() | nil,
          pending: [NpcSession.timer_entry(), ...]
        }

  @doc """
  Arms the slot for `gid` from the NPC's stored timer value `from_ms`, unless
  a slot is already armed or no label is due after `from_ms`.
  """
  @spec start(SessionState.t(), non_neg_integer(), integer(), pid() | nil) :: SessionState.t()
  def start(%{npc_timer: %{}} = state, _gid, _from_ms, _npc_pid), do: state

  def start(state, gid, from_ms, npc_pid) do
    case Enum.filter(NpcSession.schedule(gid), fn {due_ms, _label} -> due_ms > from_ms end) do
      [] ->
        state

      [{due_ms, _label} | _rest] = pending ->
        monitor = if npc_pid, do: Process.monitor(npc_pid)
        slot = %{gid: gid, npc_pid: npc_pid, monitor: monitor}
        arm(state, slot, pending, now_ms() + due_ms - from_ms)
    end
  end

  @doc "Cancels the armed slot, whichever NPC it belongs to."
  @spec stop(SessionState.t()) :: SessionState.t()
  def stop(%{npc_timer: %{timer: timer} = slot} = state) do
    SessionTimers.cancel(timer)
    if slot.monitor, do: Process.demonitor(slot.monitor, [:flush])
    %{state | npc_timer: nil}
  end

  def stop(state), do: state

  @doc """
  Drops the slot when `monitor` is its watch on the NPC session, which has
  stopped. Returns `:error` when `monitor` is not that watch.
  """
  @spec npc_down(SessionState.t(), reference()) :: {:ok, SessionState.t()} | :error
  def npc_down(%{npc_timer: %{monitor: monitor, timer: timer}} = state, monitor)
      when is_reference(monitor) do
    SessionTimers.cancel(timer)
    {:ok, %{state | npc_timer: nil}}
  end

  def npc_down(_state, _monitor), do: :error

  @doc """
  Fires the armed label when `ref` is the armed slot's: arms the next label,
  then runs this one attached to the player. A stale `ref` is ignored.
  """
  @spec fire(SessionState.t(), reference()) :: SessionState.t()
  def fire(%{npc_timer: %{ref: ref} = slot} = state, ref) do
    %{deadline: deadline, pending: [{due_ms, label} | rest]} = slot
    now = now_ms()
    tick = if (now - deadline) in 0..1000, do: deadline, else: now

    state =
      case rest do
        [] ->
          if slot.monitor, do: Process.demonitor(slot.monitor, [:flush])
          %{state | npc_timer: nil}

        [{next_ms, _label} | _more] ->
          arm(state, slot, rest, tick + next_ms - due_ms)
      end

    # The label can wait behind a running script, and the player can change
    # sessions meanwhile, so the start reads the state it is granted with.
    npc = Map.take(slot, [:gid, :npc_pid])
    start = &start_label(&1, npc, label, due_ms, :fire)
    NpcInteractionHandler.attach(state, {:start, start, npc.gid})
  end

  def fire(state, _ref), do: state

  @doc """
  Drops the slot on logout and starts the NPC's `OnTimerQuit` label attached
  to this player, at the armed label's time. Returns the started script's pid,
  or `nil` when there was no slot or no such label.
  """
  @spec quit(SessionState.t()) :: {SessionState.t(), pid() | nil}
  def quit(%{npc_timer: %{pending: [{due_ms, _label} | _rest]} = slot} = state) do
    state = stop(state)

    case start_label(state, slot, @quit_label, due_ms, :quit) do
      {:ok, pid} -> {state, pid}
      {:error, _no_handler} -> {state, nil}
    end
  end

  def quit(state), do: {state, nil}

  defp arm(state, slot, [{_due_ms, _label} | _rest] = pending, deadline) do
    ref = make_ref()
    timer = SessionTimers.send_after({:npc_timer_fire, ref}, max(deadline - now_ms(), 0))

    slot =
      slot
      |> Map.take([:gid, :npc_pid, :monitor])
      |> Map.merge(%{ref: ref, timer: timer, deadline: deadline, pending: pending})

    %{state | npc_timer: slot}
  end

  defp now_ms, do: System.monotonic_time(:millisecond)

  defp start_label(state, %{gid: gid, npc_pid: npc_pid}, label, due_ms, kind) do
    with {:ok, {module, _placement}} <- NpcRegistry.module_for_unit(gid),
         ctx = Ctx.from_session(state, {:npc, module.npc_id()}),
         ctx = %{ctx | npc_gid: gid, npc_pid: npc_pid},
         args = [gid, label, ctx, self(), due_ms, kind],
         {:ok, started} <-
           NpcSession.call_home(npc_pid, gid, NpcEvents, :trigger_timer_attached, args) do
      started
    else
      :error -> {:error, :no_handler}
      {:error, _npc_gone} = error -> error
    end
  end
end
