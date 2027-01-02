defmodule Aesir.ZoneServer.Script.Interaction do
  @moduledoc """
  The suspendable process backing one NPC or item-menu interaction.

  Started by the player session with an NPC callback or an item's helper
  entry function, it runs straight-line and lets the blocking dialog primitives
  (`Aesir.ZoneServer.Script.Dsl.next/1`/`select/2`/`input/2`) suspend on the
  client by `receive`-ing the routed `NpcInteract`. `close/1` after a `mes`
  waits the same way for the player to close the window; any normal return
  with un-flushed `mes` text flushes a terminal `CLOSE` frame without waiting.
  Then the process exits `:normal`.

  This is a straight-line coroutine, not a `GenServer`: the sequential
  `mes; next; select` authoring style only works because the script *is* the
  process, blocking in place.

  ## Lifecycle (supervised Task, two one-directional monitors, no links)

  The process runs as a `:temporary` child of
  `Aesir.ZoneServer.Npc.InteractionSupervisor` — supervised for graceful
  shutdown and observability, but never restarted (a half-finished dialog can't
  resume). It is **not** linked to the session.

  The session **monitors** this process and clears its interaction lock on the
  `:DOWN` — fired identically for a normal exit, a `close`, an idle timeout, and
  a crash, so the lock always clears and the session always survives. This
  process **monitors the session** in turn (the ref lives on `ctx.session_ref`)
  so its blocking `receive` exits cleanly if the session dies. There is no
  `Process.link` between them: a link is bidirectional and would propagate an
  interaction crash to the session, defeating the crash isolation a monitor
  preserves.

  A script started through `Npc.Session.call_home/5` (its ctx has an `npc_pid`)
  first waits for the session to take it (`hold/1`). The session can be on another
  node and give up on a slow start, and a script no session holds must not run:
  it ends when the session does, or after five seconds.

  The process runs on the node of its NPC. A player who moves to another node
  keeps it: the session they left stays up while this process monitors it, and
  passes the script's requests and packets on.
  """

  alias Aesir.Commons.Metrics
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl

  @typep entry_fn :: (Ctx.t() -> term())

  @supervisor Aesir.ZoneServer.Npc.InteractionSupervisor
  @hold_timeout_ms 5_000

  @spec supervisor() :: Supervisor.supervisor()
  defp supervisor do
    ProcessTree.get({Aesir.ZoneServer.Npc.InteractionSupervisor, :server}) || @supervisor
  end

  @doc """
  Starts a supervised, unlinked interaction process for `module`, returning its pid.

  `base_ctx` is the context the session built (player snapshot, connection,
  `npc_gid`); the spawned process fills in its own `interaction_pid` and the
  `session_ref` monitoring `session_pid`, then runs `entry_fn.(ctx)`.

  `entry_fn` defaults to `module.on_talk/1`, the click-driven entry point;
  callers dispatching an attached event (`OnTouch`, `doevent`, ...) pass
  `fn ctx -> module.on_event(label, ctx) end` instead.
  """
  @spec start(pid(), module(), Ctx.t()) :: {:ok, pid()} | {:error, term()}
  def start(session_pid, module, %Ctx{} = base_ctx) do
    start(session_pid, module, base_ctx, &module.on_talk/1)
  end

  @spec start(pid(), module(), Ctx.t(), entry_fn()) :: {:ok, pid()} | {:error, term()}
  def start(session_pid, module, %Ctx{} = base_ctx, entry_fn) when is_function(entry_fn, 1) do
    Task.Supervisor.start_child(supervisor(), fn ->
      run(base_ctx, module, session_pid, entry_fn)
    end)
  end

  @doc """
  Lets a script that waits for its session run: the session that calls this holds
  the player for it before it handles another message.
  """
  @spec hold(pid()) :: :ok
  def hold(script) do
    send(script, :script_held)
    :ok
  end

  @doc """
  The interaction entry point: monitors the session, runs `on_talk`, then exits.

  Public so it can be the function handed to `Task.Supervisor.start_child/2`.
  """
  @spec run(Ctx.t(), module(), pid()) :: no_return()
  def run(%Ctx{} = base_ctx, module, session_pid) do
    run(base_ctx, module, session_pid, &module.on_talk/1)
  end

  @spec run(Ctx.t(), module(), pid(), entry_fn()) :: no_return()
  def run(%Ctx{} = base_ctx, _module, session_pid, entry_fn) when is_function(entry_fn, 1) do
    session_ref = Process.monitor(session_pid)

    ctx = %{
      base_ctx
      | interaction_pid: self(),
        session_pid: session_pid,
        session_ref: session_ref
    }

    if held?(ctx), do: ctx |> run_entry(:attached, entry_fn) |> auto_close()

    exit(:normal)
  end

  @spec held?(Ctx.t()) :: boolean()
  defp held?(%Ctx{npc_pid: nil}), do: true

  defp held?(%Ctx{session_ref: session_ref}) do
    receive do
      :script_held -> true
      {:DOWN, ^session_ref, :process, _pid, _reason} -> false
    after
      @hold_timeout_ms ->
        Metrics.record(:"aesir.npc.script.timeouts", 1, %{kind: "hold"})
        false
    end
  end

  @doc "Runs one callback, timing NPC wall time including dialog waits and sleeps."
  @spec run_entry(Ctx.t(), :attached | :detached, entry_fn()) :: term()
  def run_entry(%Ctx{source: {:npc, _}} = ctx, kind, entry_fn) do
    if Metrics.enabled?() do
      measure(ctx, Atom.to_string(kind), entry_fn)
    else
      invoke(ctx, entry_fn)
    end
  end

  def run_entry(%Ctx{} = ctx, _kind, entry_fn), do: invoke(ctx, entry_fn)

  defp measure(ctx, kind, entry_fn) do
    start = System.monotonic_time()

    try do
      result = invoke(ctx, entry_fn)

      if halted?(result),
        do: Metrics.record(:"aesir.npc.script.errors", 1, %{kind: kind, reason: "halt"})

      result
    catch
      :exit, :normal ->
        exit(:normal)

      class, reason ->
        Metrics.record(:"aesir.npc.script.errors", 1, %{kind: kind, reason: "crash"})
        :erlang.raise(class, reason, __STACKTRACE__)
    after
      Metrics.elapsed(:"aesir.npc.script.duration", start, %{kind: kind})
    end
  end

  defp halted?(%Ctx{status: {:error, _}}), do: true
  defp halted?({%Ctx{status: {:error, _}}, _}), do: true
  defp halted?(_), do: false

  # A script's close/end unwinds with its final context, not a crash.
  defp invoke(ctx, entry_fn) do
    entry_fn.(ctx)
  catch
    :throw, {:script_end, %Ctx{} = ctx} -> ctx
  end

  # Honors the design's "un-flushed mes on normal return auto-flushes a CLOSE":
  # if on_talk returns a ctx (or {ctx, _}) still carrying buffered page text, a
  # CLOSE frame is emitted so the client window always terminates. A ctx whose
  # page is already empty (the common `close/1` path) sends nothing more.
  @spec auto_close(term()) :: :ok | Ctx.t()
  defp auto_close(%Ctx{page: []}), do: :ok

  # The script has ended, so this frame is no wait for the player: the
  # dialog it took over comes back (`mes_active` off skips the wait).
  defp auto_close(%Ctx{} = ctx), do: _ = Dsl.close(%{ctx | mes_active: false})

  defp auto_close({%Ctx{} = ctx, _value}), do: auto_close(ctx)
  defp auto_close(_other), do: :ok
end
