defmodule Aesir.ZoneServer.Unit.Player.Handlers.EmoteHandlerTest do
  use ExUnit.Case, async: true
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Net.SkillCastFailed
  alias Aesir.ZoneServer.Mmo.Emotion
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Player.Handlers.EmoteHandler

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @char_id 42
  @nv_basic_id 1
  @refusal %SkillCastFailed{
    skill_id: 1,
    reason: :SKILL_CAST_FAILURE_REASON_BASIC_SKILL_LEVEL,
    detail: 1
  }

  defp state(attrs \\ [], basic_level \\ 2) do
    player =
      build(
        :player_state,
        [
          character_id: @char_id,
          stats: %{progression: %{learned_skills: %{@nv_basic_id => basic_level}}}
        ] ++ attrs
      )

    build(:session_state, game_state: player)
  end

  describe "handle_emote/2" do
    test "first emote broadcasts and stamps last_emote_at" do
      test_pid = self()

      expect(Emote, :show, fn {:player, @char_id}, type ->
        send(test_pid, {:shown, type})
        :ok
      end)

      {:noreply, new_state} = EmoteHandler.handle_emote(Emotion.id(:surprise), state())

      assert_received {:shown, 0}
      assert is_integer(new_state.game_state.last_emote_at)
    end

    test "second emote within the flood window is dropped and leaves state unchanged" do
      reject(&Emote.show/2)

      now = System.monotonic_time(:millisecond)
      st = arrive(state(last_emote_at: now), now)

      assert {:noreply, ^st} = EmoteHandler.handle_emote(Emotion.id(:surprise), st)
      assert_received {:send, _channel, {_tag, @refusal}}
    end

    test "emote after the flood window passes" do
      expect(Emote, :show, fn {:player, @char_id}, _type -> :ok end)

      past = System.monotonic_time(:millisecond) - 2000
      st = state(last_emote_at: past)

      {:noreply, new_state} = EmoteHandler.handle_emote(Emotion.id(:surprise), st)
      assert new_state.game_state.last_emote_at > past
    end

    test "out-of-range emote (>= :max) is dropped" do
      reject(&Emote.show/2)

      st = state()
      assert {:noreply, ^st} = EmoteHandler.handle_emote(Emotion.id(:max), st)
    end

    test "the muted :chat_prohibit emote is dropped" do
      reject(&Emote.show/2)

      st = state()
      assert {:noreply, ^st} = EmoteHandler.handle_emote(Emotion.id(:chat_prohibit), st)
    end

    test "an emote is refused when NV_BASIC is below level 2" do
      reject(&Emote.show/2)

      st = state([], 1)
      assert {:noreply, ^st} = EmoteHandler.handle_emote(Emotion.id(:surprise), st)
    end

    test "an emote passes when NV_BASIC is at level 2" do
      expect(Emote, :show, fn {:player, @char_id}, _type -> :ok end)

      st = state([], 2)
      {:noreply, new_state} = EmoteHandler.handle_emote(Emotion.id(:surprise), st)
      assert is_integer(new_state.game_state.last_emote_at)
    end

    test "a dice emote is reshuffled to a value within the dice range" do
      test_pid = self()

      expect(Emote, :show, fn {:player, @char_id}, type ->
        send(test_pid, {:shown, type})
        :ok
      end)

      EmoteHandler.handle_emote(Emotion.id(:dice1), state())

      assert_received {:shown, type}
      assert type in Emotion.id(:dice1)..Emotion.id(:dice6)
    end

    test "the flood check counts whole clock seconds: the next one is refused, the one after passes" do
      start = second_start()
      expect(Emote, :show, fn {:player, @char_id}, _type -> :ok end)

      refused = arrive(state(last_emote_at: start), start + 1_999)
      assert {:noreply, _} = EmoteHandler.handle_emote(Emotion.id(:surprise), refused)
      assert_received {:send, _channel, {_tag, @refusal}}

      passing = arrive(state(last_emote_at: start), start + 2_000)
      assert {:noreply, shown} = EmoteHandler.handle_emote(Emotion.id(:surprise), passing)
      assert shown.game_state.last_emote_at == start + 2_000
    end

    test "a blocked emote stamps the flood window even though no emote is shown" do
      start = second_start()
      st = arrive(state(action_blocks: 0x200), start)
      reject(&Emote.show/2)

      assert {:noreply, refused} = EmoteHandler.handle_emote(Emotion.id(:surprise), st)
      assert refused.game_state.last_emote_at == start
      assert_received {:send, _channel, {_tag, @refusal}}

      unblocked = put_in(refused.game_state.action_blocks, 0)

      assert {:noreply, flooded} =
               EmoteHandler.handle_emote(Emotion.id(:surprise), arrive(unblocked, start + 1_000))

      assert flooded.game_state.last_emote_at == start + 1_000
      assert_received {:send, _channel, {_tag, @refusal}}
    end

    test "a flood refusal restarts the flood check from the refused attempt" do
      start = second_start()
      reject(&Emote.show/2)

      first = arrive(state(last_emote_at: start), start + 1_500)
      {:noreply, refused} = EmoteHandler.handle_emote(Emotion.id(:surprise), first)
      assert refused.game_state.last_emote_at == start + 1_500

      {:noreply, _} =
        EmoteHandler.handle_emote(Emotion.id(:surprise), arrive(refused, start + 2_500))

      assert_received {:send, _channel, {_tag, @refusal}}
      assert_received {:send, _channel, {_tag, @refusal}}
    end

    test "the Basic Skill gate and the muted emote are refused with the emotion level notice" do
      reject(&Emote.show/2)

      EmoteHandler.handle_emote(Emotion.id(:surprise), state([], 1))
      EmoteHandler.handle_emote(Emotion.id(:chat_prohibit), state())

      assert_received {:send, _channel, {_tag, @refusal}}
      assert_received {:send, _channel, {_tag, @refusal}}
    end

    test "an out-of-range emote is dropped silently, before the Basic Skill gate" do
      reject(&Emote.show/2)

      EmoteHandler.handle_emote(Emotion.id(:max), state([], 1))

      refute_received {:send, _channel, _message}
    end
  end

  # The monotonic ms at which the current wall-clock second began.
  defp second_start do
    offset = System.time_offset(:millisecond)
    wall = System.monotonic_time(:millisecond) + offset
    Integer.floor_div(wall, 1000) * 1000 - offset
  end

  defp arrive(state, at), do: %{state | input_at: at}
end
