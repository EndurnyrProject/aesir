defmodule Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler do
  @moduledoc """
  Owns a player session's party and guild presence lifecycle: login/mid-session
  topic subscription and the initial roster snapshot, relaying live
  membership/option/notice/emblem changes to the client, and reconciling a
  character kicked/expelled or a party/guild disbanded while offline.

  `PlayerSession` routes its single `{:social, msg}` `handle_info` clause here
  through `info/2`, which discriminates the enveloped message and calls the
  matching entry point; those entry points return the GenServer-native
  `{:noreply, state}` tuple, while `attach_to_party/2`, `attach_to_guild/2`,
  `subscribe_party/1`, and `subscribe_guild/1` return the bare session map since
  they run mid-flow (from `PartyHandler`/`GuildHandler` dispatch or `init/1`),
  not as dispatch entry points.

  Party invites, guild invites and alliance requests cross from the sender's
  session to the target's through `request/5` and `info/2`.
  """

  require Logger

  alias Aesir.Net.GuildDisbanded
  alias Aesir.Net.GuildEmblemChanged
  alias Aesir.Net.GuildLevelUp
  alias Aesir.Net.PartyDisbanded
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Member, as: GuildMember
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Guild.View, as: GuildView
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GuildCooldown
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member, as: PartyMember
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Party.View, as: PartyView
  alias Aesir.ZoneServer.Unit.Player.GuildSync
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildStorageHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.PartySync
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Phoenix.PubSub

  @request_timeout_ms 5_000

  @doc """
  Sends an invite or alliance request to the target's session, which takes or
  refuses it and answers with a message, so neither session waits on the other.
  `target_name` goes into the acknowledgement of a party invite.

  The sender's client is told the outcome once, when the answer arrives. After
  5 s without one it is told the target is offline. The target may have taken
  the request even then, so it is never sent again and a later answer is
  ignored.
  """
  @spec request(SessionState.t(), atom(), pid(), map(), String.t()) :: SessionState.t()
  def request(state, kind, target_pid, payload, target_name \\ "") do
    ref = make_ref()
    timer = SessionTimers.send_after({:social, {:unanswered, ref}}, @request_timeout_ms)
    send(target_pid, {:social, {:request, kind, payload, {self(), ref}}})

    pending = %{kind: kind, target_name: target_name, timer: timer}
    %{state | social_requests: Map.put(state.social_requests, ref, pending)}
  end

  @doc """
  Routes a `:social`-enveloped session message to its handler. `PlayerSession`'s
  single `handle_info({:social, msg}, state)` clause delegates here; each head
  discriminates the party/guild lifecycle message and the "our party/guild vs
  stale broadcast" refinement happens in the entry points below.
  """
  @spec info(term(), SessionState.t()) :: {:noreply, SessionState.t()}
  def info({:party_updated, party_state}, state), do: party_updated(party_state, state)

  def info({:party_member_updated, party_id, member}, state),
    do: party_member_updated(party_id, member, state)

  def info({:party_disbanded, party_id, reason}, state),
    do: party_disbanded(party_id, reason, state)

  def info({:guild_updated, guild_state}, state), do: guild_updated(guild_state, state)

  def info({:guild_member_updated, guild_id, member}, state),
    do: guild_member_updated(guild_id, member, state)

  def info({:guild_disbanded, guild_id, reason}, state),
    do: guild_disbanded(guild_id, reason, state)

  def info({:guild_emblem_changed, guild_id, emblem_id}, state),
    do: guild_emblem_changed(guild_id, emblem_id, state)

  def info({:guild_level_up, guild_state}, state), do: guild_leveled_up(guild_state, state)

  def info({:guild_skill_update, guild_state}, state),
    do: guild_skills_updated(guild_state, state)

  def info({:request, kind, payload, {sender_pid, ref}}, state) do
    {:reply, result, state} = receive_request(kind, payload, state)
    send(sender_pid, {:social, {:answered, ref, result}})
    {:noreply, state}
  end

  def info({:answered, ref, result}, state), do: settle_request(ref, result, state)
  def info({:unanswered, ref}, state), do: settle_request(ref, {:error, :target_offline}, state)

  # A party or guild chat line, published by `ChatHandler` on the topic this
  # session subscribed to when it joined.
  def info({:chat_line, packet}, state) do
    MessageRouter.send_to(state.connection_pid, packet)
    {:noreply, state}
  end

  defp receive_request(:party_invite, invite, state),
    do: PartyHandler.handle_invite_delivery(invite, state)

  defp receive_request(:guild_invite, invite, state),
    do: GuildHandler.handle_invite_delivery(invite, state)

  defp receive_request(:alliance_request, request, state),
    do: GuildHandler.handle_alliance_delivery(request, state)

  # The first answer, or giving up, spends the request; anything later is dropped.
  defp settle_request(ref, result, state) do
    case Map.pop(state.social_requests, ref) do
      {nil, _requests} ->
        {:noreply, state}

      {request, requests} ->
        SessionTimers.cancel(request.timer)
        acknowledge(request, result, %{state | social_requests: requests})
    end
  end

  defp acknowledge(%{kind: :party_invite, target_name: name}, result, state),
    do: PartyHandler.acknowledge_invite(result, name, state)

  defp acknowledge(%{kind: :guild_invite}, result, state),
    do: GuildHandler.acknowledge("invite", result, state)

  defp acknowledge(%{kind: :alliance_request}, result, state),
    do: GuildHandler.acknowledge("alliance_request", result, state)

  @doc """
  Subscribes the calling session to a party it just created or joined
  mid-session, updates `game_state.party_id`, and sends the initial
  `PartyInfo` snapshot. Must run inside the owning `PlayerSession` process
  (e.g. from `PartyHandler`, which executes inline during packet dispatch).
  Mirrors login attachment by subscribing before publishing the player's
  complete online snapshot, so the full roster reaches the client before the
  queued self-update is handled.
  """
  @spec attach_to_party(SessionState.t(), PartyState.t()) :: SessionState.t()
  def attach_to_party(%{game_state: game_state} = state, %PartyState{} = party_state) do
    PubSub.subscribe(Aesir.PubSub, "party:#{party_state.party_id}")

    state = StateCommit.commit(state, %{game_state | party_id: party_state.party_id})

    case sync_and_send_party(state, party_state.party_id) do
      {:ok, state} ->
        state

      {:error, _reason} ->
        PubSub.unsubscribe(Aesir.PubSub, "party:#{party_state.party_id}")
        reconcile_missing_party(state)
    end
  end

  @doc """
  Subscribes the calling session to a guild it just created or joined
  mid-session, updates `game_state.guild_id`, pushes the live presence snapshot
  into the (already-started) guild entry, and sends the resulting `GuildInfo`.
  Must run inside the owning `PlayerSession` process (from `GuildHandler`, which
  executes inline during packet dispatch). Mirrors `attach_to_party/2`.
  """
  @spec attach_to_guild(SessionState.t(), GuildState.t()) :: SessionState.t()
  def attach_to_guild(%{game_state: game_state} = state, %GuildState{guild_id: guild_id}) do
    PubSub.subscribe(Aesir.PubSub, "guild:#{guild_id}")

    state = StateCommit.commit(state, %{game_state | guild_id: guild_id})

    case sync_and_send_guild(state, guild_id) do
      {:ok, state} ->
        state

      {:error, _reason} ->
        PubSub.unsubscribe(Aesir.PubSub, "guild:#{guild_id}")
        reconcile_missing_guild(state)
    end
  end

  @doc """
  Joins the party's presence topic and sends the initial snapshot when the
  character is party'd at login. A missing party row or a live party that no
  longer lists this character (kicked while offline) silently resets
  `party_id` back to 0 instead of subscribing.
  """
  @spec subscribe_party(SessionState.t()) :: SessionState.t()
  def subscribe_party(%{game_state: %{party_id: 0}} = state), do: state

  def subscribe_party(%{game_state: %{party_id: party_id}} = state) do
    with {:ok, _party_state} <- PartyManager.ensure_started(party_id),
         :ok <- PubSub.subscribe(Aesir.PubSub, "party:#{party_id}"),
         {:ok, state} <- sync_and_send_party(state, party_id) do
      state
    else
      {:error, _reason} ->
        PubSub.unsubscribe(Aesir.PubSub, "party:#{party_id}")
        reconcile_missing_party(state)
    end
  end

  @doc """
  Subscribes to the guild topic and pushes an online presence snapshot for a
  character already in a guild at login (mirrors `subscribe_party/1`); a no-op
  when the player has no guild.
  """
  @spec subscribe_guild(SessionState.t()) :: SessionState.t()
  def subscribe_guild(%{game_state: %{guild_id: 0}} = state), do: state

  def subscribe_guild(%{game_state: %{guild_id: guild_id}} = state) do
    with {:ok, _guild_state} <- GuildManager.ensure_started(guild_id),
         :ok <- PubSub.subscribe(Aesir.PubSub, "guild:#{guild_id}"),
         {:ok, state} <- sync_and_send_guild(state, guild_id) do
      state
    else
      {:error, _reason} ->
        PubSub.unsubscribe(Aesir.PubSub, "guild:#{guild_id}")
        reconcile_missing_guild(state)
    end
  end

  @doc """
  A membership or option change on our own live party: relay the fresh
  `PartyInfo` snapshot. If we're no longer listed among the members (an ordinary
  kick/leave while online), unsubscribe and clear `party_id` instead so the
  topic subscription doesn't leak. A stale broadcast for a party we've already
  left is a no-op.
  """
  @spec party_updated(PartyState.t(), SessionState.t()) :: {:noreply, SessionState.t()}
  def party_updated(
        %PartyState{party_id: party_id} = party_state,
        %{game_state: %{party_id: party_id, character_id: char_id} = game_state} = state
      ) do
    if Map.has_key?(party_state.members, char_id) do
      MessageRouter.send_to(state.connection_pid, PartyView.party_info(party_state))
      {:noreply, state}
    else
      PubSub.unsubscribe(Aesir.PubSub, "party:#{party_id}")
      {:noreply, StateCommit.commit(state, %{game_state | party_id: 0})}
    end
  end

  def party_updated(%PartyState{}, state), do: {:noreply, state}

  @doc """
  Relays a single member's update for our current party; a stale update for
  another party is ignored.
  """
  @spec party_member_updated(non_neg_integer(), PartyMember.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def party_member_updated(
        party_id,
        %PartyMember{} = member,
        %{game_state: %{party_id: party_id}} = state
      ) do
    MessageRouter.send_to(state.connection_pid, PartyView.member_update(party_id, member))
    {:noreply, state}
  end

  def party_member_updated(_party_id, %PartyMember{}, state), do: {:noreply, state}

  @doc """
  Notifies the client that our party disbanded, unsubscribes, and clears
  `party_id`; a stale disband for a party we've left is ignored.
  """
  @spec party_disbanded(non_neg_integer(), String.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def party_disbanded(party_id, reason, %{game_state: %{party_id: party_id} = game_state} = state) do
    MessageRouter.send_to(state.connection_pid, %PartyDisbanded{
      party_id: party_id,
      reason: reason
    })

    PubSub.unsubscribe(Aesir.PubSub, "party:#{party_id}")
    {:noreply, StateCommit.commit(state, %{game_state | party_id: 0})}
  end

  def party_disbanded(_party_id, _reason, state), do: {:noreply, state}

  @doc """
  A membership, position, or notice change on our own live guild: relay the
  fresh `GuildInfo` snapshot. If we're no longer listed among the members (an
  expel/leave while online), force-close guild storage, unsubscribe, and clear
  `guild_id` so neither the claim nor topic subscription leaks. A stale
  broadcast is a no-op.
  """
  @spec guild_updated(GuildState.t(), SessionState.t()) :: {:noreply, SessionState.t()}
  def guild_updated(
        %GuildState{guild_id: guild_id} = guild_state,
        %{game_state: %{guild_id: guild_id, character_id: char_id}} = state
      ) do
    if Map.has_key?(guild_state.members, char_id) do
      MessageRouter.send_to(state.connection_pid, GuildView.guild_info(guild_state))
      {:noreply, refresh_guild_tax(state, guild_state)}
    else
      state = GuildStorageHandler.force_close(state)
      PubSub.unsubscribe(Aesir.PubSub, "guild:#{guild_id}")
      {:noreply, StateCommit.commit(state, %{state.game_state | guild_id: 0})}
    end
  end

  def guild_updated(%GuildState{}, state), do: {:noreply, state}

  @doc """
  A level-up on our own live guild: push the `GuildLevelUp` notification and
  the refreshed `GuildInfo` snapshot, then refresh the cached tax. A stale
  broadcast for another guild is a no-op.
  """
  @spec guild_leveled_up(GuildState.t(), SessionState.t()) :: {:noreply, SessionState.t()}
  def guild_leveled_up(
        %GuildState{guild_id: guild_id} = guild_state,
        %{game_state: %{guild_id: guild_id}} = state
      ) do
    MessageRouter.send_to(state.connection_pid, %GuildLevelUp{
      guild_id: guild_id,
      level: guild_state.level,
      skill_points: guild_state.skill_points
    })

    MessageRouter.send_to(state.connection_pid, GuildView.guild_info(guild_state))
    {:noreply, refresh_guild_tax(state, guild_state)}
  end

  def guild_leveled_up(%GuildState{}, state), do: {:noreply, state}

  @doc """
  A guild-skill allocation on our own live guild: refresh the cached tax.
  Master-aura re-application hooks in here once the aura effects land. A stale
  broadcast for another guild is a no-op.
  """
  @spec guild_skills_updated(GuildState.t(), SessionState.t()) :: {:noreply, SessionState.t()}
  def guild_skills_updated(
        %GuildState{guild_id: guild_id} = guild_state,
        %{game_state: %{guild_id: guild_id}} = state
      ) do
    refresh_guild_aura(state, guild_state)
    {:noreply, refresh_guild_tax(state, guild_state)}
  end

  def guild_skills_updated(%GuildState{}, state), do: {:noreply, state}

  # (Re-)applies the ticking aura source on the guild master when any aura
  # skill is learned; removes it when none are (or for non-masters, where a
  # stale carrier can only exist after a master change). Runs in the session
  # that received the guild broadcast, targeting its own unit.
  defp refresh_guild_aura(%{game_state: game_state}, %GuildState{} = guild_state) do
    char_id = game_state.character_id
    levels = aura_levels(guild_state)

    if guild_state.master_char_id == char_id and levels != {0, 0, 0, 0} do
      {leadership, glorywounds, soulcold, hawkeyes} = levels

      StatusInterpreter.apply_status(:player, char_id, :sc_guild_aura_source,
        val1: leadership,
        val2: glorywounds,
        val3: soulcold,
        val4: hawkeyes
      )
    else
      StatusInterpreter.remove_status(:player, char_id, :sc_guild_aura_source)
    end

    :ok
  end

  defp aura_levels(%GuildState{} = guild_state) do
    {
      GuildState.skill_level(guild_state, 10_006),
      GuildState.skill_level(guild_state, 10_007),
      GuildState.skill_level(guild_state, 10_008),
      GuildState.skill_level(guild_state, 10_009)
    }
  end

  # A master logging in, or creating his guild, has his guild skills blocked
  # (pre-renewal).
  defp block_master_guild_skills(
         %{game_state: %{character_id: char_id} = game_state} = state,
         %GuildState{master_char_id: char_id}
       ) do
    case GuildCooldown.relog_block(game_state, System.monotonic_time(:millisecond)) do
      ^game_state -> state
      blocked -> StateCommit.commit(state, blocked)
    end
  end

  defp block_master_guild_skills(state, _guild_state), do: state

  # Commits the member's current position tax (clamped by config) onto
  # PlayerState.guild_tax so the EXP tax seam reads a local cache.
  defp refresh_guild_tax(%{game_state: game_state} = state, %GuildState{} = guild_state) do
    tax =
      case GuildState.position_of(guild_state, game_state.character_id) do
        nil -> 0
        position -> min(position.tax, Config.guild_exp_limit())
      end

    if tax == game_state.guild_tax do
      state
    else
      StateCommit.commit(state, %{game_state | guild_tax: tax})
    end
  end

  @doc """
  Relays a single member's update for our current guild; a stale update for
  another guild is ignored.
  """
  @spec guild_member_updated(non_neg_integer(), GuildMember.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def guild_member_updated(
        guild_id,
        %GuildMember{} = member,
        %{game_state: %{guild_id: guild_id}} = state
      ) do
    MessageRouter.send_to(state.connection_pid, GuildView.member_update(guild_id, member))
    {:noreply, state}
  end

  def guild_member_updated(_guild_id, %GuildMember{}, state), do: {:noreply, state}

  @doc """
  Notifies the client that our guild disbanded, force-closes guild storage,
  unsubscribes, and clears `guild_id`; a stale disband for a guild we've left
  is ignored.
  """
  @spec guild_disbanded(non_neg_integer(), String.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def guild_disbanded(guild_id, reason, %{game_state: %{guild_id: guild_id}} = state) do
    MessageRouter.send_to(state.connection_pid, %GuildDisbanded{
      guild_id: guild_id,
      reason: reason
    })

    state = GuildStorageHandler.force_close(state)
    PubSub.unsubscribe(Aesir.PubSub, "guild:#{guild_id}")
    {:noreply, StateCommit.commit(state, %{state.game_state | guild_id: 0})}
  end

  def guild_disbanded(_guild_id, _reason, state), do: {:noreply, state}

  @doc """
  Relays a guild emblem change to our client; a stale change for a guild we've
  left is ignored.
  """
  @spec guild_emblem_changed(non_neg_integer(), non_neg_integer(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def guild_emblem_changed(guild_id, emblem_id, %{game_state: %{guild_id: guild_id}} = state) do
    MessageRouter.send_to(state.connection_pid, %GuildEmblemChanged{
      guild_id: guild_id,
      emblem_id: emblem_id
    })

    {:noreply, state}
  end

  def guild_emblem_changed(_guild_id, _emblem_id, state), do: {:noreply, state}

  @doc """
  Turns down the party invite, guild invite and alliance request still waiting
  for the player's answer as it leaves its map, by a warp (within the map too)
  or a logout, and tells who sent them.

  A player still loading a map left the last one before, so what it received
  since keeps waiting.
  """
  @spec refuse_pending(SessionState.t()) :: SessionState.t()
  def refuse_pending(%{game_state: %{pending_map_load: nil}} = state),
    do: state |> PartyHandler.refuse_invite() |> GuildHandler.refuse_pending()

  def refuse_pending(state), do: state

  defp sync_and_send_party(%{game_state: game_state} = state, party_id) do
    case PartySync.sync(game_state, online: true) do
      :ok ->
        send_current_party(state, party_id)

      {:error, reason} when reason in [:not_member, :not_found] ->
        {:error, reason}

      {:error, reason} ->
        Logger.warning(
          "Failed to synchronize party state for character #{game_state.character_id}: #{inspect(reason)}"
        )

        send_current_party(state, party_id)
    end
  end

  defp send_current_party(state, party_id) do
    case PartyManager.get(party_id) do
      {:ok, party_state} ->
        MessageRouter.send_to(state.connection_pid, PartyView.party_info(party_state))
        {:ok, state}

      {:error, _reason} = error ->
        error
    end
  end

  defp sync_and_send_guild(%{game_state: game_state} = state, guild_id) do
    case GuildSync.sync(game_state, online: true) do
      :ok ->
        {:ok, send_current_guild(state, guild_id)}

      {:error, reason} when reason in [:not_member, :not_found] ->
        {:error, reason}

      {:error, reason} ->
        Logger.warning(
          "Failed to synchronize guild state for character #{game_state.character_id}: #{inspect(reason)}"
        )

        {:ok, send_current_guild(state, guild_id)}
    end
  end

  defp send_current_guild(state, guild_id) do
    case GuildManager.get(guild_id) do
      {:ok, guild_state} ->
        MessageRouter.send_to(state.connection_pid, GuildView.guild_info(guild_state))
        refresh_guild_aura(state, guild_state)

        state
        |> refresh_guild_tax(guild_state)
        |> block_master_guild_skills(guild_state)

      {:error, _reason} ->
        state
    end
  end

  # Kicked-while-offline reconciliation: the party row is gone, or the
  # character no longer appears in a still-live party's member list. Silent
  # per design -- no ack, just a fire-and-forget persist.
  defp reconcile_missing_party(%{game_state: game_state} = state) do
    CharacterPersistence.update_character(game_state.character_id, %{party_id: 0}, async: true)
    StateCommit.commit(state, %{game_state | party_id: 0})
  end

  # Guild disbanded while the character was offline: the guild entry can no
  # longer be rebuilt, so silently reset `guild_id` back to 0 (mirrors
  # `reconcile_missing_party`).
  defp reconcile_missing_guild(%{game_state: game_state} = state) do
    CharacterPersistence.update_character(game_state.character_id, %{guild_id: 0}, async: true)
    StateCommit.commit(state, %{game_state | guild_id: 0})
  end
end
