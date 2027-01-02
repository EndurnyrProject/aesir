defmodule Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler do
  @moduledoc """
  Translates each `Party*Request` into a `Party.Manager` call and acks the
  requester with a `PartyActionResult` (design "Flows": Create, Invite, and
  every leader-only action).

  `PlayerSession` is the single writer, so every `handle_*/2` function takes
  and returns the session `state` map, mirroring `CartHandler`. Membership
  mutations need the requester's live `party_id`, which isn't on `PlayerState`
  yet (`PlayerState.party_id` lands in a later task) -- every handler here
  reads it fresh from the `Character` row (the persistence source of truth
  `Party.Manager` itself writes through) instead of trusting session state.

  ## Pending invites

  A `PartyInviteRequest` is validated and resolved entirely in the
  *requester's* session (leader check, party-not-full, target resolution,
  target not already partied), then handed to the *invitee's* session, on
  whatever node it runs, via `SocialHandler.request/5`. The requester is acked
  when that session answers, so the ack reflects whether the invite was actually
  accepted for delivery (single-writer-safe since only the invitee's own session
  ever mutates its `:pending_party_invite`). Storing the pending invite and
  sending the `PartyInviteNotify` happen inside `handle_invite_delivery/2`,
  which runs on the invitee's session. The pending invite keeps the party's
  entry, as the invitee's node may not know a new party before the answer.

  An invite never expires: it waits, and holds off any other, until the invitee
  answers or leaves the map (`refuse_invite/1`). Either way the inviter is told
  the outcome, with the invitee's name.
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyCreateRequest
  alias Aesir.Net.PartyInviteNotify
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.Net.PartyInviteResponse
  alias Aesir.Net.PartyKickRequest
  alias Aesir.Net.PartyLeaderRequest
  alias Aesir.Net.PartyLeaveRequest
  alias Aesir.Net.PartyOptionsRequest
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Skills.Novice.NvBasic
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Party.View, as: PartyView
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @doc """
  Creates a party led by the requester (design "Create"). Gated by the
  learned Basic Skill level (>= 7), matching the same requirement in both
  renewal and pre-renewal.
  """
  @spec handle_create_request(PartyCreateRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_create_request(%PartyCreateRequest{name: name}, state) do
    result =
      with :ok <- nv_basic_gate(state, :party),
           {:ok, requester} <- fetch_character(requester_char_id(state)),
           :ok <- require_no_party(requester) do
        PartyManager.create(name, requester)
      end

    ack_and_attach(state, "create", result)
  end

  @doc """
  Leader-only invite. Validates leadership, room, and the target's
  eligibility in the requester's own session, then hands delivery off to the
  invitee's session (design "Invite").
  """
  @spec handle_invite_request(PartyInviteRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_invite_request(
        %PartyInviteRequest{target_char_id: target_char_id, target_name: target_name},
        state
      ) do
    char_id = requester_char_id(state)

    with {:ok, requester} <- fetch_character(char_id),
         {:ok, party_state} <- require_leader(requester.party_id, char_id),
         {:ok, owner} <- PartyManager.owner(requester.party_id),
         {:ok, resolved_target_id} <- resolve_target(target_char_id, target_name),
         {:ok, target} <- fetch_character(resolved_target_id),
         {:ok, target_pid} <- fetch_target_pid(resolved_target_id) do
      offer_invite(target, target_pid, {party_state, owner}, requester, state)
    else
      {:error, _reason} = error -> ack_result(state, "invite", error)
    end
  end

  defp offer_invite(target, target_pid, {party_state, owner}, requester, state) do
    with :ok <- require_not_full(party_state),
         :ok <- require_no_party(target) do
      invite = %{
        owner: owner,
        party_id: party_state.party_id,
        party_name: party_state.name,
        inviter_char_id: requester.id,
        inviter_name: requester.name,
        party: PartyView.party_info(party_state)
      }

      {:noreply, SocialHandler.request(state, :party_invite, target_pid, invite, target.name)}
    else
      {:error, _reason} = error -> ack_result(state, "invite", error, target.name)
    end
  end

  @doc "Acks an invite once the invitee's session took or refused it."
  @spec acknowledge_invite(:ok | {:error, atom()}, String.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def acknowledge_invite(result, target_name, state),
    do: ack_result(state, "invite", result, target_name)

  @doc """
  The invitee's accept/decline. Any answer spends the pending invite, one
  naming another party included. Accept re-validates that the invitee joined no
  party meanwhile; `Party.Manager.add_member/3` re-validates room and the
  same-account rule atomically (design "Invite/Accept").
  """
  @spec handle_invite_response(PartyInviteResponse.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_invite_response(%PartyInviteResponse{party_id: party_id, accept: accept}, state) do
    invite = state.pending_party_invite
    state = %{state | pending_party_invite: nil}

    case invite do
      %{party_id: ^party_id} ->
        resolve_invite(accept, invite, state)

      _other ->
        if invite, do: record_invitation("mismatched")
        ack_result(state, "invite_response", {:error, :not_member})
    end
  end

  @doc "Leader-only kick; works for an offline target (design \"Kick\")."
  @spec handle_kick_request(PartyKickRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_kick_request(%PartyKickRequest{target_char_id: target_char_id}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        PartyManager.kick(requester.party_id, char_id, target_char_id)
      end

    ack_result(state, "kick", result)
  end

  @doc "Leader-only leadership transfer (design \"Leader transfer\")."
  @spec handle_leader_request(PartyLeaderRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_leader_request(%PartyLeaderRequest{target_char_id: target_char_id}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        PartyManager.transfer_leader(requester.party_id, char_id, target_char_id)
      end

    ack_result(state, "leader", result)
  end

  @doc "Leader-only EXP and item pickup share toggles (design \"Options\")."
  @spec handle_options_request(PartyOptionsRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_options_request(
        %PartyOptionsRequest{
          exp_share: exp_share,
          item_pickup_share: item_pickup_share
        },
        state
      ) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        PartyManager.set_options(requester.party_id, char_id, exp_share, item_pickup_share)
      end

    ack_result(state, "options", result)
  end

  @doc "Leaves the current party; the leader leaving disbands it (design \"Leave\")."
  @spec handle_leave_request(PartyLeaveRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_leave_request(%PartyLeaveRequest{}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        PartyManager.remove_member(requester.party_id, char_id)
      end

    ack_result(state, "leave", result)
  end

  @doc """
  Runs on the invitee's session, invoked from `SocialHandler.info/2`: stores the
  pending invite and sends the `PartyInviteNotify`. Rejects a second invite
  while one is already pending, one for a player who joined a party since the
  inviter looked, and any for a player whose client is gone.
  """
  @spec handle_invite_delivery(map(), SessionState.t()) ::
          {:reply, :ok | {:error, :already_in_party | :invite_pending | :invite_declined},
           SessionState.t()}
  def handle_invite_delivery(_invite, %{lingering: timer} = state) when is_reference(timer),
    do: {:reply, {:error, :invite_declined}, state}

  def handle_invite_delivery(_invite, %{game_state: %{party_id: party_id}} = state)
      when party_id != 0,
      do: {:reply, {:error, :already_in_party}, state}

  def handle_invite_delivery(%{owner: owner} = invite, state) when is_pid(owner) do
    if state.pending_party_invite do
      {:reply, {:error, :invite_pending}, state}
    else
      MessageRouter.send_to(state.connection_pid, %PartyInviteNotify{
        party_id: invite.party_id,
        party_name: invite.party_name,
        inviter_name: invite.inviter_name,
        party: invite.party,
        inviter_char_id: invite.inviter_char_id
      })

      pending = %{
        party_id: invite.party_id,
        inviter_char_id: invite.inviter_char_id,
        owner: owner
      }

      record_invitation("delivered")
      {:reply, :ok, %{state | pending_party_invite: pending}}
    end
  end

  @doc "Turns down the pending invite, if any, for a player leaving its map."
  @spec refuse_invite(SessionState.t()) :: SessionState.t()
  def refuse_invite(%{pending_party_invite: %{} = invite} = state) do
    record_invitation("cleared")
    notify_declined(invite, state)
    %{state | pending_party_invite: nil}
  end

  def refuse_invite(state), do: state

  # Returns `:ok` when the player lacks a stats struct (e.g. pre-spawn), so an
  # early client action never crashes the session.
  defp nv_basic_gate(%{game_state: %PlayerState{stats: %Stats{} = stats}}, action),
    do: NvBasic.allows_action?(Stats.effective_skills(stats), action)

  defp nv_basic_gate(_state, _action), do: :ok

  defp requester_char_id(%{game_state: game_state}), do: game_state.character_id

  defp fetch_character(char_id) do
    case Repo.get(Character, char_id) do
      nil -> {:error, :not_member}
      character -> {:ok, character}
    end
  end

  defp require_no_party(%Character{party_id: 0}), do: :ok
  defp require_no_party(%Character{}), do: {:error, :already_in_party}

  defp require_leader(0, _char_id), do: {:error, :not_leader}

  defp require_leader(party_id, char_id) do
    case PartyManager.get(party_id) do
      {:ok, %PartyState{leader_char_id: ^char_id} = party_state} -> {:ok, party_state}
      {:ok, %PartyState{}} -> {:error, :not_leader}
      {:error, :not_found} -> {:error, :not_member}
    end
  end

  defp require_not_full(%PartyState{} = party_state) do
    if PartyState.full?(party_state), do: {:error, :party_full}, else: :ok
  end

  defp resolve_target(target_char_id, _target_name) when target_char_id != 0 do
    {:ok, target_char_id}
  end

  defp resolve_target(0, target_name) do
    case Directory.by_name(target_name) do
      {:ok, target} -> {:ok, target.char_id}
      {:error, :not_online} -> {:error, :target_offline}
    end
  end

  defp fetch_target_pid(char_id) do
    case Directory.whereis(char_id) do
      {:ok, target} -> {:ok, target.pid}
      {:error, :not_online} -> {:error, :target_offline}
    end
  end

  # The inviter of a player who joined a party in the meantime is not told.
  defp notify_declined(invite, %{game_state: %{party_id: 0}} = state),
    do: notify_inviter(invite, state, {:error, :invite_declined})

  defp notify_declined(_invite, _state), do: :ok

  defp notify_inviter(invite, %{game_state: %{character_name: invitee}}, result) do
    {success, error} = outcome(result)

    Broadcast.to_player(invite.inviter_char_id, %PartyActionResult{
      action: "invite_result",
      success: success,
      error: error,
      target_name: invitee
    })
  end

  defp record_invitation(event),
    do: Metrics.record(:"aesir.party.invitations", 1, %{event: event})

  defp resolve_invite(false, invite, state) do
    record_invitation("declined")
    notify_declined(invite, state)
    ack_result(state, "invite_response", :ok)
  end

  defp resolve_invite(true, invite, state) do
    result =
      with {:ok, character} <- fetch_character(requester_char_id(state)),
           :ok <- require_no_party(character) do
        PartyManager.add_member(invite.party_id, character, invite.owner)
      end

    joined = match?({:ok, _party}, result)
    record_invitation(if joined, do: "accepted", else: "join_failed")

    if joined or
         result in [{:error, :party_full}, {:error, :same_account}],
       do: notify_inviter(invite, state, result)

    ack_and_attach(state, "invite_response", result)
  end

  defp ack_and_attach(state, action, {:ok, %PartyState{} = party_state} = result) do
    state
    |> SocialHandler.attach_to_party(party_state)
    |> ack_result(action, result)
  end

  defp ack_and_attach(state, action, result), do: ack_result(state, action, result)

  defp ack_result(%{connection_pid: connection_pid} = state, action, result, target_name \\ "") do
    {success, error} = outcome(result)

    MessageRouter.send_to(connection_pid, %PartyActionResult{
      action: action,
      success: success,
      error: error,
      target_name: target_name
    })

    {:noreply, state}
  end

  defp outcome({:error, reason}), do: {false, map_error(reason)}
  defp outcome(_ok), do: {true, :NONE}

  defp map_error(:name_taken), do: :NAME_TAKEN
  defp map_error(:invalid_name), do: :NAME_TAKEN
  defp map_error(:already_in_party), do: :ALREADY_IN_PARTY
  defp map_error(:party_full), do: :PARTY_FULL
  defp map_error(:not_leader), do: :NOT_LEADER
  defp map_error(:level_range), do: :LEVEL_RANGE
  defp map_error(:same_account), do: :SAME_ACCOUNT
  defp map_error(:target_offline), do: :TARGET_OFFLINE
  defp map_error(:invite_pending), do: :ALREADY_IN_PARTY
  defp map_error(:invite_declined), do: :INVITE_DECLINED
  defp map_error(:not_member), do: :NOT_MEMBER
  defp map_error(:not_same_map), do: :NOT_SAME_MAP
  defp map_error(:not_found), do: :NOT_MEMBER
  defp map_error(:basic_skill_level), do: :BASIC_SKILL_REQUIRED

  defp map_error(other) do
    Logger.warning("Unmapped party error reason #{inspect(other)}, defaulting to NOT_MEMBER")
    :NOT_MEMBER
  end
end
