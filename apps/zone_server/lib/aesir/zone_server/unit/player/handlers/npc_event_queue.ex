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
  """

  require Logger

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

  @typedoc "A queued event: the target NPC gid and its label."
  @type event :: {non_neg_integer(), String.t()}

  @doc """
  Runs `label` on `gid` for this player now, or queues it while the player is
  busy. `module` is the NPC module when the caller already resolved it;
  otherwise it is looked up in the registry. A label the module does not
  declare is logged and ignored.
  """
  @spec dispatch(SessionState.t(), non_neg_integer(), String.t(), module() | nil) ::
          SessionState.t()
  def dispatch(state, gid, label, module \\ nil) do
    if SessionState.in_script?(state) do
      enqueue(state, gid, label)
    else
      case start_attached(state, gid, label, module) do
        {:ok, state} -> state
        {:error, reason} when reason in [:disabled, :touch_refused] -> release(state)
        {:error, _reason} -> state
      end
    end
  end

  @doc "Appends the event, or logs and drops it when both slots are taken."
  @spec enqueue(SessionState.t(), non_neg_integer(), String.t()) :: SessionState.t()
  def enqueue(state, gid, label) do
    queue = queue(state)

    if length(queue) < @max_queued do
      Map.put(state, :npc_event_queue, queue ++ [{gid, label}])
    else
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

      [{gid, label} | rest] ->
        SessionTimers.send_after({:npc, {:run_queued_event, gid, label}}, @dequeue_delay_ms)
        Map.put(state, :npc_event_queue, rest)
    end
  end

  @doc """
  Runs a dequeued event: re-queued when the player is busy again, dropped
  (popping the next) when it can no longer run, started otherwise.
  """
  @spec run_queued(SessionState.t(), non_neg_integer(), String.t()) :: SessionState.t()
  def run_queued(state, gid, label) do
    if SessionState.in_script?(state) do
      enqueue(state, gid, label)
    else
      case start_attached(state, gid, label) do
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
  @spec start_attached(SessionState.t(), non_neg_integer(), String.t(), module() | nil) ::
          {:ok, SessionState.t()} | {:error, term()}
  def start_attached(state, gid, label, module \\ nil) do
    with {:ok, module} <- resolve_module(gid, module),
         true <- NpcSession.enabled?(gid) || {:error, :disabled},
         true <- label not in @touch_labels or touch_allowed?(state.game_state, gid),
         {:ok, pid} <-
           NpcEvents.trigger_attached(gid, label, event_ctx(state, module, gid), self()) do
      ref = Process.monitor(pid)
      {:ok, SessionState.hold_npc_dialog(state, {pid, ref, gid})}
    else
      false ->
        {:error, :touch_refused}

      {:error, :disabled} = refused ->
        refused

      {:error, reason} ->
        Logger.warning("npc event: #{inspect(reason)} for #{inspect(label)} (gid #{gid})")
        {:error, reason}
    end
  end

  defp resolve_module(_gid, module) when is_atom(module) and not is_nil(module), do: {:ok, module}

  defp resolve_module(gid, nil) do
    case NpcRegistry.module_for_unit(gid) do
      {:ok, {module, _placement}} -> {:ok, module}
      :error -> {:error, :no_npc}
    end
  end

  defp event_ctx(state, module, gid) do
    state
    |> Ctx.from_session({:npc, module.npc_id()})
    |> Map.put(:npc_gid, gid)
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

  defp queue(state), do: Map.get(state, :npc_event_queue, [])
end
