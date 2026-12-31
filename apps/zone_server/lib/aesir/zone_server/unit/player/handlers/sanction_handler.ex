defmodule Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler do
  @moduledoc "Applies sentences and serves online minutes in the owning player session."
  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Gm.JailTerm
  alias Aesir.ZoneServer.Gm.Sanctions
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Jailed
  alias Aesir.ZoneServer.Mmo.StatusEffect.Manner
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StateCommit

  @doc "Validate the directory registration, which follows handoff but not a fresh login."
  @spec handle_command(map(), integer(), Sanctions.action(), SessionState.t()) ::
          {:reply, term(), SessionState.t()}
  def handle_command(target, issuer, action, %{game_state: player} = state) do
    with true <-
           is_pid(target.login) and target.login == state.directory_entry and
             target.char_id == player.character_id and target.account_id == player.account_id and
             target.name == player.character_name,
         nil <- state.handoff,
         :ok <- Sanctions.authorize(issuer, player.account_id, action) do
      {state, result} = change(state, action)
      finish(state, result)
    else
      false -> {:reply, {:error, :not_online}, state}
      {:error, _} = error -> {:reply, error, state}
      _ -> {:reply, :unconfirmed, state}
    end
  end

  defp change(state, :unmute), do: mute(state, :unmute)
  defp change(state, {:mute, _} = action), do: mute(state, action)
  defp change(state, action), do: jail(state, action)

  defp finish(state, {:error, _} = result), do: {:reply, result, state}

  defp finish(%{handoff: %Handoff{}} = state, {:ok, n, :moved}),
    do: notify(state, {:ok, n, :redirected})

  defp finish(state, result), do: notify(state, result)

  defp notify(state, result) do
    notice = %ChatNotice{kind: :INFO, text: Sanctions.notice(result)}
    {:reply, result, Handoff.send_frame(state, {:send, :world, {:chat_notice, notice}})}
  end

  @prison "sec_pri"
  @type movement :: :unchanged | :moved | {:failed, atom()}

  @doc "Changes a sentence independently of whether placement or return succeeds."
  @spec jail(SessionState.t(), :jail | :unjail | {:jailfor, integer()}) ::
          {SessionState.t(), {:ok, non_neg_integer(), movement()} | {:error, atom()}}
  def jail(%SessionState{game_state: player} = state, command) do
    held = StatusStorage.get_status(:player, player.character_id, :sc_jailed)

    case JailTerm.change(held && held.val1, command) do
      {:ok, 0} -> release(state, held)
      {:ok, minutes} -> confine(state, held, minutes)
      error -> {state, error}
    end
  end

  defp confine(%{game_state: player} = state, held, minutes) do
    {map, x, y} = origin(held, player)

    {state, movement} =
      if is_nil(held) and player.map_name != @prison do
        warp(state, {@prison, Enum.random([49, 24]), 75})
      else
        {state, :unchanged}
      end

    params = [val1: minutes, return_map: map, val2: x, val3: y, owner_refresh: :defer]

    case StatusManager.handle_apply_status(:sc_jailed, params, state) do
      {:reply, :ok, state} -> {state, {:ok, minutes, movement}}
      {:reply, error, state} -> {state, error}
    end
  end

  defp origin(%{return_map: map, val2: x, val3: y}, _)
       when is_binary(map) and map not in ["", @prison], do: {map, x, y}

  defp origin(nil, %{map_name: map, x: x, y: y}) when map != @prison, do: {map, x, y}
  defp origin(_, player), do: {player.save_map, player.save_x, player.save_y}

  defp release(state, held) do
    {:reply, :ok, state} = StatusManager.handle_remove_status(:sc_jailed, state)

    {state, movement} =
      if state.game_state.map_name == @prison do
        warp(state, origin(held, state.game_state))
      else
        {state, :unchanged}
      end

    {state, {:ok, 0, movement}}
  end

  defp warp(state, {map, x, y}) do
    case WarpHandler.warp(state, map, x, y) do
      {:ok, state} -> {state, :moved}
      {:error, reason, state} -> {state, {:failed, reason}}
    end
  end

  @doc "Consumes only the exact pending minute. Unconsumed work stays due across export."
  @spec tick(SessionState.t(), atom(), integer(), integer()) :: SessionState.t()
  def tick(%SessionState{game_state: player} = state, status, generation, due) do
    id = player.character_id

    with %{generation: ^generation, next_tick_at: ^due} = held <-
           StatusStorage.get_status(:player, id, status),
         true <- due <= System.monotonic_time(:millisecond),
         next = StatusTickManager.next_tick(held),
         true <- StatusStorage.replace_status_if_current(:player, id, status, held, next) do
      StatusTickManager.arm(:player, id, next)
      recover(state, next)
    else
      _ -> state
    end
  end

  @doc "Reconstruct a missing mute only after saved filters and deadlines have loaded."
  @spec restore_mute(SessionState.t()) :: SessionState.t()
  def restore_mute(%SessionState{game_state: player} = state) do
    held = StatusStorage.has_status?(:player, player.character_id, :sc_nochat)

    cond do
      player.manner < 0 and not held ->
        {:reply, :ok, state} =
          StatusManager.handle_apply_status(:sc_nochat, [owner_refresh: :defer], state)

        state

      player.manner >= 0 and held ->
        {:reply, :ok, state} = StatusManager.handle_remove_status(:sc_nochat, state)
        state

      true ->
        state
    end
  end

  @doc "Persist the new debt before changing its live restrictions."
  @spec mute(SessionState.t(), :unmute | {:mute, integer()}) ::
          {SessionState.t(), {:ok, integer()} | {:error, atom()}}
  def mute(%SessionState{game_state: player} = state, :unmute) do
    if StatusStorage.has_status?(:player, player.character_id, :sc_nochat),
      do: save_manner(state, 0),
      else: {state, {:error, :not_muted}}
  end

  def mute(%SessionState{game_state: player} = state, {:mute, amount}) do
    case Manner.adjust(player.manner, amount) do
      {:ok, manner} -> save_manner(state, manner)
      error -> {state, error}
    end
  end

  defp save_manner(%{game_state: player} = state, manner) do
    case CharacterPersistence.update_character(player.character_id, %{manner: manner},
           async: false
         ) do
      {:ok, _} ->
        updated = StateCommit.commit(state, %{player | manner: manner})
        {restore_mute(updated), {:ok, manner}}

      {:error, _} ->
        {state, {:error, :save_failed}}
    end
  end

  defp recover(state, %{type: :sc_nochat}) do
    {state, _result} = save_manner(state, min(state.game_state.manner + 1, 0))
    state
  end

  defp recover(state, %{type: :sc_jailed} = entry) do
    case Jailed.remaining(entry.val1) do
      0 ->
        elem(release(state, entry), 0)

      minutes ->
        StatusStorage.replace_status_if_current(
          :player,
          state.game_state.character_id,
          :sc_jailed,
          entry,
          %{entry | val1: minutes}
        )

        state
    end
  end
end
