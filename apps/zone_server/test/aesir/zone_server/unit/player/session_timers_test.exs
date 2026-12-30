defmodule Aesir.ZoneServer.Unit.Player.SessionTimersTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Handlers.TradeHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  @minute 60_000

  setup :set_mimic_from_context

  describe "in a player session" do
    setup do
      SessionTimers.init()
    end

    test "a fired timer delivers its message once, in the shape it was armed with" do
      plain = SessionTimers.send_after({:walk, 1}, 0)
      timeout = SessionTimers.start_timer(0, :step)

      assert_receive {SessionTimers, ^plain} = plain_envelope
      assert_receive {SessionTimers, ^timeout} = timeout_envelope

      assert SessionTimers.dispatch(plain_envelope) == {:deliver, {:walk, 1}}
      assert SessionTimers.dispatch(timeout_envelope) == {:deliver, {:timeout, timeout, :step}}
      assert SessionTimers.dispatch(plain_envelope) == :stale
      assert SessionTimers.dispatch(timeout_envelope) == :stale
    end

    test "a cancelled timer never delivers, even when its message is already queued" do
      armed = SessionTimers.send_after(:armed, @minute)
      assert SessionTimers.read(armed) in 59_000..@minute
      assert SessionTimers.cancel(armed) in 59_000..@minute
      assert SessionTimers.read(armed) == false
      assert SessionTimers.cancel(armed) == false

      fired = SessionTimers.send_after(:fired, 0)
      assert_receive {SessionTimers, ^fired} = envelope
      assert SessionTimers.read(fired) == false
      assert SessionTimers.cancel(fired) == false
      assert SessionTimers.dispatch(envelope) == :stale
    end

    test "the session handles a timer's own message and ignores a repeat of it" do
      linger = SessionTimers.start_timer(0, {:logout, :linger_expired})
      state = build(:session_state, lingering: linger)

      assert_receive {SessionTimers, ^linger} = envelope
      assert PlayerSession.handle_info(envelope, state) == {:stop, :normal, state}
      assert PlayerSession.handle_info(envelope, state) == {:noreply, state}
    end
  end

  test "a starting session tracks the timers it arms, its unreferenced upkeep ticks included" do
    stub(Persistence, :load_inventory, fn _char_id -> [] end)
    character = %Character{id: 1, account_id: 1, name: "Timers", last_map: "prontera", sex: "X"}

    assert {:stop, :invalid_identity} =
             PlayerSession.init(%{character: character, connection_pid: self()})

    PlayerSession.start_upkeep_ticks()

    assert SessionTimers.export() |> Enum.map(& &1.msg) |> Enum.sort() ==
             [:natural_heal_tick, :rental_expiry_tick]
  end

  describe "a transfer to another session" do
    setup do
      SessionTimers.init()
    end

    test "timer fired just before export is delivered once by the new session, without a new timer" do
      fired = SessionTimers.start_timer(0, :fired)
      assert_receive {SessionTimers, ^fired} = envelope

      pending = SessionTimers.export()
      assert SessionTimers.dispatch(envelope) == :stale

      in_new_session(pending, fn ->
        refute_receive {SessionTimers, ^fired}, 20
        assert SessionTimers.read(fired) == false
        assert SessionTimers.dispatch(envelope) == {:deliver, {:timeout, fired, :fired}}
        assert SessionTimers.dispatch(envelope) == :stale
      end)
    end

    test "a message still on its way follows the player through a second move" do
      fired = SessionTimers.send_after(:fired, 0)
      assert_receive {SessionTimers, ^fired} = envelope

      second = in_new_session(SessionTimers.export(), &SessionTimers.export/0)

      in_new_session(second, fn ->
        assert SessionTimers.dispatch(envelope) == {:deliver, :fired}
      end)
    end

    test "an armed timer keeps its handle and waits for its deadline, not for what was left" do
      timer = SessionTimers.start_timer(@minute, :armed)
      [entry] = SessionTimers.export()
      refute_receive {SessionTimers, ^timer}, 0

      due_in = fn ms -> [%{entry | due_at: System.monotonic_time(:millisecond) + ms}] end

      in_new_session(due_in.(10_000), fn ->
        assert SessionTimers.read(timer) in 9_000..10_000
        assert SessionTimers.cancel(timer) in 9_000..10_000
        assert SessionTimers.dispatch({SessionTimers, timer}) == :stale
      end)

      in_new_session(due_in.(-5_000), fn ->
        assert_receive {SessionTimers, ^timer} = envelope
        assert SessionTimers.dispatch(envelope) == {:deliver, {:timeout, timer, :armed}}
      end)
    end

    test "cancelling a timer whose message is on its way drops the message" do
      fired = SessionTimers.send_after(:fired, 0)
      assert_receive {SessionTimers, ^fired} = envelope

      in_new_session(SessionTimers.export(), fn ->
        assert SessionTimers.cancel(fired) == false
        assert SessionTimers.dispatch(envelope) == :stale
      end)
    end
  end

  describe "outside a player session" do
    test "timers are plain ones" do
      SessionTimers.send_after(:plain, 0)
      timeout = SessionTimers.start_timer(0, :step)
      assert_receive :plain
      assert_receive {:timeout, ^timeout, :step}

      armed = SessionTimers.send_after(:armed, @minute)
      assert Process.read_timer(armed) in 59_000..@minute
      assert SessionTimers.read(armed) in 59_000..@minute
      assert SessionTimers.cancel(armed) in 59_000..@minute
      assert Process.read_timer(armed) == false
    end

    test "any other message is not a timer" do
      assert SessionTimers.dispatch({:timeout, make_ref(), :step}) == :not_a_timer
    end
  end

  test "a trade request expires by its token, whatever its deadline reads" do
    token = make_ref()

    invite = %{
      requester_char_id: 7,
      requester_pid: self(),
      requester_name: "Requester",
      token: token,
      expires_at: 0
    }

    state = build(:session_state, pending_trade_invite: invite)

    assert TradeHandler.handle_invite_expiry(7, make_ref(), state) == {:noreply, state}

    assert {:noreply, %{pending_trade_invite: nil}} =
             TradeHandler.handle_invite_expiry(7, token, state)
  end

  defp in_new_session(pending, fun) do
    Task.await(
      Task.async(fn ->
        SessionTimers.init()
        :ok = SessionTimers.import(pending)
        fun.()
      end)
    )
  end
end
