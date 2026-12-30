defmodule Aesir.ZoneServer.Npc.EventsTest do
  use ExUnit.Case, async: false

  @moduletag :capture_log

  import Aesir.TestWait
  import ExUnit.CaptureLog

  alias Aesir.Net.NpcDialog
  alias Aesir.Net.NpcInteract
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.InteractionSupervisor
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcEventQueue
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcTimerHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState

  defmodule NamedNpcA do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 10, y: 10, sprite: 58, name: "Dup", unique_name: "Dup#pt"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnStart", ctx) do
      send(:events_test_probe, {:fired, __MODULE__, ctx.npc_gid})
      ctx
    end
  end

  defmodule NamedNpcB do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 20, y: 20, sprite: 58, name: "Dup", unique_name: "Dup#pt"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnStart", ctx) do
      send(:events_test_probe, {:fired, __MODULE__, ctx.npc_gid})
      ctx
    end
  end

  defmodule OtherNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 30, y: 30, sprite: 58, name: "Other"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnOther", ctx) do
      send(:events_test_probe, {:fired, __MODULE__, ctx.npc_gid})
      ctx
    end
  end

  defmodule CrashingNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 40, y: 40, sprite: 58, name: "Crash"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnCrash", _ctx), do: raise("boom")
  end

  defmodule ExitingNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 45, y: 45, sprite: 58, name: "Exit"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnExit", _ctx) do
      send(:events_test_probe, {:exiting, self()})

      receive do
        :exit -> exit(:boom)
      end
    end
  end

  defmodule DialogNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 50, y: 50, sprite: 58, name: "Dialog"}]

    @impl true
    def on_talk(ctx), do: ctx |> mes("talk") |> close()

    @impl true
    def on_event("OnTouch", ctx), do: ctx |> mes("touched") |> close()
  end

  defmodule RaisedNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 55, y: 55, sprite: 58, name: "Raised"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTimer30", ctx), do: ran(ctx, "OnTimer30")
    def on_event("OnHit", ctx), do: ran(ctx, "OnHit")

    defp ran(ctx, label) do
      send(:events_test_probe, {:ran, label})
      ctx
    end
  end

  setup do
    Aesir.TestProbe.register!(:events_test_probe)
    on_exit(fn -> :persistent_term.erase(Registry) end)
    :ok
  end

  describe "trigger/1" do
    test "fires on_event once per placement sharing the name" do
      Registry.reload([NamedNpcA, NamedNpcB])

      assert :ok = Events.trigger("Dup#pt::OnStart")

      assert_receive {:fired, NamedNpcA, _gid}
      assert_receive {:fired, NamedNpcB, _gid}
    end

    test "logs a warning and returns :ok for an unknown name" do
      Registry.reload([NamedNpcA])

      log = capture_log(fn -> assert :ok = Events.trigger("Nonexistent::OnStart") end)

      assert log =~ "unknown name"
      refute_received {:fired, _module, _gid}
    end

    test "logs a warning and returns :ok when the label isn't declared" do
      Registry.reload([NamedNpcA])

      log = capture_log(fn -> assert :ok = Events.trigger("Dup#pt::OnMissing") end)

      assert log =~ "no handler"
      refute_received {:fired, _module, _gid}
    end

    test "logs a warning and returns :ok for a malformed ref" do
      log = capture_log(fn -> assert :ok = Events.trigger("NoSeparator") end)

      assert log =~ "malformed ref"
    end
  end

  describe "trigger_all/1" do
    test "hits every module declaring the label, skips others" do
      Registry.reload([NamedNpcA, OtherNpc])

      assert :ok = Events.trigger_all("OnStart")

      assert_receive {:fired, NamedNpcA, _gid}
      refute_received {:fired, OtherNpc, _gid}
    end
  end

  describe "trigger_gid/2" do
    test "spawns a detached task that runs on_event when the module declares the label" do
      Registry.reload([NamedNpcA])
      {NamedNpcA, placement} = hd(Registry.entries())
      gid = Registry.entity_id(placement)

      assert :ok = Events.trigger_gid(gid, "OnStart")

      assert_receive {:fired, NamedNpcA, ^gid}
    end

    test "logs a warning and returns :ok for an unresolved gid" do
      log = capture_log(fn -> assert :ok = Events.trigger_gid(0x5000_0000 - 1, "OnStart") end)

      assert log =~ "unresolved gid"
    end

    test "logs a warning and returns :ok when the label isn't declared" do
      Registry.reload([NamedNpcA])
      {NamedNpcA, placement} = hd(Registry.entries())
      gid = Registry.entity_id(placement)

      log = capture_log(fn -> assert :ok = Events.trigger_gid(gid, "OnMissing") end)

      assert log =~ "no handler"
      refute_received {:fired, _module, _gid}
    end
  end

  describe "trigger_attached/4" do
    test "starts an interaction entering on_event, suspends on dialog" do
      Registry.reload([DialogNpc])
      {DialogNpc, placement} = hd(Registry.entries())
      gid = Registry.entity_id(placement)

      {:ok, pid} = Events.trigger_attached(gid, "OnTouch", base_ctx(gid), self())
      ref = Process.monitor(pid)

      assert_receive {:send, _ch, {:npc_dialog, %NpcDialog{expect: :CLOSE, text: "touched"}}}
      send(pid, {:npc_interact, %NpcInteract{npc_id: gid, response: {:close, true}}})
      assert_receive {:DOWN, ^ref, :process, ^pid, reason}
      assert reason in [:normal, :noproc]
    end

    test "returns {:error, :no_handler} when the label isn't declared" do
      Registry.reload([DialogNpc])
      {DialogNpc, placement} = hd(Registry.entries())
      gid = Registry.entity_id(placement)

      assert {:error, :no_handler} =
               Events.trigger_attached(gid, "OnUndeclared", base_ctx(gid), self())
    end

    test "returns {:error, :no_handler} for an unresolved gid" do
      assert {:error, :no_handler} =
               Events.trigger_attached(0x5000_0000 - 1, "OnTouch", base_ctx(0), self())
    end
  end

  describe "a script raised for one NPC session" do
    setup do
      Registry.reload([RaisedNpc])
      [{RaisedNpc, placement}] = Registry.entries()
      gid = Registry.entity_id(placement)
      npc_pid = NpcSession.ensure_started(gid)
      on_exit(fn -> NpcSession.stop(gid) end)

      scripts = start_supervised!(Task.Supervisor)
      Process.put({InteractionSupervisor, :server}, scripts)
      {:ok, gid: gid, npc_pid: npc_pid, scripts: scripts}
    end

    for label <- ["OnTimer30", "OnHit"] do
      test "#{label} runs for the session holding the player", %{gid: gid, npc_pid: npc_pid} do
        state = start_label(unquote(label), gid, npc_pid)

        assert {_script, _ref, ^gid} = state.interaction_lock
        assert_receive {:ran, unquote(label)}
      end

      test "#{label} never runs when the NPC restarts while the script starts",
           %{gid: gid, npc_pid: npc_pid, scripts: scripts} do
        :sys.suspend(scripts)

        restart =
          Task.async(fn ->
            assert_eventually(fn ->
              Process.info(scripts, :message_queue_len) == {:message_queue_len, 1}
            end)

            :ok = NpcSession.stop(gid)
            restarted = NpcSession.ensure_started(gid)
            :sys.resume(scripts)
            restarted
          end)

        state = start_label(unquote(label), gid, npc_pid)
        restarted = Task.await(restart)

        assert {script, ref, ^gid} = state.interaction_lock
        assert_receive {:DOWN, ^ref, :process, ^script, _reason}
        refute_received {:ran, _label}
        assert :sys.get_state(restarted).runs == %{}
      end
    end

    test "never runs when it starts after the session gave up on it",
         %{gid: gid, npc_pid: npc_pid, scripts: scripts} do
      ctx = %{base_ctx(gid) | npc_pid: npc_pid}
      start = [npc_pid, gid, Events, :trigger_attached, [gid, "OnHit", ctx, self()]]
      :sys.suspend(scripts)

      assert catch_error(:erpc.call(node(), NpcSession, :run_home, start, 50)) ==
               {:erpc, :timeout}

      :sys.resume(scripts)
      assert [_late_script] = Task.Supervisor.children(scripts)
      refute_receive {:ran, _label}, 100
    end
  end

  describe "crash isolation" do
    test "a raising detached handler crashes only its own task" do
      Registry.reload([CrashingNpc, NamedNpcA])

      assert :ok = Events.trigger("Crash::OnCrash")
      assert :ok = Events.trigger("Dup#pt::OnStart")

      assert_receive {:fired, NamedNpcA, _gid}
    end

    test "an exiting detached handler logs the crash and only takes down its own task" do
      Registry.reload([ExitingNpc, NamedNpcA])

      log =
        capture_log(fn ->
          assert :ok = Events.trigger("Exit::OnExit")
          assert_receive {:exiting, pid}
          ref = Process.monitor(pid)
          send(pid, :exit)
          assert_receive {:DOWN, ^ref, :process, ^pid, :boom}
        end)

      assert log =~ "npc event crashed"
      assert log =~ "OnExit"
      assert log =~ ":boom"

      assert :ok = Events.trigger("Dup#pt::OnStart")
      assert_receive {:fired, NamedNpcA, _gid}
    end
  end

  defp start_label(label, gid, npc_pid) do
    game_state = %PlayerState{character_id: 1, account_id: 100}
    state = %SessionState{game_state: game_state, connection_pid: self()}

    case label do
      "OnTimer30" ->
        state = NpcTimerHandler.start(state, gid, 0, npc_pid)
        NpcTimerHandler.fire(state, state.npc_timer.ref)

      "OnHit" ->
        NpcEventQueue.run_queued(state, gid, "OnHit", npc_pid)
    end
  end

  defp base_ctx(gid) do
    %Ctx{
      char_id: 1,
      account_id: 100,
      connection_pid: self(),
      game_state: %PlayerState{character_id: 1, account_id: 100},
      source: {:npc, :test_npc},
      npc_gid: gid
    }
  end
end
