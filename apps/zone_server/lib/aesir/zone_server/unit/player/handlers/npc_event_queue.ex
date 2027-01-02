defmodule Aesir.ZoneServer.Unit.Player.Handlers.NpcEventQueue do
  @moduledoc """
  Player-attached NPC events (`OnTouch_`, `OnTouch`, `OnMyMobDead`, ...) and
  the queue they wait in while the player is busy.

  A busy player queues up to two events. When the interaction lock releases,
  `release/1` schedules the first event for 100 ms later. If the player is
  busy again, it goes to the back of the queue.

  Immediate and queued events check the NPC at start time. A disabled NPC
  releases the next event instead of running. `OnTouch` and `OnTouch_` also
  release the next event if the player is outside the trigger bounds, NPC
  clicks are blocked or the NPC is cloaked. Hiding alone blocks neither.

  An event keeps the NPC session it was raised for. The player can be on
  another node by the time it starts: the NPC is then checked, and the event
  run, on the node of that session, and an NPC whose session stopped or
  restarted since runs nothing (`Npc.Session.call_home/5`).
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.ZoneServer.Npc.Events, as: NpcEvents
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @max_queued 2
  @dequeue_delay_ms 100
  @touch_labels ["OnTouch_", "OnTouch"]

  @typedoc "A queued event: the target NPC gid, its label and the NPC session it is for."
  @type event :: {non_neg_integer(), String.t(), pid()}

  @doc """
  Runs `label` on `gid` for this player now, or queues it while the player is
  busy. `module` is the NPC module when the caller already resolved it;
  otherwise it is looked up in the registry. A label the module does not
  declare is logged and ignored. `npc_pid` is the NPC session an event raised
  outside this session is for; without it the NPC is one of this node.
  """
  @spec dispatch(SessionState.t(), non_neg_integer(), String.t(), module() | nil, pid() | nil) ::
          SessionState.t()
  def dispatch(state, gid, label, module \\ nil, npc_pid \\ nil) do
    if SessionState.in_script?(state) do
      enqueue(state, gid, label, npc_pid)
    else
      case start_attached(state, gid, label, module, npc_pid) do
        {:ok, state} -> state
        {:error, reason} when reason in [:disabled, :touch_refused] -> release(state)
        {:error, _reason} -> state
      end
    end
  end

  @doc "Appends the event, or logs and drops it when both slots are taken."
  @spec enqueue(SessionState.t(), non_neg_integer(), String.t(), pid() | nil) ::
          SessionState.t()
  def enqueue(state, gid, label, npc_pid \\ nil) do
    queue = queue(state)

    if length(queue) < @max_queued do
      event = {gid, label, npc_pid || NpcSession.ensure_started(gid)}
      record_queue(if queue == [], do: "first_slot", else: "last_slot")
      Map.put(state, :npc_event_queue, queue ++ [event])
    else
      record_queue("dropped")
      Logger.warning("npc event queue full, dropping #{inspect(label)} for gid #{gid}")
      state
    end
  end

  @doc """
  Pops the head of the queue and schedules it to run after the dequeue
  delay. Called when whatever made the player busy ends.
  """
  @spec release(SessionState.t()) :: SessionState.t()
  def release(state) do
    case queue(state) do
      [] ->
        state

      [{gid, label, npc_pid} | rest] ->
        event = {:run_queued_event, gid, label, npc_pid}
        SessionTimers.send_after({:npc, event}, @dequeue_delay_ms)
        record_queue("released")
        Map.put(state, :npc_event_queue, rest)
    end
  end

  @doc """
  Runs a dequeued event: re-queued when the player is busy again, dropped
  (popping the next) when it can no longer run, started otherwise.
  """
  @spec run_queued(SessionState.t(), non_neg_integer(), String.t(), pid() | nil) ::
          SessionState.t()
  def run_queued(state, gid, label, npc_pid \\ nil) do
    if SessionState.in_script?(state) do
      enqueue(state, gid, label, npc_pid)
    else
      case start_attached(state, gid, label, nil, npc_pid) do
        {:ok, state} -> state
        {:error, _reason} -> release(state)
      end
    end
  end

  @doc """
  Starts `label` on `gid` as an attached interaction and takes the
  interaction lock. The caller has already ruled out a busy player. A
  disabled NPC runs nothing.
  """
  @spec start_attached(
          SessionState.t(),
          non_neg_integer(),
          String.t(),
          module() | nil,
          pid() | nil
        ) :: {:ok, SessionState.t()} | {:error, term()}
  def start_attached(state, gid, label, module \\ nil, npc_pid \\ nil) do
    with {:ok, module} <- resolve_module(gid, module),
         {:ok, pid} <- start_on_npc_node(gid, label, event_ctx(state, module, gid, npc_pid)) do
      ref = Process.monitor(pid)
      {:ok, SessionState.hold_npc_dialog(state, {pid, ref, gid})}
    else
      {:error, reason} when reason in [:disabled, :touch_refused] ->
        {:error, reason}

      {:error, reason} ->
        Logger.warning("npc event: #{inspect(reason)} for #{inspect(label)} (gid #{gid})")
        {:error, reason}
    end
  end

  defp start_on_npc_node(gid, label, ctx) do
    args = [gid, label, ctx, self()]

    with {:ok, started} <- NpcSession.call_home(ctx.npc_pid, gid, __MODULE__, :start_here, args),
         do: started
  end

  @doc """
  Starts `label` on `gid`, an NPC of this node, for the player of `ctx`, whose
  session `session_pid` may be on another one.
  """
  @spec start_here(non_neg_integer(), String.t(), Ctx.t(), pid()) ::
          {:ok, pid()} | {:error, term()}
  def start_here(gid, label, ctx, session_pid) do
    cond do
      not NpcSession.enabled?(gid) ->
        {:error, :disabled}

      label in @touch_labels and not touch_allowed?(ctx.game_state, gid) ->
        {:error, :touch_refused}

      true ->
        NpcEvents.trigger_attached(gid, label, ctx, session_pid)
    end
  end

  defp resolve_module(_gid, module) when is_atom(module) and not is_nil(module), do: {:ok, module}

  defp resolve_module(gid, nil) do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {module, _placement}} -> {:ok, module}
      :error -> {:error, :no_npc}
    end
  end

  defp event_ctx(state, module, gid, npc_pid) do
    ctx = Ctx.from_session(state, {:npc, module.npc_id()})
    %{ctx | npc_gid: gid, npc_pid: npc_pid}
  end

  defp touch_allowed?(game_state, gid) do
    not ActionBlocks.blocked?(game_state, :npc_click) and not NpcSession.cloaked?(gid) and
      within_trigger?(game_state, gid)
  end

  # Event starts check coordinates only, unlike movement which also checks the map.
  defp within_trigger?(game_state, gid) do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {_, %Placement{x: x, y: y, trigger: {xs, ys}}}} when x > 0 and y > 0 ->
        game_state.x in (x - xs)..(x + xs) and game_state.y in (y - ys)..(y + ys)

      {:ok, _unbounded} ->
        true

      :error ->
        false
    end
  end

  defp record_queue(event), do: Metrics.record(:"aesir.npc.event_queue", 1, %{event: event})

  defp queue(state), do: Map.get(state, :npc_event_queue, [])
end
