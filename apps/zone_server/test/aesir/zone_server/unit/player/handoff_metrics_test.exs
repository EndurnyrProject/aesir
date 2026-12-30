defmodule Aesir.ZoneServer.Unit.Player.HandoffMetricsTest do
  @moduledoc """
  What the metrics say of a move to another node while it happens: one outcome
  with the time it took, and one session for the character, whichever side has it.
  """

  # Supervised sessions use the shared sandbox and registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory
  import Aesir.TestWait

  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @token "token"

  setup :set_mimic_from_context

  setup do
    ref = :telemetry_test.attach_event_handlers(self(), [[:aesir, :zone, :measurement]])
    on_exit(fn -> :telemetry.detach(ref) end)

    %{sessions: sessions, relays: relays} = PlayerSupervisor.census()
    %{id: id, account_id: account} = character = insert(:prontera_character)

    :ok =
      SessionManager.create_session(account, %{
        username: "measured",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    {:ok, source} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: self()
      })

    on_exit(fn ->
      if Process.alive?(source), do: GenServer.stop(source)
      SessionManager.end_session(account)
    end)

    assert PlayerSupervisor.census() == %{sessions: sessions + 1, relays: relays}
    {:ok, ref: ref, id: id, account: account, source: source, sessions: sessions, relays: relays}
  end

  test "a move counts one session from the redirect until its relay retires", ctx do
    %{ref: ref, id: id, source: source, sessions: sessions, relays: relays} = ctx
    stub(Handoff.Time, :measure, fn _source -> {:ok, 3_600_000} end)
    begin_move(ctx, 4_000)
    swing = park_swing(source)

    {:ok, target} =
      PlayerSupervisor.start_player(%{
        char_id: id,
        handoff: %{from: source, map: "prontera"},
        connection_pid: self()
      })

    assert_eventually(fn -> :sys.get_state(source).handoff.waiting != nil end)
    assert PlayerSupervisor.census() == %{sessions: sessions + 1, relays: relays}
    assert outcomes(ref) == []

    send(source, {:combat, {:swing_resume, swing}})
    assert {:ok, _cell} = PlayerSession.await_import(target)
    assert %{pending: nil} = :sys.get_state(source)
    assert PlayerSupervisor.census() == %{sessions: sessions + 1, relays: relays + 1}
    assert [{"confirmed", seconds}] = outcomes(ref)
    assert seconds >= 4 and seconds < 30

    GenServer.cast(source, :handoff_confirmed)
    retire(source)
    assert PlayerSupervisor.census() == %{sessions: sessions + 1, relays: relays}

    GenServer.stop(target)
    assert PlayerSupervisor.census() == %{sessions: sessions, relays: relays}
    assert outcomes(ref) == []
  end

  test "an arrival that dies before it confirms fails the move and leaves no relay", ctx do
    %{ref: ref, source: source, sessions: sessions, relays: relays} = ctx
    begin_move(ctx, 4_000)
    test = self()

    target =
      spawn(fn ->
        {:ok, _export} = Handoff.request(%{from: source, map: "prontera"}, self())
        send(test, :exported)
        receive(do: (:die -> :ok))
      end)

    assert_receive :exported, 1_000
    assert PlayerSupervisor.census() == %{sessions: sessions, relays: relays + 1}
    assert outcomes(ref) == []

    monitor = Process.monitor(source)
    send(target, :die)
    assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2_000
    assert PlayerSupervisor.census() == %{sessions: sessions, relays: relays}
    assert [{"failed", seconds}] = outcomes(ref)
    assert seconds >= 4 and seconds < 30
  end

  for {ending, outcome} <- [
        deadline: "deadline",
        kick: "kicked",
        takeover: "taken_over",
        script: "failed"
      ] do
    test "a move nobody arrived for ends as #{outcome}, once", ctx do
      %{ref: ref, source: source} = ctx
      begin_move(ctx, 4_000)
      monitor = Process.monitor(source)
      finish(unquote(ending), ctx)
      assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2_000
      assert [{unquote(outcome), seconds}] = outcomes(ref)
      assert seconds >= 4 and seconds < 30
    end
  end

  test "the first end of a move counts, not what comes while its last swing settles", ctx do
    %{ref: ref, source: source} = ctx
    begin_move(ctx, 0)
    swing = park_swing(source)
    monitor = Process.monitor(source)
    finish(:deadline, ctx)
    finish(:takeover, ctx)
    :sys.get_state(source)
    send(source, {:combat, {:swing_resume, swing}})
    assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2_000
    assert [{"deadline", _seconds}] = outcomes(ref)
  end

  test "a logout without a move has no outcome", %{ref: ref, source: source} = ctx do
    monitor = Process.monitor(source)
    finish(:takeover, ctx)
    assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2_000
    assert outcomes(ref) == []
  end

  # The redirect of a warp to another node, `ago` ms back.
  defp begin_move(%{source: source, id: id}, ago) do
    :sys.replace_state(source, fn state ->
      # Only the source VM would have this local name.
      Registry.unregister(Aesir.ZoneServer.ProcessRegistry, {:player_session, id})
      ticket = %{node: node(), map: "prontera", ip: "127.0.0.1", port: 5133, token: @token}
      player = %{state.game_state | x: 120, y: 100, pending_map_load: :warp}
      state = Handoff.begin(%{state | game_state: player, handoff: %Handoff{ticket: ticket}})
      update_in(state.handoff.began_at, &(&1 - ago))
    end)
  end

  defp park_swing(source) do
    token = make_ref()
    parked = %{token: token, monitor: make_ref(), finish: &{:noreply, &1}, inputs: []}
    :sys.replace_state(source, &%{&1 | parked_swing: parked})
    token
  end

  defp finish(:deadline, %{source: source}), do: send(source, {:handoff, {:deadline, @token}})
  defp finish(:kick, ctx), do: PubSub.broadcast_kick_connection(ctx.account, :duplicate_login)
  defp finish(:takeover, %{source: source}), do: send(source, {:logout, :taken_over})
  defp finish(:script, %{source: source}), do: PlayerSession.end_session(source)

  # The relay's own check, once nothing used it for 30 s.
  defp retire(relay) do
    %{reclaim: timer} =
      :sys.replace_state(relay, &%{&1 | last_message_at: &1.last_message_at - 31_000})

    send(relay, {SessionTimers, timer})
    assert_eventually(fn -> not Process.alive?(relay) end)
  end

  defp outcomes(ref) do
    receive do
      {[:aesir, :zone, :measurement], ^ref, %{name: :"aesir.handoff.duration", value: seconds},
       attrs} ->
        assert %{outcome: outcome} = attrs
        assert map_size(attrs) == 1
        [{outcome, seconds} | outcomes(ref)]
    after
      0 -> []
    end
  end
end
