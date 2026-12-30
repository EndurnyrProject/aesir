defmodule Aesir.ZoneServer.Script.AttachedPlayerDistributedTest do
  @moduledoc """
  Scripts of an NPC on this node whose player's session runs on another node:
  their effects land on the player's rows there, their dialogs reach the player's
  connection, and attached labels and queued events still run on the NPC's node.
  """
  use ExUnit.Case, async: false

  import Aesir.TestWait
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.Emotion
  alias Aesir.Net.NpcDialog
  alias Aesir.Net.NpcInteract
  alias Aesir.Net.SoundEffect
  alias Aesir.Net.SpecialEffect
  alias Aesir.TestProbe
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: UnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.InteractionSupervisor
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcTimerHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @moduletag :capture_log

  @probe :attached_player_probe

  {:module, npc, beam, _} =
    defmodule TimerNpc do
      use Aesir.ZoneServer.Npc,
        spawn: [%{map: "prontera", x: 910, y: 910, dir: 0, sprite: 58, name: "FarTimer"}]

      @impl true
      def on_talk(ctx), do: ctx

      @impl true
      def on_event("OnTimer100", ctx), do: report(ctx, "OnTimer100")

      def on_event("OnTimer300", ctx) do
        ctx = ctx |> report("OnTimer300") |> mes("Which way?")
        {ctx, choice} = select(ctx, ["Left", "Right"])
        send(:attached_player_probe, {:chose, choice})
        close(ctx)
      end

      def on_event("OnTimerQuit", ctx), do: ctx |> report("OnTimerQuit") |> mes("Farewell")
      def on_event("OnHit", ctx), do: report(ctx, "OnHit")

      defp report(ctx, label) do
        {x, _y, _map} = position(ctx)
        ran = %{node: node(), session: ctx.session_pid, x: x, timer: getnpctimer(ctx)}
        send(:attached_player_probe, {:ran, label, ran})
        ctx
      end
    end

  @npc npc
  @beam beam

  setup_all do
    map = "attached_#{System.unique_integer([:positive])}"
    peer = ZonePeer.start(cluster_id: ServerInfo.cluster_id(), maps: [map])
    :ok = :erpc.call(peer, Application, :ensure_loaded, [:zone_server])
    :ok = :erpc.call(peer, StatusRegistry, :load_definitions, [])
    {:module, @npc} = :erpc.call(peer, :code, :load_binary, [@npc, ~c"timer_npc", @beam])
    # What a logout on the peer needs and the lightweight zone does not start.
    {:ok, _pid} = :erpc.call(peer, GenServer, :start, [UnitManager, [], [name: UnitManager]])

    :ok = Placement.reload(config: [], maps: [map], castle_maps: [])
    on_exit(fn -> Placement.reload(maps: []) end)
    assert_eventually(fn -> Owner.lookup(map) == {:remote, peer} end, 20_000)
    %{peer: peer, map: map}
  end

  setup %{peer: peer, map: map} do
    TestProbe.register!(@probe)
    NpcRegistry.reload([@npc])

    :ok =
      :erpc.call(peer, :persistent_term, :put, [NpcRegistry, :persistent_term.get(NpcRegistry)])

    [{@npc, placement}] = NpcRegistry.entries()
    gid = NpcRegistry.entity_id(placement)
    npc_pid = NpcSession.ensure_started(gid)

    on_exit(fn ->
      NpcSession.stop(gid)
      :persistent_term.erase(NpcRegistry)
    end)

    id = System.unique_integer([:positive])

    character =
      Aesir.Factory.build(:prontera_character,
        id: id,
        account_id: id,
        last_map: map,
        last_x: 20,
        last_y: 20
      )

    player = %{PlayerState.new(character) | pending_map_load: nil}
    player = %{player | stats: Calculator.calculate_stats(player.stats)}
    {:ok, gid: gid, npc_pid: npc_pid, id: id, player: player}
  end

  defp start_session(peer, state) do
    session = ZonePeer.start_session(peer, state)
    %{character_id: id, x: x, y: y, map_name: map} = state.game_state
    :ok = :erpc.call(peer, SpatialIndex, :add_player, [id, x, y, map])
    assert_eventually(fn -> match?({:ok, %{pid: ^session}}, Directory.whereis(id)) end, 20_000)
    session
  end

  defp session_state(player), do: %SessionState{game_state: player, connection_pid: self()}

  defp idle, do: start_supervised!({Agent, fn -> nil end}, restart: :temporary, id: make_ref())

  defp answer(session, gid, response) do
    message = %NpcInteract{npc_id: gid, response: response}
    send(session, {:message, message, System.monotonic_time()})
  end

  test "effects of a script holding the session the player left act on the player's node",
       %{peer: peer, id: id, player: player} do
    start_session(peer, session_state(player))
    ctx = build(:script_ctx, game_state: player, session_pid: idle())

    held? = fn node ->
      :erpc.call(node, StatusStorage, :has_status?, [:player, id, :sc_blessing])
    end

    assert Dsl.sc_start(ctx, :sc_blessing, 60_000, 10) == ctx
    assert held?.(peer)
    refute held?.(node())

    assert Dsl.sc_end(ctx, :sc_blessing) == ctx
    refute held?.(peer)

    ctx
    |> Dsl.specialeffect2(100)
    |> Dsl.soundeffectall("bell.wav", 0)
    |> Dsl.emotion(5, id)

    assert_receive {:send, _, {_, %SpecialEffect{source_id: ^id, effect_id: 100}}}, 2_000
    assert_receive {:send, _, {_, %SoundEffect{name: "bell.wav"}}}, 2_000
    assert_receive {:send, _, {_, %Emotion{gid: ^id, type: 5}}}, 2_000
  end

  test "an attached timer runs its labels here and holds its dialog with the moved player",
       %{peer: peer, id: id, player: player, gid: gid} do
    session = start_session(peer, session_state(player))
    here = node()

    :ok = NpcSession.init_timer(gid, id)

    assert_receive {:ran, "OnTimer100", %{node: ^here, session: ^session, timer: timer}}, 2_000
    assert timer in 100..180
    assert_receive {:ran, "OnTimer300", %{node: ^here, session: ^session}}, 2_000

    assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :MENU, text: "Which way?"}}}, 2_000
    answer(session, gid, {:choice, 2})
    assert_receive {:chose, 2}, 2_000

    assert_receive {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE}}}, 2_000
    answer(session, gid, {:close, true})
    assert_eventually(fn -> :sys.get_state(session).interaction_lock == nil end)
    refute_received {:send, _, {:npc_dialog, _duplicate}}
  end

  test "a logout on the other node runs OnTimerQuit here and shows its last page",
       %{peer: peer, id: id, player: player, gid: gid} do
    :ok = ZonePeer.use_database(peer)
    monitor = :erpc.call(peer, :erlang, :make_ref, [])
    session = start_session(peer, %{session_state(player) | connection_monitor_ref: monitor})
    here = node()

    :ok = NpcSession.init_timer(gid, id)
    assert_receive {:ran, "OnTimer100", _ran}, 2_000
    assert_eventually(fn -> :sys.get_state(session).interaction_lock == nil end)
    :ok = GenServer.stop(session)

    assert_received {:ran, "OnTimerQuit", %{node: ^here, session: ^session}}
    assert_received {:send, _, {:npc_dialog, %NpcDialog{expect: :CLOSE, text: "Farewell"}}}
  end

  test "a stopped NPC drops the slot of a player on another node, with no OnTimerQuit",
       %{peer: peer, id: id, player: player, gid: gid} do
    session = start_session(peer, session_state(player))
    :ok = NpcSession.init_timer(gid, id)
    assert_eventually(fn -> :sys.get_state(session).npc_timer != nil end)
    slot = :sys.get_state(session).npc_timer

    :ok = NpcSession.stop(gid)
    assert_eventually(fn -> :sys.get_state(session).npc_timer == nil end)

    # The slot of a player who logs out before the NPC's loss is noticed.
    NpcSession.ensure_started(gid)
    late = %{session_state(player) | npc_timer: slot}
    assert {_state, nil} = :erpc.call(peer, NpcTimerHandler, :quit, [late])
    refute_receive {:ran, _label, _ran}, 400
  end

  test "a label queued behind a script starts from the state the player has after the move",
       %{peer: peer, player: player, gid: gid, npc_pid: npc_pid} do
    holder = idle()
    lock = {holder, make_ref(), 0x5000_0001}
    left = %{session_state(player) | interaction_lock: lock, dialog_running?: true}
    left = NpcTimerHandler.start(left, gid, 0, npc_pid)
    left = NpcTimerHandler.fire(left, left.npc_timer.ref)
    left = NpcTimerHandler.stop(left)
    refute_received {:ran, _label, _ran}

    session = start_session(peer, %{left | game_state: %{player | x: 33}})
    PlayerSession.script_paused(session, holder)

    here = node()

    assert_receive {:ran, "OnTimer100", %{node: ^here, session: ^session, x: 33, timer: timer}},
                   2_000

    assert timer in 100..180
  end

  test "a queued event runs on its NPC's node", %{peer: peer, player: player, gid: gid} do
    script = idle()
    session = start_session(peer, held_by(player, script))
    here = node()

    PlayerSession.queue_npc_event(session, gid, "OnHit")
    release(session, script)

    assert_receive {:ran, "OnHit", %{node: ^here, session: ^session}}, 2_000
    assert_eventually(fn -> :sys.get_state(session).interaction_lock == nil end)
  end

  test "a queued event of an NPC that restarted meanwhile never runs",
       %{peer: peer, player: player, gid: gid} do
    script = idle()
    session = start_session(peer, held_by(player, script))
    PlayerSession.queue_npc_event(session, gid, "OnHit")
    assert [{^gid, "OnHit", _npc}] = :sys.get_state(session).npc_event_queue

    :ok = NpcSession.stop(gid)
    NpcSession.ensure_started(gid)
    release(session, script)

    assert_eventually(fn -> :sys.get_state(session).npc_event_queue == [] end)
    refute_receive {:ran, "OnHit", _ran}, 400
  end

  test "an event whose start outlasts the player's wait never runs and leaves the player free",
       %{peer: peer, player: player, gid: gid} do
    session = start_session(peer, session_state(player))
    on_exit(fn -> :sys.resume(InteractionSupervisor) end)
    :sys.suspend(InteractionSupervisor)

    PlayerSession.queue_npc_event(session, gid, "OnHit")

    assert_eventually(fn ->
      InteractionSupervisor |> Process.whereis() |> Process.info(:message_queue_len) !=
        {:message_queue_len, 0}
    end)

    # The session answers again once it gave up on the start.
    assert :sys.get_state(session).interaction_lock == nil
    :sys.resume(InteractionSupervisor)

    refute_receive {:ran, "OnHit", _ran}, 400
    assert :sys.get_state(session).interaction_lock == nil
  end

  test "a script waking up on this node attaches to the player on the other",
       %{peer: peer, player: player, gid: gid} do
    session = start_session(peer, session_state(player))

    assert {:ok, %{game_state: %{x: 20}}} =
             PlayerSession.attach_script(session, self(), gid, true)

    assert :ok = PlayerSession.detach_script(session, self())
    assert :sys.get_state(session).interaction_lock == nil
  end

  defp held_by(player, script),
    do: %{session_state(player) | interaction_lock: {script, make_ref(), 0x5000_0001}}

  # The script holding the player ends.
  defp release(session, script) do
    {^script, ref, _gid} = :sys.get_state(session).interaction_lock
    send(session, {:DOWN, ref, :process, script, :normal})
  end
end
