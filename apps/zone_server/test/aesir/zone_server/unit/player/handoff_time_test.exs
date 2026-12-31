defmodule Aesir.ZoneServer.Unit.Player.HandoffTimeTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Pet.Runtime, as: PetRuntime
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritSphereHandler.TimerPlan
  alias Aesir.ZoneServer.Unit.Player.Handoff.Export
  alias Aesir.ZoneServer.Unit.Player.Handoff.Time
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  @other :"other@127.0.0.1"
  @hour 3_600_000

  describe "measuring how far apart two nodes' clocks are" do
    test "one node reads no clock" do
      assert Time.measure(node(), fn _, _ -> flunk("read a clock") end) == {:ok, 0}
    end

    test "takes the first read whose doubt is 20 ms and reads no more" do
      # Half of the 38 ms round trip, plus 1 ms for rounding.
      reads(1_000_000, [{38_000, -4_000_000}, {0, 0}])

      assert measure() == {:ok, 5_019}
      assert reads_left() == 1
    end

    test "reads again after a failed read and one in too much doubt" do
      reads(0, [{1_000, :error}, {38_001, 9_000_000}, {2_000, 8_989_001}])

      assert measure() == {:ok, -8_949}
    end

    test "gives up after five reads" do
      reads(0, [{0, :error}, {38_001, 0}, {0, :error}, {90_000, 0}, {0, :error}, {0, 0}])

      assert measure() == {:error, :handoff_failed}
      assert reads_left() == 1
    end

    test "a read waits no longer than what is left of the second" do
      slow = List.duplicate({210_000, :error}, 4)
      reads(0, slow ++ [{2_000, 0}])

      assert measure() == {:ok, 841}
      assert timeouts() == [200, 200, 200, 200, 160]
    end

    test "an answer after the second counts as none, however quick the read" do
      slow = List.duplicate({245_000, :error}, 4)

      reads(0, slow ++ [{20_000, 0}])
      assert measure() == {:ok, 990}

      reads(0, slow ++ [{20_001, 0}])
      assert measure() == {:error, :handoff_failed}
    end

    test "starts no read in the last millisecond" do
      reads(0, List.duplicate({333_100, :error}, 3) ++ [{0, 0}])

      assert measure() == {:error, :handoff_failed}
      assert reads_left() == 1
    end

    test "a node that cannot be reached gives no measure" do
      assert Time.measure(@other) == {:error, :handoff_failed}
    end
  end

  test "a forwarded instant moves by the difference, or not at all without a measure" do
    reads(0, [{2_000, 9_001_000}])
    assert Time.local({9_500, @other}, &read/2, &clock/0) == {:ok, 500}

    assert Time.local({9_500, @other}) == {:error, :handoff_failed}
  end

  describe "moving an export to this node's clock" do
    test "every instant moves by the difference and everything else stays" do
      kept = kept()
      now = -576_460_000_000

      for delta <- [@hour, 0, -@hour] do
        assert Time.rebase(export_at(now, kept), delta) == export_at(now + delta, kept)
      end
    end

    test "what is unset, ready or a paused remainder is no instant" do
      player =
        build(:player_state,
          act_delay_until: 0,
          walk_delay_until: 0,
          attack_lock_until: 0,
          last_attack_timestamp: 0
        )

      state =
        build(:session_state,
          game_state: player,
          homunculus: build(:homunculus_state, cooldowns: %{8001 => 5_000})
        )

      entry = %StatusEntry{type: :sc_blessing, started_at: nil, tick: 0, generation: 1}
      idle = export(state, [unit(:player, player.character_id, [entry], %{generation: 1})], [])

      assert Time.rebase(idle, @hour) == idle
    end

    test "transfer time counts against the next tick" do
      SessionTimers.init()

      for delta <- [@hour, -@hour] do
        now = System.monotonic_time(:millisecond)
        exported_at = now - 85 - delta
        [later, due] = for ms <- [500, 50], do: timer(make_ref(), :tick, exported_at + ms)

        entries =
          for ms <- [500, 50],
              do: %StatusEntry{type: :sc_poison, tick: 1_000, next_tick_at: exported_at + ms}

        moved =
          build(:session_state)
          |> export([unit(:player, 1, entries, %{})], [later, due])
          |> Time.rebase(delta)

        assert [%{statuses: [%{next_tick_at: next}, %{next_tick_at: overdue}]}] = moved.statuses
        assert {next - now, overdue - now} == {415, -35}

        SessionTimers.import(moved.timers)
        assert SessionTimers.read(later.handle) in 315..415
        %{handle: handle} = due
        assert_receive {SessionTimers, ^handle}, 50
      end
    end
  end

  defp measure, do: Time.measure(@other, &read/2, &clock/0)

  # A clock that starts at `now` and moves only while a read takes its time.
  defp reads(now, reads) do
    Process.put(:now, now)
    Process.put(:reads, reads)
    Process.put(:timeouts, [])
  end

  defp clock, do: Process.get(:now)
  defp reads_left, do: length(Process.get(:reads))
  defp timeouts, do: Enum.reverse(Process.get(:timeouts))

  defp read(@other, timeout) do
    [{took, reading} | rest] = Process.get(:reads)
    Process.put(:reads, rest)
    Process.put(:now, clock() + took)
    Process.put(:timeouts, [timeout | Process.get(:timeouts)])
    reading
  end

  # References, and the states the instants are put into, shared by two exports.
  defp kept do
    %{
      ref: make_ref(),
      player: build(:player_state),
      homunculus: build(:homunculus_state, lifecycle: :active, active_remaining_ms: 9_000)
    }
  end

  # An export of a busy player at the instant `t`: every field holding an instant
  # is written from it, and each holds a different one.
  defp export_at(t, %{ref: ref, player: player, homunculus: homunculus}) do
    player = %{
      player
      | act_delay_until: t + 1,
        walk_delay_until: t + 2,
        attack_lock_until: t + 3,
        last_attack_timestamp: t - 4,
        last_warp_at: t - 5,
        last_emote_at: t - 6,
        skill_cooldowns: %{10 => t + 7, 11 => t - 8},
        combo: %Combo{stage: :thrust, deadline: t + 9, generation: 3},
        taekwon_combo: %TaekwonCombo{
          skill_id: 421,
          deadline: t + 10,
          duration: 2_000,
          generation: ref
        },
        spirit_spheres: %SpiritSpheres{
          entries: [
            %SpiritSpheres.Entry{id: 1, expires_at: t + 11},
            %SpiritSpheres.Entry{id: 2, expires_at: t + 12}
          ],
          next_id: 3
        },
        spirit_sphere_timer_plan: %TimerPlan{generation: 4, expires_at: t + 11},
        pending_step: {t + 13, 150, ref},
        casting: %{
          skill_id: 19,
          token: ref,
          started_at: t - 14,
          fixed_until: t + 15,
          total_until: t + 16
        }
    }

    state =
      build(:session_state,
        game_state: player,
        canlog_at: t - 17,
        input_at: t - 18,
        equip_lock_until: t + 19,
        progress_bar: %{npc_gid: 11, deadline: t + 20},
        npc_timer: %{ref: ref, deadline: t + 21, pending: [{5_000, "OnTimer5000"}]},
        pending_trade_invite: %{requester_char_id: 7, token: ref, expires_at: t + 22},
        pending_party_invite: %{party_id: 3, inviter_char_id: 7, owner: self()},
        homunculus: %{
          homunculus
          | walk_delay_until: t + 23,
            act_delay_until: t + 24,
            cooldowns: %{8001 => t + 25}
        },
        homunculus_runtime: %Runtime{
          private_dirty: false,
          clocks_online: true,
          active_deadline_ms: t + 26,
          hp_regen_deadline_ms: t + 27,
          sp_regen_deadline_ms: t + 28,
          last_basic_attack_at_ms: t - 29,
          movement_step: {t + 30, 200}
        },
        pet_runtime: %PetRuntime{
          generation: 2,
          next_walk_at_ms: t + 31,
          can_move_at_ms: t + 32,
          can_act_at_ms: t + 33
        }
      )

    poison = %StatusEntry{
      type: :sc_poison,
      val1: 5,
      tick: 1_000,
      tick_count: 4,
      state: %{delay: 500},
      started_at: t - 34,
      expires_at: t + 35,
      next_tick_at: t + 36,
      generation: 8,
      replaced_generation: 7
    }

    counters = %{
      generation: 9,
      storm_gust: 2,
      endure_tick: t + 37,
      last_effect: {:sc_sleep, t + 38}
    }

    timers = [
      timer(ref, {:skill, {:deferred, __MODULE__, 500}}, t + 39),
      %{timer(ref, {:combat, {:land_hits, t - 40}}, t - 40) | state: :in_flight}
    ]

    export(
      state,
      [
        unit(:player, player.character_id, [poison], counters),
        unit(:homunculus, 60_000_001, [%{poison | expires_at: nil}], %{})
      ],
      timers
    )
  end

  defp export(state, statuses, timers) do
    %Export{
      session: state,
      statuses: statuses,
      timers: timers,
      outbox: [],
      deferred: [{:movement, {:warp, "geffen", 120, 100}}],
      shop: nil,
      source: self()
    }
  end

  defp unit(type, id, statuses, counters),
    do: %{unit_type: type, unit_id: id, statuses: statuses, counters: counters}

  defp timer(handle, msg, due_at),
    do: %{handle: handle, ref: nil, kind: :message, msg: msg, due_at: due_at, state: :armed}
end
