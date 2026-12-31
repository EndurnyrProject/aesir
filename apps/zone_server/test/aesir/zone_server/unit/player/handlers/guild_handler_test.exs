defmodule Aesir.ZoneServer.Unit.Player.Handlers.GuildHandlerTest do
  use Aesir.DataCase, async: false

  import Aesir.Factory, only: [insert: 2]

  import Ecto.Query
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.Guild, as: GuildModel
  alias Aesir.Commons.Models.GuildExpulsion
  alias Aesir.Commons.Models.InventoryItem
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
  alias Aesir.Net.GuildInfo
  alias Aesir.Net.GuildInviteNotify
  alias Aesir.Net.GuildInviteRequest
  alias Aesir.Net.GuildInviteResponse
  alias Aesir.Net.GuildLeaveRequest
  alias Aesir.Net.GuildMemberPositionRequest
  alias Aesir.Net.GuildNoticeEditRequest
  alias Aesir.Net.GuildPositionEditRequest
  alias Aesir.Net.GuildSkillUpRequest
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Guild.View, as: GuildView
  alias Aesir.ZoneServer.Mmo.Woe.Server, as: WoeServer
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @emperium_id 714
  @newbie_position 19

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    on_exit(&ClusterTestHelper.clear_all/0)
    :ok
  end

  defp start_guild(master_name) do
    master = insert(:starting_character, name: master_name)
    {:ok, guild_state} = GuildManager.create("Guild-#{master_name}", master)
    {Repo.get(Character, master.id), guild_state}
  end

  defp add_member(guild_id, name) do
    member = insert(:starting_character, name: name)
    {:ok, _state} = GuildManager.add_member(guild_id, member)
    Repo.get(Character, member.id)
  end

  # A guild whose Newbie position grants `can_relations`, and a member holding it.
  defp grant_diplomat_position(master_name, member_name) do
    {master, guild} = start_guild(master_name)
    diplomat = add_member(guild.guild_id, member_name)

    {:ok, _state} =
      GuildManager.edit_position(guild.guild_id, master.id, %{
        index: @newbie_position,
        name: "Diplomat",
        can_invite: false,
        can_expel: false,
        can_relations: true
      })

    {diplomat, guild}
  end

  defp state_for(%Character{} = character, overrides \\ %{}) do
    game_state = PlayerState.new(character)

    %SessionState{
      connection_pid: self(),
      game_state: Map.merge(game_state, overrides)
    }
  end

  defp invited_to(state, guild_id, inviter_char_id) do
    invite = %{guild_id: guild_id, inviter_char_id: inviter_char_id, owner: self()}
    %{state | pending_guild_invite: invite}
  end

  defp asked_by(state, requester, guild) do
    request = %{
      from_guild_id: guild.guild_id,
      from_guild_name: guild.name,
      requester_char_id: requester.id
    }

    %{state | pending_alliance_request: request}
  end

  defp assert_answered(error) do
    assert_received {:send, :gameplay,
                     {:guild_action_result,
                      %GuildActionResult{
                        action: "alliance_response",
                        success: false,
                        error: ^error
                      }}}
  end

  # What a player registered on the test process was told by another session.
  defp assert_told(action, error) do
    assert_received {:"$gen_cast",
                     {:send_packet,
                      %GuildActionResult{action: ^action, success: false, error: ^error}}}
  end

  defp assert_told_accepted(action) do
    assert_received {:"$gen_cast",
                     {:send_packet,
                      %GuildActionResult{action: ^action, success: true, error: :GUILD_ERR_NONE}}}
  end

  defp with_emperium(state) do
    inventory = %{
      0 => %InventoryItem{id: :rand.uniform(1_000_000), nameid: @emperium_id, amount: 1}
    }

    %{state | game_state: %{state.game_state | inventory: inventory}}
  end

  defp register_online(%Character{} = character, pid \\ self()) do
    UnitRegistry.register_player(PlayerState.new(character), pid)
  end

  # The test process stands for both sessions: the target's answers the request
  # it received, then the sender's handles that answer.
  defp settle_request(sender_state, target_state) do
    assert_received {:social, {:request, _kind, _payload, _reply_to} = request}
    {:noreply, target_state} = SocialHandler.info(request, target_state)
    assert_received {:social, {:answered, _ref, _result} = answer}
    {:noreply, _sender_state} = SocialHandler.info(answer, sender_state)
    target_state
  end

  defp bmp(width, height) do
    "BM" <> <<0::size(16 * 8)>> <> <<width::little-signed-32, height::little-signed-32>>
  end

  @tag :capture_log
  test "a guild that may run on a node that does not answer is neither rebuilt nor left" do
    {master, guild} = start_guild("Unanswered")
    ClusterTestHelper.clear_all()
    stub(Entry, :find, fn {:guild, _id} -> :unconfirmed end)
    state = state_for(master)

    assert GuildManager.ensure_started(guild.guild_id) == {:error, :unconfirmed}
    assert SocialHandler.restore_guild(state) == state
    assert GuildManager.get(guild.guild_id) == {:error, :not_found}
  end

  describe "handle_create_request/2" do
    test "a valid name consumes one Emperium, creates the guild, and sends GuildInfo" do
      master = insert(:starting_character, name: "Alice")
      state = with_emperium(state_for(master))

      expect(InventoryOps, :remove, fn char_id, inventory, 0, 1 ->
        assert char_id == master.id
        {:ok, Map.delete(inventory, 0), {:removed, 0}}
      end)

      assert {:noreply, new_state} =
               GuildHandler.handle_create_request(%GuildCreateRequest{name: "Vanguard"}, state)

      assert new_state.game_state.inventory == %{}

      assert_received {:send, :gameplay, {:item_removed, _}}

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "create",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      assert_received {:send, :gameplay, {:guild_info, %GuildInfo{members: members}}}
      assert Enum.any?(members, &(&1.char_id == master.id and &1.position_index == 0))

      persisted = Repo.get(Character, master.id)
      assert persisted.guild_id > 0
      assert persisted.guild_position == 0
    end

    test "a duplicate name acks NAME_TAKEN and leaves the Emperium untouched" do
      {_master, _guild} = start_guild("Bobby")
      other = insert(:starting_character, name: "Carol")
      state = with_emperium(state_for(other))

      reject(&InventoryOps.remove/4)

      assert {:noreply, _state} =
               GuildHandler.handle_create_request(%GuildCreateRequest{name: "Guild-Bobby"}, state)

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "create",
                          success: false,
                          error: :GUILD_ERR_NAME_TAKEN
                        }}}

      refute_received {:send, :gameplay, {:item_removed, _}}
      assert Repo.get(Character, other.id).guild_id == 0
    end

    test "already being in a guild acks ALREADY_IN_GUILD and leaves the Emperium untouched" do
      {master, _guild} = start_guild("Dave")
      state = with_emperium(state_for(master))

      reject(&InventoryOps.remove/4)

      assert {:noreply, _state} =
               GuildHandler.handle_create_request(%GuildCreateRequest{name: "SecondGuild"}, state)

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "create",
                          success: false,
                          error: :GUILD_ERR_ALREADY_IN_GUILD
                        }}}

      refute_received {:send, :gameplay, {:item_removed, _}}
    end

    test "a missing Emperium acks NO_EMPERIUM without creating the guild" do
      loner = insert(:starting_character, name: "Ellie")
      state = state_for(loner)

      reject(&InventoryOps.remove/4)

      assert {:noreply, _state} =
               GuildHandler.handle_create_request(%GuildCreateRequest{name: "NoEmp"}, state)

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "create",
                          success: false,
                          error: :GUILD_ERR_NO_EMPERIUM
                        }}}

      assert Repo.get(Character, loner.id).guild_id == 0
    end
  end

  describe "the master's guild skill block" do
    @guild_skills [10_010, 10_011, 10_012, 10_013]

    defp blocked?(game_state, before) do
      game_state.skill_cooldowns |> Map.keys() |> Enum.sort() == @guild_skills and
        Enum.all?(Map.values(game_state.skill_cooldowns), &(&1 >= before + 300_000))
    end

    defp create_guild(master) do
      stub(InventoryOps, :remove, fn _char_id, inventory, 0, 1 ->
        {:ok, Map.delete(inventory, 0), {:removed, 0}}
      end)

      {:noreply, state} =
        GuildHandler.handle_create_request(
          %GuildCreateRequest{name: "Blocked#{master.id}"},
          with_emperium(state_for(master))
        )

      state.game_state
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal blocks it when the guild is created and when the master logs in" do
      before = System.monotonic_time(:millisecond)
      assert blocked?(create_guild(insert(:starting_character, name: "Blocker")), before)

      {master, guild} = start_guild("Relogger")
      member = add_member(guild.guild_id, "Follower")

      assert blocked?(SocialHandler.restore_guild(state_for(master)).game_state, before)
      assert SocialHandler.restore_guild(state_for(member)).game_state.skill_cooldowns == %{}
    end

    @tag game_mode: :renewal
    test "renewal blocks nothing" do
      assert create_guild(insert(:starting_character, name: "NoBlocker")).skill_cooldowns == %{}

      {master, _guild} = start_guild("NoRelogger")
      assert SocialHandler.restore_guild(state_for(master)).game_state.skill_cooldowns == %{}
    end
  end

  describe "handle_invite_request/2" do
    test "the master invites an online target, delivers, and acks success" do
      {master, guild} = start_guild("Fiona")
      target = insert(:starting_character, name: "Gill")
      register_online(target)

      assert {:noreply, state} =
               GuildHandler.handle_invite_request(
                 %GuildInviteRequest{target_char_id: target.id, target_name: ""},
                 state_for(master)
               )

      refute_received {:send, :gameplay, {:guild_action_result, _}}
      invited = settle_request(state, state_for(target))
      assert invited.pending_guild_invite.guild_id == guild.guild_id
      assert invited.pending_guild_invite.inviter_char_id == master.id

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "a member without the INVITE flag acks NO_PERMISSION and delivers nothing" do
      {_master, guild} = start_guild("Hana")
      newbie = add_member(guild.guild_id, "Ivos")
      target = insert(:starting_character, name: "Josy")
      register_online(target)

      assert {:noreply, _state} =
               GuildHandler.handle_invite_request(
                 %GuildInviteRequest{target_char_id: target.id, target_name: ""},
                 state_for(newbie)
               )

      refute_received {:social, {:request, _kind, _payload, _reply_to}}

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}
    end

    test "an offline target acks TARGET_OFFLINE" do
      {master, _guild} = start_guild("Kira")
      target = insert(:starting_character, name: "Lios")

      assert {:noreply, _state} =
               GuildHandler.handle_invite_request(
                 %GuildInviteRequest{target_char_id: target.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_TARGET_OFFLINE
                        }}}
    end

    test "a target already in a guild acks ALREADY_IN_GUILD" do
      {master, _guild} = start_guild("Mira")
      {other_master, _other} = start_guild("Nero")
      register_online(other_master)

      assert {:noreply, _state} =
               GuildHandler.handle_invite_request(
                 %GuildInviteRequest{target_char_id: other_master.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_ALREADY_IN_GUILD
                        }}}
    end
  end

  describe "handle_invite_delivery/2" do
    test "stores the pending invite, sends GuildInviteNotify, and rejects a duplicate" do
      invitee = insert(:starting_character, name: "Otto")

      invite = %{
        owner: self(),
        guild_id: 42,
        guild_name: "Vanguard",
        inviter_char_id: 1,
        inviter_name: "Alice",
        guild: nil
      }

      assert {:reply, :ok, state} =
               GuildHandler.handle_invite_delivery(invite, state_for(invitee))

      assert_received {:send, :gameplay,
                       {:guild_invite_notify,
                        %GuildInviteNotify{guild_id: 42, guild_name: "Vanguard"}}}

      assert %{guild_id: 42} = state.pending_guild_invite

      assert {:reply, {:error, :invite_pending}, ^state} =
               GuildHandler.handle_invite_delivery(invite, state)
    end

    test "the notify carries the inviting guild's snapshot and the inviter's id" do
      {master, guild} = start_guild("Olwen")
      invitee = insert(:starting_character, name: "Orrin")
      guild_id = guild.guild_id
      master_id = master.id

      invite = %{
        owner: self(),
        guild_id: guild_id,
        guild_name: guild.name,
        inviter_char_id: master_id,
        inviter_name: master.name,
        guild: GuildView.guild_info(guild)
      }

      assert {:reply, :ok, _state} =
               GuildHandler.handle_invite_delivery(invite, state_for(invitee))

      assert_received {:send, :gameplay,
                       {:guild_invite_notify,
                        %GuildInviteNotify{
                          guild_id: ^guild_id,
                          inviter_name: "Olwen",
                          inviter_char_id: ^master_id,
                          guild: %GuildInfo{
                            guild_id: ^guild_id,
                            name: "Guild-Olwen",
                            master_char_id: ^master_id,
                            max_members: 16,
                            members: [%{char_id: ^master_id}]
                          }
                        }}}
    end
  end

  describe "an invite the target cannot take" do
    setup do
      {master, _guild} = start_guild("Odile")
      target = insert(:starting_character, name: "Osric")
      register_online(target)
      %{master: master, target: target}
    end

    defp invite(master, target, target_state) do
      {:noreply, state} =
        GuildHandler.handle_invite_request(
          %GuildInviteRequest{target_char_id: target.id, target_name: ""},
          state_for(master)
        )

      assert settle_request(state, target_state) == target_state
    end

    test "is refused while an earlier one waits for an answer", context do
      invite(context.master, context.target, invited_to(state_for(context.target), 42, 1))

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_ALREADY_IN_GUILD
                        }}}
    end

    test "is refused for a player who joined a guild since the inviter looked", context do
      invite(context.master, context.target, state_for(context.target, %{guild_id: 42}))
      refute_received {:send, :gameplay, {:guild_invite_notify, _}}

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_ALREADY_IN_GUILD
                        }}}
    end

    test "is declined for a player whose client is gone", context do
      invite(context.master, context.target, %{state_for(context.target) | lingering: make_ref()})

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite",
                          success: false,
                          error: :GUILD_ERR_INVITE_DECLINED
                        }}}
    end
  end

  describe "handle_invite_response/2" do
    test "accept joins the target at the Newbie position and sends GuildInfo" do
      {_master, guild} = start_guild("Petra")
      invitee = insert(:starting_character, name: "Quinn")

      pending = %{
        pending_guild_invite: %{
          guild_id: guild.guild_id,
          inviter_char_id: 1,
          owner: self()
        }
      }

      state = Map.merge(state_for(invitee), pending)

      assert {:noreply, new_state} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: true},
                 state
               )

      assert new_state.pending_guild_invite == nil
      assert new_state.game_state.guild_id == guild.guild_id

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "invite_response",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      assert_received {:send, :gameplay, {:guild_info, %GuildInfo{members: members}}}
      joined = Enum.find(members, &(&1.char_id == invitee.id))
      assert joined.position_index == @newbie_position

      persisted = Repo.get(Character, invitee.id)
      assert persisted.guild_id == guild.guild_id
      assert persisted.guild_position == @newbie_position
    end

    test "accept logs the join with the inviter as actor" do
      {master, guild} = start_guild("Perrin")
      invitee = insert(:starting_character, name: "Quenby")

      pending = %{
        pending_guild_invite: %{
          guild_id: guild.guild_id,
          inviter_char_id: master.id,
          owner: self()
        }
      }

      assert {:noreply, _state} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: true},
                 Map.merge(state_for(invitee), pending)
               )

      assert_received {:send, :gameplay, {:guild_info, %GuildInfo{activity: [joined | _]}}}

      assert %{kind: :GUILD_ACTIVITY_JOINED, subject: "Quenby", actor: "Perrin"} = joined
    end

    test "decline clears the pending invite and acks success without joining" do
      {_master, guild} = start_guild("Rhea")
      invitee = insert(:starting_character, name: "Sven")

      pending = %{
        pending_guild_invite: %{
          guild_id: guild.guild_id,
          inviter_char_id: 1,
          owner: self()
        }
      }

      state = Map.merge(state_for(invitee), pending)

      assert {:noreply, new_state} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: false},
                 state
               )

      assert new_state.pending_guild_invite == nil
      assert Repo.get(Character, invitee.id).guild_id == 0

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "invite_response", success: true}}}
    end

    test "accepting tells the inviter" do
      {inviter, guild} = start_guild("Torsten")
      register_online(inviter)
      invitee = insert(:starting_character, name: "Tuva")

      assert {:noreply, _state} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: true},
                 invited_to(state_for(invitee), guild.guild_id, inviter.id)
               )

      assert_told_accepted("invite_result")
    end

    test "an answer for another guild leaves the invite waiting" do
      invitee = insert(:starting_character, name: "Tara")
      state = invited_to(state_for(invitee), 42, 1)

      assert {:noreply, ^state} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: 43, accept: true},
                 state
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "invite_response", success: false}}}
    end

    test "accepting after creating a guild counts as declining" do
      {inviter, guild} = start_guild("Tove")
      {invitee, own_guild} = start_guild("Tycho")
      register_online(inviter)

      assert {:noreply, %{pending_guild_invite: nil}} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: true},
                 invited_to(state_for(invitee), guild.guild_id, inviter.id)
               )

      assert Repo.get(Character, invitee.id).guild_id == own_guild.guild_id
      assert_told("invite_result", :GUILD_ERR_INVITE_DECLINED)
    end

    test "accepting an invite to a guild that filled up tells the inviter" do
      {inviter, guild} = start_guild("Tilde")
      invitee = insert(:starting_character, name: "Teun")
      register_online(inviter)

      stub(GuildManager, :add_member, fn _id, _character, _inviter, _owner ->
        {:error, :guild_full}
      end)

      assert {:noreply, %{pending_guild_invite: nil}} =
               GuildHandler.handle_invite_response(
                 %GuildInviteResponse{guild_id: guild.guild_id, accept: true},
                 invited_to(state_for(invitee), guild.guild_id, inviter.id)
               )

      assert_told("invite_result", :GUILD_ERR_GUILD_FULL)
    end
  end

  describe "handle_alliance_request/2" do
    test "a non-master requester acks NO_PERMISSION and delivers nothing" do
      {_master, guild} = start_guild("Aria")
      newbie = add_member(guild.guild_id, "Milo")
      target = insert(:starting_character, name: "Nash")

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target.id, target_name: ""},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}

      refute_received {:social, {:request, _kind, _payload, _reply_to}}
    end

    test "a target who is not their guild's master acks NO_PERMISSION" do
      {master, _guild} = start_guild("Bram")
      {_target_master, target_guild} = start_guild("Cleo")
      target_newbie = add_member(target_guild.guild_id, "Dorn")
      register_online(target_newbie)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target_newbie.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}
    end

    test "a target in the requester's own guild acks SAME_GUILD" do
      {master, guild} = start_guild("Egon")
      member = add_member(guild.guild_id, "Fira")
      register_online(member)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: member.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_SAME_GUILD
                        }}}
    end

    test "a guildless target acks NOT_MEMBER" do
      {master, _guild} = start_guild("Gwen")
      target = insert(:starting_character, name: "Hollis")

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_NOT_MEMBER
                        }}}
    end

    test "an active siege refuses the request before looking at its target" do
      {master, _guild} = start_guild("Imke")
      guildless = insert(:starting_character, name: "Joost")

      stub(WoeServer, :active?, fn -> true end)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: guildless.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_SIEGE_ACTIVE
                        }}}
    end

    test "a valid request against an online target master delivers and acks success" do
      {master, guild} = start_guild("Lena")
      {target_master, _target_guild} = start_guild("Milo")
      register_online(target_master)

      assert {:noreply, state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target_master.id, target_name: ""},
                 state_for(master)
               )

      asked = settle_request(state, state_for(target_master))

      assert asked.pending_alliance_request == %{
               from_guild_id: guild.guild_id,
               from_guild_name: guild.name,
               requester_char_id: master.id
             }

      requester_name = master.name

      assert_received {:send, :gameplay,
                       {:guild_alliance_request_notify,
                        %GuildAllianceRequestNotify{requester_name: ^requester_name}}}

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "a target with a request already pending acks REQUEST_PENDING" do
      {master, _guild} = start_guild("Jora")
      {target_master, _target_guild} = start_guild("Kellan")
      {rival, rival_guild} = start_guild("Lotte")
      register_online(target_master)
      asked = asked_by(state_for(target_master), rival, rival_guild)

      assert {:noreply, state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target_master.id, target_name: ""},
                 state_for(master)
               )

      assert settle_request(state, asked) == asked

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_REQUEST_PENDING
                        }}}
    end
  end

  describe "handle_alliance_delivery/2" do
    test "stores the pending request, sends GuildAllianceRequestNotify, and rejects a duplicate" do
      {target_master, _target_guild} = start_guild("Ivor")

      request = %{
        from_guild_id: 42,
        from_guild_name: "Vanguard",
        requester_char_id: 1,
        requester_name: "Alice"
      }

      assert {:reply, :ok, state} =
               GuildHandler.handle_alliance_delivery(request, state_for(target_master))

      assert_received {:send, :gameplay,
                       {:guild_alliance_request_notify,
                        %GuildAllianceRequestNotify{
                          guild_id: 42,
                          guild_name: "Vanguard",
                          requester_name: "Alice"
                        }}}

      assert %{from_guild_id: 42} = state.pending_alliance_request

      assert {:reply, {:error, :request_pending}, ^state} =
               GuildHandler.handle_alliance_delivery(request, state)
    end

    test "a target who stopped being a master since the request was sent refuses it" do
      {master, _guild} = start_guild("Mira")
      {target_master, target_guild} = start_guild("Nolan")
      register_online(target_master)

      assert {:noreply, state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target_master.id, target_name: ""},
                 state_for(master)
               )

      assert :ok = GuildManager.remove_member(target_guild.guild_id, target_master.id)

      assert settle_request(state, state_for(target_master)).pending_alliance_request == nil
      refute_received {:send, :gameplay, {:guild_alliance_request_notify, _notify}}

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_request",
                          success: false,
                          error: :GUILD_ERR_NOT_MEMBER
                        }}}
    end
  end

  describe "handle_alliance_response/2" do
    test "no pending request for guild_id acks NOT_MEMBER" do
      {master, _guild} = start_guild("Nadia")

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: 999, accept: true},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_response",
                          success: false,
                          error: :GUILD_ERR_NOT_MEMBER
                        }}}
    end

    test "accept calls Relations.ally/2 with (responder_guild_id, from_guild_id) and clears the pending request" do
      {responder, responder_guild} = start_guild("Otis")
      {requester, %{guild_id: requester_guild_id} = requester_guild} = start_guild("Orla")
      register_online(requester)
      state = asked_by(state_for(responder), requester, requester_guild)

      expect(Relations, :ally, fn responder_guild_id, from_guild_id ->
        assert responder_guild_id == responder_guild.guild_id
        assert from_guild_id == requester_guild_id
        :ok
      end)

      assert {:noreply, new_state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild_id, accept: true},
                 state
               )

      assert new_state.pending_alliance_request == nil

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_response",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "decline notifies the requester with ALLIANCE_DECLINED and clears the pending request" do
      {responder, _guild} = start_guild("Petra")
      {requester, requester_guild} = start_guild("Quill")
      register_online(requester)
      state = asked_by(state_for(responder), requester, requester_guild)

      expect(Broadcast, :to_player, fn char_id, packet ->
        assert char_id == requester.id

        assert %GuildActionResult{
                 action: "alliance_result",
                 success: false,
                 error: :GUILD_ERR_ALLIANCE_DECLINED
               } = packet

        :ok
      end)

      assert {:noreply, new_state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: false},
                 state
               )

      assert new_state.pending_alliance_request == nil

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_response",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "accepting forms the alliance and tells the requester" do
      {responder, guild} = start_guild("Ragna")
      {requester, requester_guild} = start_guild("Roald")
      register_online(requester)

      assert {:noreply, %{pending_alliance_request: nil}} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: true},
                 asked_by(state_for(responder), requester, requester_guild)
               )

      assert Relations.allied?(guild.guild_id, requester_guild.guild_id)
      assert_told_accepted("alliance_result")
    end

    for accept <- [true, false] do
      test "answering #{accept} to a requester who went offline keeps the request" do
        {responder, _guild} = start_guild("Renata")
        {requester, requester_guild} = start_guild("Rolf")
        state = asked_by(state_for(responder), requester, requester_guild)
        reject(&Relations.ally/2)

        assert {:noreply, ^state} =
                 GuildHandler.handle_alliance_response(
                   %GuildAllianceResponse{
                     guild_id: requester_guild.guild_id,
                     accept: unquote(accept)
                   },
                   state
                 )

        assert_answered(:GUILD_ERR_TARGET_OFFLINE)
      end

      test "answering #{accept} to a requester who changed guild keeps the request" do
        {responder, _guild} = start_guild("Runa")
        {_former_master, former_guild} = start_guild("Rasmus")
        {requester, _new_guild} = start_guild("Rikke")
        register_online(requester)
        state = asked_by(state_for(responder), requester, former_guild)
        reject(&Relations.ally/2)

        assert {:noreply, ^state} =
                 GuildHandler.handle_alliance_response(
                   %GuildAllianceResponse{
                     guild_id: former_guild.guild_id,
                     accept: unquote(accept)
                   },
                   state
                 )

        assert_answered(:GUILD_ERR_NOT_MEMBER)
        refute_received {:"$gen_cast", {:send_packet, _}}
      end
    end

    test "accepting after leaving the guild tells both sides and keeps the request" do
      responder = insert(:starting_character, name: "Sanna")
      {requester, requester_guild} = start_guild("Selma")
      register_online(requester)
      state = asked_by(state_for(responder), requester, requester_guild)

      assert {:noreply, ^state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: true},
                 state
               )

      assert_answered(:GUILD_ERR_NOT_MEMBER)
      assert_told("alliance_result", :GUILD_ERR_ALLY_LIMIT)
    end

    test "accepting with either side at the ally limit tells both and keeps the request" do
      {responder, _guild} = start_guild("Signe")
      {requester, requester_guild} = start_guild("Sture")
      register_online(requester)
      state = asked_by(state_for(responder), requester, requester_guild)
      stub(Relations, :ally, fn _responder_guild, _asking_guild -> {:error, :ally_limit} end)

      assert {:noreply, ^state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: true},
                 state
               )

      assert_answered(:GUILD_ERR_ALLY_LIMIT)
      assert_told("alliance_result", :GUILD_ERR_ALLY_LIMIT)
    end

    test "a request between guilds allied since is spent by accepting it" do
      {responder, guild} = start_guild("Solveig")
      {requester, requester_guild} = start_guild("Sune")
      register_online(requester)
      assert :ok = Relations.ally(guild.guild_id, requester_guild.guild_id)

      assert {:noreply, %{pending_alliance_request: nil}} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: true},
                 asked_by(state_for(responder), requester, requester_guild)
               )

      assert_answered(:GUILD_ERR_ALREADY_ALLIED)
      assert_told_accepted("alliance_result")
    end
  end

  describe "refuse_pending/1 with an alliance request" do
    setup do
      {leaver, _guild} = start_guild("Torvald")
      {requester, requester_guild} = start_guild("Thyra")
      %{leaver: leaver, requester: requester, requester_guild: requester_guild}
    end

    test "keeps the request of an offline requester and tells the leaver", context do
      state = asked_by(state_for(context.leaver), context.requester, context.requester_guild)

      assert GuildHandler.refuse_pending(state) == state
      assert_answered(:GUILD_ERR_TARGET_OFFLINE)
    end

    test "keeps the request of a requester who changed guild and tells only the leaver",
         context do
      register_online(context.requester)
      {_master, former_guild} = start_guild("Tyra")
      state = asked_by(state_for(context.leaver), context.requester, former_guild)

      assert GuildHandler.refuse_pending(state) == state
      assert_answered(:GUILD_ERR_TARGET_OFFLINE)
      refute_received {:send, :gameplay, {:guild_action_result, _}}
      refute_received {:"$gen_cast", {:send_packet, _}}
    end
  end

  describe "handle_alliance_break_request/2" do
    test "the master breaks an existing alliance" do
      {master_a, guild_a} = start_guild("Rurik")
      {master_b, guild_b} = start_guild("Silas")
      register_online(master_b)
      assert :ok = Relations.ally(guild_a.guild_id, guild_b.guild_id)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_break_request(
                 %GuildAllianceBreakRequest{guild_id: guild_b.guild_id},
                 state_for(master_a)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_break",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "an active siege refuses the break with SIEGE_ACTIVE" do
      {master_a, _guild_a} = start_guild("Tamsin")
      {_master_b, guild_b} = start_guild("Ulric")

      stub(WoeServer, :active?, fn -> true end)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_break_request(
                 %GuildAllianceBreakRequest{guild_id: guild_b.guild_id},
                 state_for(master_a)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_break",
                          success: false,
                          error: :GUILD_ERR_SIEGE_ACTIVE
                        }}}
    end
  end

  describe "handle_antagonist_request/2" do
    test "the master declares an antagonist against an online target's guild" do
      {master, _guild} = start_guild("Vesna")
      {target_master, _target_guild} = start_guild("Wren")
      register_online(target_master)

      assert {:noreply, _state} =
               GuildHandler.handle_antagonist_request(
                 %GuildAntagonistRequest{target_char_id: target_master.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "antagonist",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "the antagonist limit refuses a fourth declaration" do
      {master, guild} = start_guild("Xerxes")

      Enum.each(1..3, fn n ->
        {other_master, _other_guild} = start_guild("Yara#{n}")
        register_online(other_master)
        assert :ok = Relations.declare_antagonist(guild.guild_id, other_master.guild_id)
      end)

      {fourth_master, _fourth_guild} = start_guild("Zelah")
      register_online(fourth_master)

      assert {:noreply, _state} =
               GuildHandler.handle_antagonist_request(
                 %GuildAntagonistRequest{target_char_id: fourth_master.id, target_name: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "antagonist",
                          success: false,
                          error: :GUILD_ERR_ANTAGONIST_LIMIT
                        }}}
    end
  end

  describe "handle_antagonist_remove_request/2" do
    test "the master removes an existing antagonist declaration" do
      {master, guild} = start_guild("Aldric")
      {other_master, other_guild} = start_guild("Bellamy")
      register_online(other_master)
      assert :ok = Relations.declare_antagonist(guild.guild_id, other_guild.guild_id)

      assert {:noreply, _state} =
               GuildHandler.handle_antagonist_remove_request(
                 %GuildAntagonistRemoveRequest{guild_id: other_guild.guild_id},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "antagonist_remove",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}
    end

    test "a missing antagonist relation refuses with NOT_RELATED" do
      {master, _guild} = start_guild("Cadmus")
      {_other_master, other_guild} = start_guild("Delia")

      assert {:noreply, _state} =
               GuildHandler.handle_antagonist_remove_request(
                 %GuildAntagonistRemoveRequest{guild_id: other_guild.guild_id},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "antagonist_remove",
                          success: false,
                          error: :GUILD_ERR_NOT_RELATED
                        }}}
    end
  end

  describe "a member whose position grants can_relations" do
    test "requests an alliance, which is delivered to the target guild's master" do
      {diplomat, guild} = grant_diplomat_position("Eamon", "Edda")
      {target_master, _target_guild} = start_guild("Faris")
      register_online(target_master)

      assert {:noreply, state} =
               GuildHandler.handle_alliance_request(
                 %GuildAllianceRequest{target_char_id: target_master.id, target_name: ""},
                 state_for(diplomat)
               )

      asked = settle_request(state, state_for(target_master))
      assert asked.pending_alliance_request.from_guild_id == guild.guild_id
      assert asked.pending_alliance_request.requester_char_id == diplomat.id

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "alliance_request", success: true}}}
    end

    test "breaks an alliance and declares and removes an antagonist" do
      {diplomat, guild} = grant_diplomat_position("Garrick", "Gytha")
      {other_master, other_guild} = start_guild("Hakon")
      register_online(other_master)
      assert :ok = Relations.ally(guild.guild_id, other_guild.guild_id)
      state = state_for(diplomat)

      GuildHandler.handle_alliance_break_request(
        %GuildAllianceBreakRequest{guild_id: other_guild.guild_id},
        state
      )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "alliance_break", success: true}}}

      GuildHandler.handle_antagonist_request(
        %GuildAntagonistRequest{target_char_id: other_master.id, target_name: ""},
        state
      )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "antagonist", success: true}}}

      GuildHandler.handle_antagonist_remove_request(
        %GuildAntagonistRemoveRequest{guild_id: other_guild.guild_id},
        state
      )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "antagonist_remove", success: true}}}

      assert {:ok, %{relations: relations}} = GuildManager.get(guild.guild_id)
      assert relations == %{}
    end

    test "a diplomat cannot decline on behalf of the master" do
      {diplomat, _guild} = grant_diplomat_position("Ivar", "Idunn")
      {requester, guild} = start_guild("Ilse")
      register_online(requester)
      state = asked_by(state_for(diplomat), requester, guild)

      assert {:noreply, ^state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: guild.guild_id, accept: false},
                 state
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{success: false, error: :GUILD_ERR_NO_PERMISSION}}}
    end

    test "still cannot answer an alliance request, which only the master does" do
      {diplomat, _guild} = grant_diplomat_position("Ivar", "Idunn")
      {requester, requester_guild} = start_guild("Ilse")
      register_online(requester)

      reject(&Relations.ally/2)

      assert {:noreply, _state} =
               GuildHandler.handle_alliance_response(
                 %GuildAllianceResponse{guild_id: requester_guild.guild_id, accept: true},
                 asked_by(state_for(diplomat), requester, requester_guild)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "alliance_response",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}
    end
  end

  describe "handle_expel_request/2" do
    test "an EXPEL-holder removes the target and records an expulsion" do
      {master, guild} = start_guild("Umah")
      member = add_member(guild.guild_id, "Vlad")

      assert {:noreply, _state} =
               GuildHandler.handle_expel_request(
                 %GuildExpelRequest{target_char_id: member.id, reason: "afk"},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "expel", success: true, error: :GUILD_ERR_NONE}}}

      assert Repo.get(Character, member.id).guild_id == 0
      assert Repo.get_by(GuildExpulsion, guild_id: guild.guild_id, char_id: member.id)
    end

    test "a member without the EXPEL flag is rejected with NO_PERMISSION" do
      {_master, guild} = start_guild("Wren")
      newbie = add_member(guild.guild_id, "Xander")
      victim = add_member(guild.guild_id, "Yuki")

      assert {:noreply, _state} =
               GuildHandler.handle_expel_request(
                 %GuildExpelRequest{target_char_id: victim.id, reason: ""},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "expel",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}

      assert Repo.get(Character, victim.id).guild_id == guild.guild_id
    end

    test "targeting the master is rejected with CANNOT_TARGET_MASTER" do
      {master, _guild} = start_guild("Zeddy")

      assert {:noreply, _state} =
               GuildHandler.handle_expel_request(
                 %GuildExpelRequest{target_char_id: master.id, reason: ""},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "expel",
                          success: false,
                          error: :GUILD_ERR_CANNOT_TARGET_MASTER
                        }}}
    end
  end

  describe "handle_leave_request/2" do
    test "a member leaves and acks success" do
      {_master, guild} = start_guild("Abel")
      member = add_member(guild.guild_id, "Beah")

      assert {:noreply, _state} =
               GuildHandler.handle_leave_request(%GuildLeaveRequest{}, state_for(member))

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "leave", success: true, error: :GUILD_ERR_NONE}}}

      assert Repo.get(Character, member.id).guild_id == 0
    end

    test "the master leaving disbands the guild and clears every member's guild_id" do
      {master, guild} = start_guild("Cara")
      member = add_member(guild.guild_id, "Dorian")

      assert {:noreply, _state} =
               GuildHandler.handle_leave_request(%GuildLeaveRequest{}, state_for(master))

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "leave", success: true, error: :GUILD_ERR_NONE}}}

      assert {:error, :not_found} = GuildManager.get(guild.guild_id)
      assert Repo.get(Character, master.id).guild_id == 0
      assert Repo.get(Character, member.id).guild_id == 0
    end
  end

  describe "handle_position_edit_request/2" do
    test "the master edits a non-zero slot's flags" do
      {master, guild} = start_guild("Elsa")

      assert {:noreply, _state} =
               GuildHandler.handle_position_edit_request(
                 %GuildPositionEditRequest{
                   index: 5,
                   name: "Officer",
                   can_invite: true,
                   can_expel: true,
                   can_storage: true
                 },
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "position_edit",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.positions[5].can_invite
      assert live.positions[5].can_storage
    end

    test "an older client preserves can_storage by omitting it" do
      {master, guild} = start_guild("OlderClient")

      assert {:ok, _state} =
               GuildManager.edit_position(guild.guild_id, master.id, %{
                 index: 5,
                 name: "Storage Officer",
                 can_invite: false,
                 can_expel: false,
                 can_storage: true
               })

      assert {:noreply, _state} =
               GuildHandler.handle_position_edit_request(
                 %GuildPositionEditRequest{
                   index: 5,
                   name: "Officer",
                   can_invite: true,
                   can_expel: false
                 },
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "position_edit", success: true}}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.positions[5].can_storage
    end

    test "sets can_notice and can_relations, and a request that omits them preserves both" do
      {master, guild} = start_guild("Eirik")

      GuildHandler.handle_position_edit_request(
        %GuildPositionEditRequest{
          index: 5,
          name: "Envoy",
          can_invite: false,
          can_expel: false,
          can_notice: true,
          can_relations: true
        },
        state_for(master)
      )

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.positions[5].can_notice and live.positions[5].can_relations

      GuildHandler.handle_position_edit_request(
        %GuildPositionEditRequest{index: 5, name: "Herald", can_invite: false, can_expel: false},
        state_for(master)
      )

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert %{name: "Herald", can_notice: true, can_relations: true} = live.positions[5]
    end

    test "a non-master member is rejected with NO_PERMISSION" do
      {_master, guild} = start_guild("Finn")
      newbie = add_member(guild.guild_id, "Gwen")

      assert {:noreply, _state} =
               GuildHandler.handle_position_edit_request(
                 %GuildPositionEditRequest{
                   index: 5,
                   name: "Officer",
                   can_invite: true,
                   can_expel: false
                 },
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "position_edit",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}
    end
  end

  describe "handle_notice_edit_request/2" do
    test "the master edits the guild notice" do
      {master, guild} = start_guild("Nadia")

      assert {:noreply, _state} =
               GuildHandler.handle_notice_edit_request(
                 %GuildNoticeEditRequest{subject: "Raid tonight", body: "Meet at 8pm"},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "notice_edit",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.notice.subject == "Raid tonight"
      assert live.notice.body == "Meet at 8pm"
    end

    test "a non-master member is rejected with NO_PERMISSION" do
      {_master, guild} = start_guild("Oscar")
      newbie = add_member(guild.guild_id, "Petra")

      assert {:noreply, _state} =
               GuildHandler.handle_notice_edit_request(
                 %GuildNoticeEditRequest{subject: "Nope", body: "Denied"},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "notice_edit",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}
    end
  end

  describe "handle_skill_up_request/2" do
    defp grant_points(guild_id, points) do
      {1, nil} =
        from(g in GuildModel, where: g.id == ^guild_id)
        |> Repo.update_all(set: [skill_points: points])

      ClusterTestHelper.clear_all()
      {:ok, _} = GuildManager.ensure_started(guild_id)
      :ok
    end

    test "the master learns a guild skill and gets a success ack" do
      {master, guild} = start_guild("SkillMaster")
      :ok = grant_points(guild.guild_id, 1)

      assert {:noreply, _state} =
               GuildHandler.handle_skill_up_request(
                 %GuildSkillUpRequest{skill_id: 10_000},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "skill_up",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.learned_skills == %{10_000 => 1}
      assert live.skill_points == 0
    end

    test "a non-master member is rejected without mutation" do
      {_master, guild} = start_guild("SkillBoss")
      newbie = add_member(guild.guild_id, "SkillPeon")
      :ok = grant_points(guild.guild_id, 1)

      assert {:noreply, _state} =
               GuildHandler.handle_skill_up_request(
                 %GuildSkillUpRequest{skill_id: 10_000},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "skill_up",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.learned_skills == %{}
    end

    test "spending without points reports NO_SKILL_POINTS" do
      {master, guild} = start_guild("SkillBroke")

      assert {:noreply, _state} =
               GuildHandler.handle_skill_up_request(
                 %GuildSkillUpRequest{skill_id: 10_000},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "skill_up",
                          success: false,
                          error: :GUILD_ERR_NO_SKILL_POINTS
                        }}}

      {:ok, live} = GuildManager.get(guild.guild_id)
      assert live.learned_skills == %{}
    end
  end

  describe "handle_member_position_request/2" do
    test "the master assigns a member to a position slot" do
      {master, guild} = start_guild("Hugo")
      member = add_member(guild.guild_id, "Idah")

      assert {:noreply, _state} =
               GuildHandler.handle_member_position_request(
                 %GuildMemberPositionRequest{target_char_id: member.id, index: 5},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "member_position",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      assert Repo.get(Character, member.id).guild_position == 5
    end

    test "a non-master member is rejected with NO_PERMISSION" do
      {_master, guild} = start_guild("Jaey")
      newbie = add_member(guild.guild_id, "Kaii")
      other = add_member(guild.guild_id, "Lena")

      assert {:noreply, _state} =
               GuildHandler.handle_member_position_request(
                 %GuildMemberPositionRequest{target_char_id: other.id, index: 5},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "member_position",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}

      assert Repo.get(Character, other.id).guild_position == @newbie_position
    end
  end

  describe "handle_emblem_upload_request/2" do
    test "the master uploads a valid emblem, bumping emblem_id and persisting the blob" do
      {master, guild} = start_guild("Emil")
      DirectoryHelpers.receive_as(master.id)
      emblem = bmp(24, 24)

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_upload_request(
                 %GuildEmblemUploadRequest{data: emblem},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "emblem_upload",
                          success: true,
                          error: :GUILD_ERR_NONE
                        }}}

      assert_receive {:social, {:guild_emblem_changed, guild_id, 1}}
      assert guild_id == guild.guild_id

      persisted = Repo.get(GuildModel, guild.guild_id)
      assert persisted.emblem_id == 1
      assert persisted.emblem_data == emblem
    end

    test "a non-master upload is rejected with NO_PERMISSION and leaves the emblem unchanged" do
      {_master, guild} = start_guild("Fabio")
      newbie = add_member(guild.guild_id, "Gina")

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_upload_request(
                 %GuildEmblemUploadRequest{data: bmp(24, 24)},
                 state_for(newbie)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "emblem_upload",
                          success: false,
                          error: :GUILD_ERR_NO_PERMISSION
                        }}}

      persisted = Repo.get(GuildModel, guild.guild_id)
      assert persisted.emblem_id == 0
      assert is_nil(persisted.emblem_data)
    end

    test "an invalid emblem is rejected with INVALID_EMBLEM and leaves the emblem unchanged" do
      {master, guild} = start_guild("Hilda")

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_upload_request(
                 %GuildEmblemUploadRequest{data: bmp(32, 32)},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{
                          action: "emblem_upload",
                          success: false,
                          error: :GUILD_ERR_INVALID_EMBLEM
                        }}}

      persisted = Repo.get(GuildModel, guild.guild_id)
      assert persisted.emblem_id == 0
      assert is_nil(persisted.emblem_data)
    end
  end

  describe "handle_emblem_request/2" do
    test "returns the stored emblem blob for an existing guild" do
      {master, guild} = start_guild("Iris")
      emblem = bmp(24, 24)

      {:ok, emblem_id} = GuildManager.change_emblem(guild.guild_id, master.id, emblem)

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_request(
                 %GuildEmblemRequest{guild_id: guild.guild_id, emblem_id: emblem_id},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_emblem_data,
                        %GuildEmblemData{
                          guild_id: guild_id,
                          emblem_id: ^emblem_id,
                          data: ^emblem
                        }}}

      assert guild_id == guild.guild_id
    end

    test "a request for a nonexistent guild acks an error without crashing" do
      loner = insert(:starting_character, name: "Jonas")

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_request(
                 %GuildEmblemRequest{guild_id: 999_999, emblem_id: 0},
                 state_for(loner)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "emblem_request", success: false}}}
    end

    test "a guild without an emblem acks an error without crashing" do
      {master, guild} = start_guild("Klaus")

      assert {:noreply, _state} =
               GuildHandler.handle_emblem_request(
                 %GuildEmblemRequest{guild_id: guild.guild_id, emblem_id: 0},
                 state_for(master)
               )

      assert_received {:send, :gameplay,
                       {:guild_action_result,
                        %GuildActionResult{action: "emblem_request", success: false}}}
    end
  end

  describe "PacketHandler routing" do
    setup do
      base = %{game_state: %PlayerState{character_id: 1}}
      {:ok, base: base}
    end

    test "GuildCreateRequest dispatches to GuildHandler.handle_create_request/2", %{base: base} do
      expect(GuildHandler, :handle_create_request, fn %GuildCreateRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%GuildCreateRequest{name: "x"}, base)
    end

    test "GuildInviteRequest dispatches to GuildHandler.handle_invite_request/2", %{base: base} do
      expect(GuildHandler, :handle_invite_request, fn %GuildInviteRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildInviteRequest{target_char_id: 1, target_name: ""},
                 base
               )
    end

    test "GuildInviteResponse dispatches to GuildHandler.handle_invite_response/2", %{base: base} do
      expect(GuildHandler, :handle_invite_response, fn %GuildInviteResponse{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildInviteResponse{guild_id: 1, accept: true},
                 base
               )
    end

    test "GuildLeaveRequest dispatches to GuildHandler.handle_leave_request/2", %{base: base} do
      expect(GuildHandler, :handle_leave_request, fn %GuildLeaveRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} = PacketHandler.handle_message(%GuildLeaveRequest{}, base)
    end

    test "GuildExpelRequest dispatches to GuildHandler.handle_expel_request/2", %{base: base} do
      expect(GuildHandler, :handle_expel_request, fn %GuildExpelRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildExpelRequest{target_char_id: 2, reason: ""},
                 base
               )
    end

    test "GuildPositionEditRequest dispatches to GuildHandler.handle_position_edit_request/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_position_edit_request, fn %GuildPositionEditRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildPositionEditRequest{
                   index: 5,
                   name: "x",
                   can_invite: true,
                   can_expel: false
                 },
                 base
               )
    end

    test "GuildNoticeEditRequest dispatches to GuildHandler.handle_notice_edit_request/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_notice_edit_request, fn %GuildNoticeEditRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildNoticeEditRequest{subject: "s", body: "b"},
                 base
               )
    end

    test "GuildMemberPositionRequest dispatches to GuildHandler.handle_member_position_request/2",
         %{base: base} do
      expect(GuildHandler, :handle_member_position_request, fn %GuildMemberPositionRequest{},
                                                               ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildMemberPositionRequest{target_char_id: 2, index: 5},
                 base
               )
    end

    test "GuildEmblemUploadRequest dispatches to GuildHandler.handle_emblem_upload_request/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_emblem_upload_request, fn %GuildEmblemUploadRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%GuildEmblemUploadRequest{data: "BM"}, base)
    end

    test "GuildEmblemRequest dispatches to GuildHandler.handle_emblem_request/2", %{base: base} do
      expect(GuildHandler, :handle_emblem_request, fn %GuildEmblemRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildEmblemRequest{guild_id: 1, emblem_id: 0},
                 base
               )
    end

    test "GuildAllianceRequest dispatches to GuildHandler.handle_alliance_request/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_alliance_request, fn %GuildAllianceRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildAllianceRequest{target_char_id: 2, target_name: ""},
                 base
               )
    end

    test "GuildAllianceResponse dispatches to GuildHandler.handle_alliance_response/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_alliance_response, fn %GuildAllianceResponse{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildAllianceResponse{guild_id: 1, accept: true},
                 base
               )
    end

    test "GuildAllianceBreakRequest dispatches to GuildHandler.handle_alliance_break_request/2",
         %{base: base} do
      expect(GuildHandler, :handle_alliance_break_request, fn %GuildAllianceBreakRequest{},
                                                              ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%GuildAllianceBreakRequest{guild_id: 1}, base)
    end

    test "GuildAntagonistRequest dispatches to GuildHandler.handle_antagonist_request/2", %{
      base: base
    } do
      expect(GuildHandler, :handle_antagonist_request, fn %GuildAntagonistRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %GuildAntagonistRequest{target_char_id: 2, target_name: ""},
                 base
               )
    end

    test "GuildAntagonistRemoveRequest dispatches to GuildHandler.handle_antagonist_remove_request/2",
         %{base: base} do
      expect(GuildHandler, :handle_antagonist_remove_request, fn %GuildAntagonistRemoveRequest{},
                                                                 ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%GuildAntagonistRemoveRequest{guild_id: 1}, base)
    end
  end
end
