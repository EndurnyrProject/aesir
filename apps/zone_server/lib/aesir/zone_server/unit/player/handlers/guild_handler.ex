defmodule Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler do
  @moduledoc """
  Translates each `Guild*Request` into a `Guild.Manager` call and acks the
  requester with a `GuildActionResult`, mirroring
  `Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler`.

  `PlayerSession` is the single writer, so every `handle_*/2` function takes and
  returns the session `state` map. Membership and position gating read the
  requester's live `guild_id`/`guild_position` fresh from the `Character` row
  (the persistence source of truth `Guild.Manager` writes through) instead of
  trusting session state; the position/permission gate is resolved against the
  live guild entry via `Guild.Permissions.can?/3`.

  ## Create + Emperium

  Guild creation validates the name via the DB unique constraint *before* the
  Emperium (item 714) is consumed, so a failed create never burns the item. The
  Emperium presence is pre-checked, `Guild.Manager.create/2` runs, and only on
  success is exactly one Emperium removed through the proven inventory-removal
  path (`InventoryOps.remove/4` + `InventoryView.item_removed/2`, the same path
  `delitem` uses). Both steps run inline in the requester's single-writer
  session, so no other writer interleaves.

  ## Pending invites

  A `GuildInviteRequest` is validated and resolved entirely in the *requester's*
  session (INVITE permission, guild-not-full, target resolution, target not
  already guilded, target online), then handed to the *invitee's* session, on
  whatever node it runs, via `SocialHandler.request/5`. The requester is acked
  when that session answers, so the ack reflects whether the invite was accepted
  for delivery. Alliance requests go the same way. Storing the pending invite
  and sending the `GuildInviteNotify` (with a snapshot of the inviting guild, so
  the invitee sees what they would join) happen inside
  `handle_invite_delivery/2`, which runs on the invitee's session. The snapshot
  and the guild's entry come with the invite, as the invitee's node may not know
  a new guild before the answer.

  Neither an invite nor an alliance request expires: each waits, and holds off
  any other of its kind, until its receiver answers or leaves the map
  (`refuse_pending/1`). Either way who sent it is told the outcome.
  """

  require Logger

  alias Aesir.Commons.Metrics
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.Guild, as: GuildModel
  alias Aesir.Net.GuildActionResult
  alias Aesir.Net.GuildAllianceBreakRequest
  alias Aesir.Net.GuildAllianceRequest
  alias Aesir.Net.GuildAllianceRequestNotify
  alias Aesir.Net.GuildAllianceResponse
  alias Aesir.Net.GuildAntagonistRemoveRequest
  alias Aesir.Net.GuildAntagonistRequest
  alias Aesir.Net.GuildCreateRequest
  alias Aesir.Net.GuildEmblemData
  alias Aesir.Net.GuildEmblemRequest
  alias Aesir.Net.GuildEmblemUploadRequest
  alias Aesir.Net.GuildExpelRequest
  alias Aesir.Net.GuildInviteNotify
  alias Aesir.Net.GuildInviteRequest
  alias Aesir.Net.GuildInviteResponse
  alias Aesir.Net.GuildLeaveRequest
  alias Aesir.Net.GuildMemberPositionRequest
  alias Aesir.Net.GuildNoticeEditRequest
  alias Aesir.Net.GuildPositionEditRequest
  alias Aesir.Net.GuildSkillUpRequest
  alias Aesir.Repo
  alias Aesir.ZoneServer.Guild.EmblemValidator
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Permissions
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Guild.View, as: GuildView
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.InventoryView
  alias Aesir.ZoneServer.Unit.Player.SessionState

  @emperium_id 714

  @doc """
  Creates a guild mastered by the requester, consuming one Emperium on success.
  Requires `guild_id == 0` and an Emperium present; the item is consumed only
  after `Guild.Manager.create/2` succeeds (design "Create (with Emperium)").
  """
  @spec handle_create_request(GuildCreateRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_create_request(%GuildCreateRequest{name: name}, state) do
    case create_guild(name, state) do
      {:ok, new_state} -> ack_result(new_state, "create", :ok)
      {:error, reason} -> ack_result(state, "create", {:error, reason})
    end
  end

  defp create_guild(name, state) do
    with {:ok, requester} <- fetch_character(requester_char_id(state)),
         :ok <- require_no_guild(requester),
         :ok <- require_emperium(state),
         {:ok, guild_state} <- GuildManager.create(name, requester) do
      new_state =
        state
        |> consume_emperium()
        |> SocialHandler.attach_to_guild(guild_state)

      {:ok, new_state}
    end
  end

  @doc """
  INVITE-gated invite. Validates the requester's permission, guild capacity, and
  the target's eligibility in the requester's own session, then hands delivery
  off to the invitee's session (design "Invite").
  """
  @spec handle_invite_request(GuildInviteRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_invite_request(
        %GuildInviteRequest{target_char_id: target_char_id, target_name: target_name},
        state
      ) do
    char_id = requester_char_id(state)

    with {:ok, requester} <- fetch_character(char_id),
         {:ok, guild_state} <- require_permission(requester.guild_id, char_id, :invite),
         {:ok, owner} <- GuildManager.owner(requester.guild_id),
         :ok <- require_not_full(guild_state),
         {:ok, resolved_target_id} <- resolve_target(target_char_id, target_name),
         {:ok, target} <- fetch_character(resolved_target_id),
         :ok <- require_no_guild(target),
         {:ok, target_pid} <- fetch_target_pid(resolved_target_id) do
      invite = %{
        owner: owner,
        guild_id: guild_state.guild_id,
        guild_name: guild_state.name,
        inviter_char_id: requester.id,
        inviter_name: requester.name,
        guild: GuildView.guild_info(guild_state)
      }

      {:noreply, SocialHandler.request(state, :guild_invite, target_pid, invite)}
    else
      {:error, _reason} = error -> ack_result(state, "invite", error)
    end
  end

  @doc "Acks an invite or alliance request once the target's session took or refused it."
  @spec acknowledge(String.t(), :ok | {:error, atom()}, SessionState.t()) ::
          {:noreply, SessionState.t()}
  def acknowledge(action, result, state), do: ack_result(state, action, result)

  @doc """
  The invitee's accept/decline of the pending invite; an answer naming another
  guild leaves it waiting. Accepting while already in a guild counts as a
  decline. `Guild.Manager.add_member/4` re-validates capacity atomically and
  joins the target at the Newbie position (design "Invite/Accept").
  """
  @spec handle_invite_response(GuildInviteResponse.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_invite_response(%GuildInviteResponse{guild_id: guild_id, accept: accept}, state) do
    case state.pending_guild_invite do
      %{guild_id: ^guild_id} = invite ->
        resolve_invite(accept, invite, %{state | pending_guild_invite: nil})

      _none ->
        ack_result(state, "invite_response", {:error, :not_member})
    end
  end

  @doc "Leaves the current guild; the master leaving disbands it (design \"Leave\")."
  @spec handle_leave_request(GuildLeaveRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_leave_request(%GuildLeaveRequest{}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.remove_member(requester.guild_id, char_id)
      end

    ack_result(state, "leave", result)
  end

  @doc "EXPEL-gated removal of a member; the Manager refuses to target the master (design \"Expel\")."
  @spec handle_expel_request(GuildExpelRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_expel_request(
        %GuildExpelRequest{target_char_id: target_char_id, reason: reason},
        state
      ) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.expel(requester.guild_id, char_id, target_char_id, reason)
      end

    ack_result(state, "expel", result)
  end

  @doc "`:notice`-gated guild notice edit."
  @spec handle_notice_edit_request(GuildNoticeEditRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_notice_edit_request(%GuildNoticeEditRequest{subject: subject, body: body}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.set_notice(requester.guild_id, char_id, %{subject: subject, body: body})
      end

    ack_result(state, "notice_edit", result)
  end

  @doc "`:positions`-gated edit of one non-zero position slot (index 0 protected)."
  @spec handle_position_edit_request(GuildPositionEditRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_position_edit_request(
        %GuildPositionEditRequest{
          index: index,
          name: name,
          can_invite: can_invite,
          can_expel: can_expel,
          tax: tax,
          can_storage: can_storage,
          can_notice: can_notice,
          can_relations: can_relations
        },
        state
      ) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.edit_position(requester.guild_id, char_id, %{
          index: index,
          name: name,
          can_invite: can_invite,
          can_expel: can_expel,
          tax: tax,
          can_storage: can_storage,
          can_notice: can_notice,
          can_relations: can_relations
        })
      end

    ack_result(state, "position_edit", result)
  end

  @doc "Master-only assignment of a member to a position slot."
  @spec handle_member_position_request(GuildMemberPositionRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_member_position_request(
        %GuildMemberPositionRequest{target_char_id: target_char_id, index: index},
        state
      ) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.assign_member_position(requester.guild_id, char_id, target_char_id, index)
      end

    ack_result(state, "member_position", result)
  end

  @doc """
  Master-only (`:emblem`) emblem upload. Validates the blob as a 24x24 BMP via
  `EmblemValidator.validate/1` before touching the DB, then hands it to
  `Guild.Manager.change_emblem/3` (which bumps `emblem_id`, stores the blob, and
  broadcasts `GuildEmblemChanged`). Invalid emblem -> `:GUILD_ERR_INVALID_EMBLEM`;
  a non-master -> `:GUILD_ERR_NO_PERMISSION`; neither changes the stored data.
  """
  @spec handle_emblem_upload_request(GuildEmblemUploadRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_emblem_upload_request(%GuildEmblemUploadRequest{data: data}, state) do
    char_id = requester_char_id(state)

    result =
      with :ok <- EmblemValidator.validate(data),
           {:ok, requester} <- fetch_character(char_id) do
        GuildManager.change_emblem(requester.guild_id, char_id, data)
      end

    ack_result(state, "emblem_upload", result)
  end

  @doc """
  Serves a guild's current emblem blob. Reads `emblem_data`/`emblem_id` straight
  from Postgres (works from any node, the entry need not be running) and replies
  with a `GuildEmblemData`. A missing guild or a guild without an emblem acks an
  error instead of crashing.
  """
  @spec handle_emblem_request(GuildEmblemRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_emblem_request(%GuildEmblemRequest{guild_id: guild_id}, state) do
    case Repo.get(GuildModel, guild_id) do
      %GuildModel{emblem_data: data, emblem_id: emblem_id} when is_binary(data) ->
        MessageRouter.send_to(state.connection_pid, %GuildEmblemData{
          guild_id: guild_id,
          emblem_id: emblem_id,
          data: data
        })

        {:noreply, state}

      _ ->
        ack_result(state, "emblem_request", {:error, :not_found})
    end
  end

  @doc """
  Runs on the invitee's session, invoked from `SocialHandler.info/2`: stores the
  pending invite and sends the `GuildInviteNotify` with the inviting guild's
  snapshot. Rejects a second invite while one is already pending, one
  for a player who joined a guild since the inviter looked, and any for a player
  whose client is gone.
  """
  @spec handle_invite_delivery(map(), SessionState.t()) ::
          {:reply, :ok | {:error, :already_in_guild | :invite_pending | :invite_declined},
           SessionState.t()}
  def handle_invite_delivery(_invite, %{lingering: timer} = state) when is_reference(timer),
    do: {:reply, {:error, :invite_declined}, state}

  def handle_invite_delivery(_invite, %{game_state: %{guild_id: guild_id}} = state)
      when guild_id != 0,
      do: {:reply, {:error, :already_in_guild}, state}

  def handle_invite_delivery(%{owner: owner} = invite, state) when is_pid(owner) do
    if state.pending_guild_invite do
      {:reply, {:error, :invite_pending}, state}
    else
      MessageRouter.send_to(state.connection_pid, %GuildInviteNotify{
        guild_id: invite.guild_id,
        guild_name: invite.guild_name,
        inviter_name: invite.inviter_name,
        guild: invite.guild,
        inviter_char_id: invite.inviter_char_id
      })

      pending = %{
        guild_id: invite.guild_id,
        inviter_char_id: invite.inviter_char_id,
        owner: owner
      }

      record_invitation("delivered")
      {:reply, :ok, %{state | pending_guild_invite: pending}}
    end
  end

  @doc """
  `:relations`-gated alliance request against another guild, identified by the
  target character (or name when the id is 0), who must be that other
  guild's own master. Delivery and pending-request bookkeeping happen in
  the target's session (`handle_alliance_delivery/2`), mirroring the guild
  invite flow (design "Alliance Request").
  """
  @spec handle_alliance_request(GuildAllianceRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_alliance_request(
        %GuildAllianceRequest{target_char_id: target_char_id, target_name: target_name},
        state
      ) do
    char_id = requester_char_id(state)

    with {:ok, requester, guild_state} <- require_relations(char_id),
         :ok <- Relations.siege_check(),
         {:ok, resolved_target_id} <- resolve_target(target_char_id, target_name),
         {:ok, target} <- fetch_character(resolved_target_id),
         :ok <- require_in_guild(target),
         :ok <- require_different_guild(requester.guild_id, target.guild_id),
         {:ok, target_guild_state} <- GuildManager.ensure_started(target.guild_id),
         :ok <- require_is_master(target_guild_state, target.id),
         :ok <- Relations.request_check(requester.guild_id, target.guild_id),
         {:ok, target_pid} <- fetch_target_pid(target.id) do
      request = %{
        from_guild_id: guild_state.guild_id,
        from_guild_name: guild_state.name,
        requester_char_id: requester.id,
        requester_name: requester.name
      }

      {:noreply, SocialHandler.request(state, :alliance_request, target_pid, request)}
    else
      {:error, _reason} = error -> ack_result(state, "alliance_request", error)
    end
  end

  @doc """
  Runs on the target master's session, invoked from `SocialHandler.info/2`:
  stores the pending request and sends the `GuildAllianceRequestNotify`. Rejects
  a target who stopped being a guild's master since the requester looked, and a
  second request while one is already pending. Mirrors
  `handle_invite_delivery/2`.
  """
  @spec handle_alliance_delivery(map(), SessionState.t()) ::
          {:reply, :ok | {:error, atom()}, SessionState.t()}
  def handle_alliance_delivery(request, state) do
    with {:ok, _master, _guild} <- require_master(requester_char_id(state)),
         :ok <- require_no_alliance_request(state) do
      MessageRouter.send_to(state.connection_pid, %GuildAllianceRequestNotify{
        guild_id: request.from_guild_id,
        guild_name: request.from_guild_name,
        requester_name: request.requester_name
      })

      pending = %{
        from_guild_id: request.from_guild_id,
        from_guild_name: request.from_guild_name,
        requester_char_id: request.requester_char_id
      }

      Metrics.record(:"aesir.guild.alliances", 1, %{event: "requested"})
      {:reply, :ok, %{state | pending_alliance_request: pending}}
    else
      {:error, _reason} = error -> {:reply, error, state}
    end
  end

  defp require_no_alliance_request(%{pending_alliance_request: nil}), do: :ok
  defp require_no_alliance_request(_state), do: {:error, :request_pending}

  @doc """
  The target master's accept/decline of a pending alliance request. Accept
  re-validates the responder's own master gating, then forms the alliance
  through `Guild.Relations.ally/2`. The requester is told either answer.

  Only a decline and a formed (or already existing) alliance spend the request.
  It keeps waiting when the requester is offline or no longer in the guild it
  asked for, and when the accept fails, which tells the requester too if the
  responder has no guild or either guild has no ally slot left.
  """
  @spec handle_alliance_response(GuildAllianceResponse.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_alliance_response(%GuildAllianceResponse{guild_id: guild_id, accept: accept}, state) do
    case state.pending_alliance_request do
      %{from_guild_id: ^guild_id} = request ->
        result = answer_alliance(accept, request, state)

        state |> settle_alliance(result) |> ack_result("alliance_response", result)

      _none ->
        ack_result(state, "alliance_response", {:error, :not_member})
    end
  end

  @doc """
  Turns down the pending guild invite and alliance request, if any, for a
  player leaving its map. The request declines as in
  `handle_alliance_response/2`: one whose requester is offline or changed guild
  outlives the departure. The player is told that the requester is unavailable
  either way, which is how the client keeps the request it can still answer.
  """
  @spec refuse_pending(SessionState.t()) :: SessionState.t()
  def refuse_pending(state), do: state |> refuse_invite() |> refuse_alliance_request()

  defp refuse_invite(%{pending_guild_invite: %{} = invite} = state) do
    record_invitation("cleared")
    notify_asker(invite.inviter_char_id, "invite_result", {:error, :invite_declined})
    %{state | pending_guild_invite: nil}
  end

  defp refuse_invite(state), do: state

  defp refuse_alliance_request(%{pending_alliance_request: %{} = request} = state) do
    result = decline_alliance(request)

    if match?({:error, _reason}, result),
      do: ack_result(state, "alliance_response", {:error, :target_offline})

    settle_alliance(state, result)
  end

  defp refuse_alliance_request(state), do: state

  @doc "`:relations`-gated break of an existing alliance with `guild_id`."
  @spec handle_alliance_break_request(GuildAllianceBreakRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_alliance_break_request(%GuildAllianceBreakRequest{guild_id: guild_id}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, _requester, guild_state} <- require_relations(char_id) do
        Relations.break(guild_state.guild_id, guild_id)
      end

    ack_result(state, "alliance_break", result)
  end

  @doc """
  `:relations`-gated antagonist declaration against another guild, identified by
  the target character (or name when the id is 0). Unlike an alliance
  request, this is unilateral and does not require the target to be online
  or their guild's master.
  """
  @spec handle_antagonist_request(GuildAntagonistRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_antagonist_request(
        %GuildAntagonistRequest{target_char_id: target_char_id, target_name: target_name},
        state
      ) do
    char_id = requester_char_id(state)

    result =
      with {:ok, _requester, guild_state} <- require_relations(char_id),
           {:ok, resolved_target_id} <- resolve_target(target_char_id, target_name),
           {:ok, target} <- fetch_character(resolved_target_id),
           :ok <- require_in_guild(target) do
        Relations.declare_antagonist(guild_state.guild_id, target.guild_id)
      end

    ack_result(state, "antagonist", result)
  end

  @doc "`:relations`-gated removal of an existing antagonist declaration against `guild_id`."
  @spec handle_antagonist_remove_request(GuildAntagonistRemoveRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_antagonist_remove_request(%GuildAntagonistRemoveRequest{guild_id: guild_id}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, _requester, guild_state} <- require_relations(char_id) do
        Relations.remove_antagonist(guild_state.guild_id, guild_id)
      end

    ack_result(state, "antagonist_remove", result)
  end

  defp requester_char_id(%{game_state: game_state}), do: game_state.character_id

  defp fetch_character(char_id) do
    case Repo.get(Character, char_id) do
      nil -> {:error, :not_member}
      character -> {:ok, character}
    end
  end

  defp require_no_guild(%Character{guild_id: 0}), do: :ok
  defp require_no_guild(%Character{}), do: {:error, :already_in_guild}

  defp require_emperium(%{game_state: game_state}) do
    if Inventory.held_amount(game_state.inventory, @emperium_id) >= 1 do
      :ok
    else
      {:error, :no_emperium}
    end
  end

  defp consume_emperium(%{game_state: game_state} = state) do
    index = Inventory.stackable_index(game_state.inventory, @emperium_id)

    case InventoryOps.remove(game_state.character_id, game_state.inventory, index, 1) do
      {:ok, persisted, _change} ->
        MessageRouter.send_to(state.connection_pid, InventoryView.item_removed(index, 1))
        %{state | game_state: %{game_state | inventory: persisted}}

      {:error, reason} ->
        Logger.warning(
          "Guild created but Emperium consume failed for character " <>
            "#{game_state.character_id}: #{inspect(reason)}"
        )

        state
    end
  end

  defp require_permission(0, _char_id, _action), do: {:error, :not_member}

  defp require_permission(guild_id, char_id, action) do
    case GuildManager.get(guild_id) do
      {:ok, %GuildState{} = guild_state} ->
        if Permissions.can?(guild_state, char_id, action) do
          {:ok, guild_state}
        else
          {:error, :no_permission}
        end

      {:error, :not_found} ->
        {:error, :not_member}
    end
  end

  defp require_not_full(%GuildState{} = guild_state) do
    if GuildState.full?(guild_state), do: {:error, :guild_full}, else: :ok
  end

  # The requester `Character` and the live `GuildState` of the guild they
  # belong to.
  defp own_guild(char_id) do
    with {:ok, requester} <- fetch_character(char_id),
         :ok <- require_in_guild(requester),
         {:ok, guild_state} <- GuildManager.ensure_started(requester.guild_id) do
      {:ok, requester, guild_state}
    end
  end

  # Gating of an alliance request and its answer: only the guild's own master
  # receives and responds.
  defp require_master(char_id) do
    with {:ok, requester, guild_state} <- own_guild(char_id),
         :ok <- require_is_master(guild_state, char_id) do
      {:ok, requester, guild_state}
    end
  end

  # Requester gating shared by every alliance/antagonist request: the master,
  # or a member whose position grants `can_relations`.
  defp require_relations(char_id) do
    with {:ok, requester, guild_state} <- own_guild(char_id) do
      if Permissions.can?(guild_state, char_id, :relations) do
        {:ok, requester, guild_state}
      else
        {:error, :no_permission}
      end
    end
  end

  defp require_in_guild(%Character{guild_id: 0}), do: {:error, :not_member}
  defp require_in_guild(%Character{}), do: :ok

  defp require_is_master(%GuildState{master_char_id: master_char_id}, char_id)
       when master_char_id == char_id,
       do: :ok

  defp require_is_master(%GuildState{}, _char_id), do: {:error, :no_permission}

  defp require_different_guild(guild_id, guild_id), do: {:error, :same_guild}
  defp require_different_guild(_requester_guild_id, _target_guild_id), do: :ok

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

  # Tells who sent an invite or an alliance request how it was answered.
  defp notify_asker(char_id, action, result) do
    {success, error} = outcome(result)

    Broadcast.to_player(char_id, %GuildActionResult{
      action: action,
      success: success,
      error: error
    })
  end

  defp record_invitation(event),
    do: Metrics.record(:"aesir.guild.invitations", 1, %{event: event})

  defp resolve_invite(false, invite, state) do
    record_invitation("declined")
    notify_asker(invite.inviter_char_id, "invite_result", {:error, :invite_declined})
    ack_result(state, "invite_response", :ok)
  end

  defp resolve_invite(true, invite, state) do
    result =
      with {:ok, character} <- fetch_character(requester_char_id(state)),
           :ok <- require_no_guild(character) do
        GuildManager.add_member(
          invite.guild_id,
          character,
          invite.inviter_char_id,
          invite.owner
        )
      end

    record_invitation(if match?({:ok, _}, result), do: "accepted", else: "join_failed")
    inviter = invite.inviter_char_id

    case result do
      {:ok, _guild} ->
        notify_asker(inviter, "invite_result", :ok)

      {:error, :guild_full} ->
        notify_asker(inviter, "invite_result", result)

      {:error, :already_in_guild} ->
        notify_asker(inviter, "invite_result", {:error, :invite_declined})

      {:error, _reason} ->
        :ok
    end

    ack_and_attach(state, "invite_response", result)
  end

  defp decline_alliance(request) do
    with :ok <- require_still_asking(request) do
      Metrics.record(:"aesir.guild.alliances", 1, %{event: "declined"})
      requester = request.requester_char_id
      notify_asker(requester, "alliance_result", {:error, :alliance_declined})
    end
  end

  defp answer_alliance(false, request, state) do
    with {:ok, _master, _guild} <- require_master(requester_char_id(state)),
         do: decline_alliance(request)
  end

  defp answer_alliance(true, request, state) do
    with :ok <- require_still_asking(request) do
      requester = request.requester_char_id

      result =
        with {:ok, _master, guild} <- require_master(requester_char_id(state)),
             do: Relations.ally(guild.guild_id, request.from_guild_id)

      case result do
        {:error, reason} when reason in [:not_member, :ally_limit] ->
          notify_asker(requester, "alliance_result", {:error, :ally_limit})

        formed when formed in [:ok, {:error, :already_allied}] ->
          notify_asker(requester, "alliance_result", :ok)

        {:error, _reason} ->
          :ok
      end

      result
    end
  end

  defp settle_alliance(state, result)
       when result in [:ok, {:error, :already_allied}, {:error, :same_guild}],
       do: %{state | pending_alliance_request: nil}

  defp settle_alliance(state, _unanswered), do: state

  defp require_still_asking(%{requester_char_id: char_id, from_guild_id: guild_id}) do
    with {:ok, _pid} <- fetch_target_pid(char_id),
         {:ok, requester} <- fetch_character(char_id) do
      if requester.guild_id == guild_id, do: :ok, else: {:error, :not_member}
    end
  end

  defp ack_and_attach(state, action, {:ok, %GuildState{} = guild_state} = result) do
    state
    |> SocialHandler.attach_to_guild(guild_state)
    |> ack_result(action, result)
  end

  defp ack_and_attach(state, action, result), do: ack_result(state, action, result)

  @doc """
  The guild master spends one guild skill point (`GuildSkillUpRequest`).

  Delegates validation to `GuildManager.allocate_skill_point/3`; the refreshed
  `GuildInfo` reaches every member (including the requester) through the
  guild-updated broadcast, so the reply here is only the `GuildActionResult`.
  """
  @spec handle_skill_up_request(GuildSkillUpRequest.t(), SessionState.t()) ::
          {:noreply, SessionState.t()}
  def handle_skill_up_request(%GuildSkillUpRequest{skill_id: skill_id}, state) do
    char_id = requester_char_id(state)

    result =
      with {:ok, requester} <- fetch_character(char_id) do
        GuildManager.allocate_skill_point(requester.guild_id, char_id, skill_id)
      end

    ack_result(state, "skill_up", result)
  end

  defp ack_result(%{connection_pid: connection_pid} = state, action, result) do
    {success, error} = outcome(result)

    MessageRouter.send_to(connection_pid, %GuildActionResult{
      action: action,
      success: success,
      error: error
    })

    {:noreply, state}
  end

  defp outcome({:error, reason}), do: {false, map_error(reason)}
  defp outcome(_ok), do: {true, :GUILD_ERR_NONE}

  defp map_error(:name_taken), do: :GUILD_ERR_NAME_TAKEN
  defp map_error(:invalid_name), do: :GUILD_ERR_NAME_TAKEN
  defp map_error(:already_in_guild), do: :GUILD_ERR_ALREADY_IN_GUILD
  defp map_error(:no_emperium), do: :GUILD_ERR_NO_EMPERIUM
  defp map_error(:guild_full), do: :GUILD_ERR_GUILD_FULL
  defp map_error(:no_permission), do: :GUILD_ERR_NO_PERMISSION
  defp map_error(:invalid_emblem), do: :GUILD_ERR_INVALID_EMBLEM
  defp map_error(:cannot_target_master), do: :GUILD_ERR_CANNOT_TARGET_MASTER
  defp map_error(:invalid_position), do: :GUILD_ERR_INVALID_POSITION
  defp map_error(:target_offline), do: :GUILD_ERR_TARGET_OFFLINE
  defp map_error(:invite_pending), do: :GUILD_ERR_ALREADY_IN_GUILD
  defp map_error(:invite_declined), do: :GUILD_ERR_INVITE_DECLINED
  defp map_error(:not_member), do: :GUILD_ERR_NOT_MEMBER
  defp map_error(:not_master), do: :GUILD_ERR_NO_PERMISSION
  defp map_error(:no_skill_points), do: :GUILD_ERR_NO_SKILL_POINTS
  defp map_error(:prerequisite_not_met), do: :GUILD_ERR_SKILL_REQUIREMENT
  defp map_error(:unknown_skill), do: :GUILD_ERR_SKILL_REQUIREMENT
  defp map_error(:max_level_reached), do: :GUILD_ERR_SKILL_MAXED
  defp map_error(:ally_limit), do: :GUILD_ERR_ALLY_LIMIT
  defp map_error(:antagonist_limit), do: :GUILD_ERR_ANTAGONIST_LIMIT
  defp map_error(:already_allied), do: :GUILD_ERR_ALREADY_ALLIED
  defp map_error(:already_antagonist), do: :GUILD_ERR_ALREADY_ANTAGONIST
  defp map_error(:not_related), do: :GUILD_ERR_NOT_RELATED
  defp map_error(:same_guild), do: :GUILD_ERR_SAME_GUILD
  defp map_error(:siege_active), do: :GUILD_ERR_SIEGE_ACTIVE
  defp map_error(:request_pending), do: :GUILD_ERR_REQUEST_PENDING
  defp map_error(:alliance_declined), do: :GUILD_ERR_ALLIANCE_DECLINED
  defp map_error(:not_found), do: :GUILD_ERR_NOT_MEMBER

  defp map_error(other) do
    Logger.warning("Unmapped guild error reason #{inspect(other)}, defaulting to NOT_MEMBER")
    :GUILD_ERR_NOT_MEMBER
  end
end
