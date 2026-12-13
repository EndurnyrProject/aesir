defmodule Aesir.ZoneServer.Unit.Player.Handlers.EmoteHandler do
  @moduledoc """
  Handles player emote requests (protobuf analogue of CZ_REQ_EMOTION 0x00BF).

  Checks, in order:

    * an id past the last emotion is dropped silently;
    * a player below Basic Skill level 2, and the muted `:chat_prohibit`
      emote, are refused;
    * the flood check, in whole clock seconds: an emote in the same second as
      the last stamp, or the one after, is refused and stamps the refused
      attempt, so holding the key keeps it refused;
    * an emotion block refuses the emote but still stamps the attempt.

  Each refusal sends the emotion Basic Skill notice (`SkillCastFailed`
  `BASIC_SKILL_LEVEL`, detail 1). A passing emote is stamped, a dice emote is
  reshuffled to a random face, and the bubble is broadcast to view range
  (sender included) via `Unit.Emote.show/2`. The stamp is the monotonic ms the
  request arrived (`SessionState.input_time/1`).

  Identical in renewal and pre-renewal.
  """

  alias Aesir.Net.SkillCastFailed
  alias Aesir.ZoneServer.Mmo.Emotion
  alias Aesir.ZoneServer.Mmo.Skills.Novice.NvBasic
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @max Emotion.id(:max)
  @chat_prohibit Emotion.id(:chat_prohibit)
  @dice_low Emotion.id(:dice1)
  @dice_high Emotion.id(:dice6)
  @emotion_action 1

  @doc """
  Processes an emote request, returning the (possibly updated) session state.
  """
  @spec handle_emote(integer(), SessionState.t()) :: {:noreply, SessionState.t()}
  def handle_emote(type, state) when type >= @max, do: {:noreply, state}

  def handle_emote(type, %{game_state: game_state} = state) do
    arrived_at = SessionState.input_time(state)

    cond do
      not nv_basic_allows?(game_state) or type == @chat_prohibit ->
        refuse(state)

      flooding?(game_state.last_emote_at, arrived_at) or
          ActionBlocks.blocked?(game_state, :emotion) ->
        state |> stamp(arrived_at) |> refuse()

      true ->
        Emote.show({:player, game_state.character_id}, resolve(type))
        {:noreply, stamp(state, arrived_at)}
    end
  end

  # Returns `:ok` when the player lacks a stats struct (e.g. pre-spawn), so an
  # early client action never crashes the session.
  defp nv_basic_allows?(%PlayerState{stats: %Stats{} = stats}),
    do: NvBasic.allows_action?(Stats.effective_skills(stats), :emotion) == :ok

  defp nv_basic_allows?(_game_state), do: true

  defp flooding?(nil, _now), do: false
  defp flooding?(last_emote_at, now), do: clock_second(last_emote_at) + 1 >= clock_second(now)

  # The wall-clock second a monotonic ms falls in.
  defp clock_second(monotonic_ms),
    do: Integer.floor_div(monotonic_ms + System.time_offset(:millisecond), 1000)

  defp stamp(%{game_state: game_state} = state, at),
    do: %{state | game_state: %{game_state | last_emote_at: at}}

  defp refuse(state) do
    MessageRouter.send_to(state.connection_pid, %SkillCastFailed{
      skill_id: NvBasic.definition().id,
      reason: :SKILL_CAST_FAILURE_REASON_BASIC_SKILL_LEVEL,
      detail: @emotion_action
    })

    {:noreply, state}
  end

  defp resolve(type) when type in @dice_low..@dice_high do
    @dice_low + :rand.uniform(@dice_high - @dice_low + 1) - 1
  end

  defp resolve(type), do: type
end
