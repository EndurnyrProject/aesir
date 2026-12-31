defmodule Aesir.ZoneServer.Unit.Player.Handlers.PartyHandlerTest do
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory, only: [insert: 2]

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyCreateRequest
  alias Aesir.Net.PartyInfo
  alias Aesir.Net.PartyInviteNotify
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.Net.PartyInviteResponse
  alias Aesir.Net.PartyKickRequest
  alias Aesir.Net.PartyLeaderRequest
  alias Aesir.Net.PartyLeaveRequest
  alias Aesir.Net.PartyOptionsRequest
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    on_exit(&ClusterTestHelper.clear_all/0)
    :ok
  end

  @nv_basic_id 1

  defp insert_party_character(name),
    do: insert(:starting_character, name: name, learned_skills: %{@nv_basic_id => 9})

  defp start_party(leader_name) do
    leader = insert_party_character(leader_name)
    {:ok, party_state} = PartyManager.create("Party-#{leader_name}", leader)
    {leader, party_state}
  end

  defp state_for(%Character{} = character) do
    %SessionState{
      connection_pid: self(),
      game_state: PlayerState.new(character)
    }
  end

  defp invited_to(state, party_id, inviter_char_id) do
    invite = %{party_id: party_id, inviter_char_id: inviter_char_id, owner: self()}
    %{state | pending_party_invite: invite}
  end

  defp register_online(%Character{} = character, pid \\ self()) do
    DirectoryHelpers.register_player(PlayerState.new(character), pid)
  end

  defp send_invite(leader_state, target_char_id) do
    request = %PartyInviteRequest{target_char_id: target_char_id, target_name: ""}
    {:noreply, state} = PartyHandler.handle_invite_request(request, leader_state)
    state
  end

  # The test process stands for both sessions: the target's takes the invite
  # request it received, and `answer/1` gives the inviter's what it replied.
  defp take_invite(target_state) do
    assert_received {:social, {:request, :party_invite, _invite, _reply_to} = request}
    {:noreply, target_state} = SocialHandler.info(request, target_state)
    target_state
  end

  defp answer(leader_state) do
    assert_received {:social, {:answered, _ref, _result} = answer}
    {:noreply, leader_state} = SocialHandler.info(answer, leader_state)
    leader_state
  end

  @tag :capture_log
  test "a party that may run on a node that does not answer is neither rebuilt nor left" do
    {leader, party} = start_party("Unanswered")
    ClusterTestHelper.clear_all()
    stub(Entry, :find, fn {:party, _id} -> :unconfirmed end)
    state = state_for(Repo.get(Character, leader.id))

    assert PartyManager.ensure_started(party.party_id) == {:error, :unconfirmed}
    assert SocialHandler.restore_party(state) == state
    assert PartyManager.get(party.party_id) == {:error, :not_found}
  end

  describe "handle_create_request/2" do
    test "a valid name creates a party and acks success" do
      leader = insert_party_character("Alice")

      assert {:noreply, _state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "Vanguard"},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "create", success: true, error: :NONE}}}

      assert Repo.get(Character, leader.id).party_id > 0
    end

    test "a valid name attaches the requester's own session to the new party" do
      leader = insert_party_character("Alice2")
      state = state_for(leader)

      stats = %{
        state.game_state.stats
        | progression: %{state.game_state.stats.progression | job_id: 12, base_level: 33},
          current_state: %{state.game_state.stats.current_state | hp: 333, sp: 222, ap: 11},
          derived_stats: %{
            state.game_state.stats.derived_stats
            | max_hp: 999,
              max_sp: 777,
              max_ap: 55
          }
      }

      state = %{state | game_state: %{state.game_state | map_name: "payon", stats: stats}}

      assert {:noreply, new_state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "Vanguard2"},
                 state
               )

      party_id = Repo.get(Character, leader.id).party_id
      assert new_state.game_state.party_id == party_id

      assert_receive {:send, :gameplay,
                      {:party_info, %PartyInfo{party_id: ^party_id, members: members}}}

      wire_member = Enum.find(members, &(&1.char_id == leader.id))
      assert wire_member.job_id == 12
      assert wire_member.base_level == 33
      assert wire_member.hp == 333
      assert wire_member.max_hp == 999
      assert wire_member.sp == 222
      assert wire_member.max_sp == 777
      assert wire_member.ap == 11
      assert wire_member.max_ap == 55
      assert wire_member.online
      assert wire_member.map == "payon"

      assert_receive {:send, :gameplay,
                      {:party_action_result, %PartyActionResult{action: "create", success: true}}}

      assert {:ok, live} = PartyManager.get(party_id)
      assert Map.fetch!(live.members, leader.id).max_hp == 999

      DirectoryHelpers.receive_as(leader.id)
      PartyManager.deliver(party_id, :probe)
      assert_receive :probe
    end

    test "a duplicate name acks NAME_TAKEN" do
      {_leader, _party} = start_party("Bobby")
      other = insert_party_character("Carol")

      assert {:noreply, _state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "Party-Bobby"},
                 state_for(other)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "create", success: false, error: :NAME_TAKEN}}}
    end

    test "already being in a party acks ALREADY_IN_PARTY" do
      {leader, _party} = start_party("Dave")

      assert {:noreply, _state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "SecondParty"},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "create",
                          success: false,
                          error: :ALREADY_IN_PARTY
                        }}}
    end
  end

  describe "handle_create_request/2 Basic Skill gate" do
    test "a requester with NV_BASIC below level 7 acks BASIC_SKILL_REQUIRED" do
      low_skill =
        insert(:starting_character, name: "TooGreen", learned_skills: %{@nv_basic_id => 6})

      assert {:noreply, _state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "TooGreenParty"},
                 state_for(low_skill)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "create",
                          success: false,
                          error: :BASIC_SKILL_REQUIRED
                        }}}

      assert Repo.get(Character, low_skill.id).party_id == 0
    end

    test "a requester with NV_BASIC at level 7 creates a party and acks success" do
      trained =
        insert(:starting_character, name: "JustEnough", learned_skills: %{@nv_basic_id => 7})

      assert {:noreply, _state} =
               PartyHandler.handle_create_request(
                 %PartyCreateRequest{name: "JustEnoughParty"},
                 state_for(trained)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "create", success: true, error: :NONE}}}
    end
  end

  describe "handle_invite_request/2" do
    test "a non-leader acks NOT_LEADER and sends no notify" do
      {_leader, party} = start_party("Erin")
      member = insert_party_character("Frank")
      {:ok, _joined} = PartyManager.add_member(party.party_id, member)

      assert {:noreply, _state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: 999_999, target_name: ""},
                 state_for(member)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite", success: false, error: :NOT_LEADER}}}

      refute_received {:send, :gameplay, {:party_invite_notify, _}}
    end

    test "a requester with no party acks NOT_LEADER" do
      loner = insert_party_character("Gina")

      assert {:noreply, _state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: 1, target_name: ""},
                 state_for(loner)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite", success: false, error: :NOT_LEADER}}}
    end

    test "an offline target acks TARGET_OFFLINE" do
      {leader, _party} = start_party("Heidi")
      target = insert_party_character("Ivan")

      assert {:noreply, _state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: target.id, target_name: ""},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite",
                          success: false,
                          error: :TARGET_OFFLINE
                        }}}
    end

    test "a target already in a party acks ALREADY_IN_PARTY" do
      {leader, _party} = start_party("Judy")
      {target, _other_party} = start_party("Karl")
      register_online(target)

      assert {:noreply, _state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: target.id, target_name: ""},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite",
                          success: false,
                          error: :ALREADY_IN_PARTY
                        }}}
    end

    test "a full party acks PARTY_FULL and sends no notify" do
      {leader, party} = start_party("Liam")

      filled =
        Enum.reduce(2..Config.max_party(), party, fn n, acc ->
          joiner = insert_party_character("Liam#{n}")
          {:ok, joined_state} = PartyManager.add_member(acc.party_id, joiner)
          joined_state
        end)

      assert PartyState.full?(filled)

      overflow_target = insert_party_character("Overflow")
      register_online(overflow_target)

      assert {:noreply, _state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: overflow_target.id, target_name: ""},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite", success: false, error: :PARTY_FULL}}}

      refute_received {:send, :gameplay, {:party_invite_notify, _}}
    end

    test "a valid invite by target_char_id resolves the target, delivers, and acks success" do
      {leader, party} = start_party("Nora")
      target = insert_party_character("Otto")
      register_online(target)

      state = send_invite(state_for(leader), target.id)
      refute_received {:send, :gameplay, {:party_action_result, _}}

      invited = take_invite(state_for(target))
      assert invited.pending_party_invite.party_id == party.party_id
      assert invited.pending_party_invite.inviter_char_id == leader.id
      answer(state)

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite", success: true, error: :NONE}}}
    end

    test "a valid invite resolves the target by name" do
      {leader, _party} = start_party("Petra")
      target = insert_party_character("Quinn")
      register_online(target)

      assert {:noreply, state} =
               PartyHandler.handle_invite_request(
                 %PartyInviteRequest{target_char_id: 0, target_name: "Quinn"},
                 state_for(leader)
               )

      take_invite(state_for(target))
      answer(state)

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite", success: true, error: :NONE}}}
    end

    test "the notify carries the party snapshot and the inviter" do
      {leader, party} = start_party("Ursa")
      target = insert_party_character("Vito")
      register_online(target)

      send_invite(state_for(leader), target.id)
      take_invite(state_for(target))

      leader_id = leader.id
      party_id = party.party_id

      assert_received {:send, :gameplay,
                       {:party_invite_notify,
                        %PartyInviteNotify{
                          inviter_char_id: ^leader_id,
                          party: %PartyInfo{
                            party_id: ^party_id,
                            leader_char_id: ^leader_id,
                            members: [%{char_id: ^leader_id}]
                          }
                        }}}
    end
  end

  describe "an invite the target cannot take" do
    setup do
      {leader, _party} = start_party("Ulric")
      target = insert_party_character("Vesna")
      register_online(target)
      %{leader: leader, target: target}
    end

    defp invite(leader, target, target_state) do
      state = send_invite(state_for(leader), target.id)
      assert take_invite(target_state) == target_state
      answer(state)
    end

    test "is refused while an earlier one waits for an answer", context do
      invite(context.leader, context.target, invited_to(state_for(context.target), 42, 1))

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite",
                          success: false,
                          error: :ALREADY_IN_PARTY,
                          target_name: "Vesna"
                        }}}
    end

    test "is refused for a player who joined a party since the inviter looked", context do
      target_state = state_for(context.target)
      joined = put_in(target_state.game_state.party_id, 42)
      invite(context.leader, context.target, joined)

      refute_received {:send, :gameplay, {:party_invite_notify, _}}

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{success: false, error: :ALREADY_IN_PARTY}}}
    end

    test "is declined for a player whose client is gone", context do
      invite(context.leader, context.target, %{state_for(context.target) | lingering: make_ref()})

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite",
                          success: false,
                          error: :INVITE_DECLINED,
                          target_name: "Vesna"
                        }}}
    end
  end

  describe "invites on their way to other sessions" do
    setup do
      {leader, party} = start_party("Wanda")
      target = insert_party_character("Xaver")
      register_online(target)
      %{leader: state_for(leader), party: party, target: target}
    end

    defp assert_invite_ack(name, success, error) do
      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite",
                          target_name: ^name,
                          success: ^success,
                          error: ^error
                        }}}
    end

    test "two inviters of one player each hear their own outcome", context do
      {rival, _party} = start_party("Yorick")

      leader = send_invite(context.leader, context.target.id)
      rival = send_invite(state_for(rival), context.target.id)
      invited = context.target |> state_for() |> take_invite() |> take_invite()
      assert invited.pending_party_invite.party_id == context.party.party_id

      assert_received {:social, {:answered, _ref, :ok} = taken}
      assert_received {:social, {:answered, _ref, {:error, :invite_pending}} = refused}

      {:noreply, _rival} = SocialHandler.info(refused, rival)
      assert_invite_ack("Xaver", false, :ALREADY_IN_PARTY)
      {:noreply, _leader} = SocialHandler.info(taken, leader)
      assert_invite_ack("Xaver", true, :NONE)
      refute_received {:send, :gameplay, {:party_action_result, _}}
    end

    test "one inviter's answers are matched to the player each came from", context do
      other = insert_party_character("Zelda")
      register_online(other)

      leader = context.leader |> send_invite(context.target.id) |> send_invite(other.id)
      assert_received {:social, {:request, :party_invite, _, {_, first}}}
      assert_received {:social, {:request, :party_invite, _, {_, second}}}

      {:noreply, leader} = SocialHandler.info({:answered, second, :ok}, leader)
      assert_invite_ack("Zelda", true, :NONE)

      {:noreply, leader} =
        SocialHandler.info({:answered, first, {:error, :invite_declined}}, leader)

      assert_invite_ack("Xaver", false, :INVITE_DECLINED)
      assert leader.social_requests == %{}
    end

    test "an unanswered invite is given up as offline, and a late answer changes nothing",
         context do
      leader = send_invite(context.leader, context.target.id)
      assert [{ref, %{timer: timer}}] = Map.to_list(leader.social_requests)
      assert SessionTimers.read(timer) in 1..5_000

      {:noreply, leader} = SocialHandler.info({:unanswered, ref}, leader)
      assert_invite_ack("Xaver", false, :TARGET_OFFLINE)

      take_invite(state_for(context.target))
      assert answer(leader) == leader
      refute_received {:send, :gameplay, {:party_action_result, _}}
      refute_received {:social, {:request, _, _, _}}
    end

    test "an answer is taken once, and stops the wait", context do
      leader = send_invite(context.leader, context.target.id)
      assert [{ref, %{timer: timer}}] = Map.to_list(leader.social_requests)
      take_invite(state_for(context.target))
      leader = answer(leader)
      assert_invite_ack("Xaver", true, :NONE)
      refute SessionTimers.read(timer)

      assert {:noreply, ^leader} = SocialHandler.info({:answered, ref, :ok}, leader)
      assert {:noreply, ^leader} = SocialHandler.info({:unanswered, ref}, leader)
      refute_received {:send, :gameplay, {:party_action_result, _}}
    end
  end

  describe "handle_invite_response/2" do
    test "accept with a live pending invite calls add_member and acks success" do
      {_leader, party} = start_party("Randy")
      invitee = insert_party_character("Sybil")

      pending = %{
        pending_party_invite: %{
          party_id: party.party_id,
          inviter_char_id: 1,
          owner: self()
        }
      }

      state = Map.merge(state_for(invitee), pending)

      assert {:noreply, new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: true},
                 state
               )

      assert new_state.pending_party_invite == nil

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite_response",
                          success: true,
                          error: :NONE
                        }}}

      assert Repo.get(Character, invitee.id).party_id == party.party_id
    end

    test "accept attaches the invitee's own session to the joined party" do
      {_leader, party} = start_party("Randy2")
      invitee = insert_party_character("Sybil2")

      pending = %{
        pending_party_invite: %{
          party_id: party.party_id,
          inviter_char_id: 1,
          owner: self()
        }
      }

      state = Map.merge(state_for(invitee), pending)

      assert {:noreply, new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: true},
                 state
               )

      assert new_state.game_state.party_id == party.party_id

      assert_received {:send, :gameplay,
                       {:party_info, %PartyInfo{party_id: party_id, members: members}}}

      assert party_id == party.party_id

      wire_member = Enum.find(members, &(&1.char_id == invitee.id))
      assert wire_member.job_id == new_state.game_state.stats.progression.job_id
      assert wire_member.base_level == new_state.game_state.stats.progression.base_level
      assert wire_member.hp == new_state.game_state.stats.current_state.hp
      assert wire_member.max_hp == new_state.game_state.stats.derived_stats.max_hp
      assert wire_member.sp == new_state.game_state.stats.current_state.sp
      assert wire_member.max_sp == new_state.game_state.stats.derived_stats.max_sp
      assert wire_member.ap == new_state.game_state.stats.current_state.ap
      assert wire_member.max_ap == new_state.game_state.stats.derived_stats.max_ap
      assert wire_member.online
      assert wire_member.map == new_state.game_state.map_name

      DirectoryHelpers.receive_as(invitee.id)
      PartyManager.deliver(party.party_id, :probe)
      assert_receive :probe
    end

    test "accepting tells the inviter who joined" do
      {inviter, party} = start_party("Sigrid")
      register_online(inviter)
      invitee = insert_party_character("Stellan")

      assert {:noreply, _state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: true},
                 invited_to(state_for(invitee), party.party_id, inviter.id)
               )

      assert_received {:"$gen_cast",
                       {:send_packet,
                        %PartyActionResult{
                          action: "invite_result",
                          success: true,
                          error: :NONE,
                          target_name: "Stellan"
                        }}}
    end

    test "an answer for another party drops the pending invite" do
      invitee = insert_party_character("Trent")
      state = invited_to(state_for(invitee), 42, 1)

      assert {:noreply, new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: 43, accept: true},
                 state
               )

      assert new_state.pending_party_invite == nil

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite_response", success: false}}}
    end

    test "accepting after creating a party drops the invite and tells the inviter nothing" do
      {inviter, party} = start_party("Tilda")
      {invitee, own_party} = start_party("Tobias")
      register_online(inviter)
      invitee = Repo.get(Character, invitee.id)

      assert {:noreply, new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: true},
                 invited_to(state_for(invitee), party.party_id, inviter.id)
               )

      assert new_state.pending_party_invite == nil
      assert Repo.get(Character, invitee.id).party_id == own_party.party_id
      refute_received {:"$gen_cast", {:send_packet, _}}
    end

    test "accepting an invite to a party that filled up tells the inviter" do
      {inviter, party} = start_party("Tamsin")
      register_online(inviter)

      stub(PartyManager, :add_member, fn _party_id, _character, _owner ->
        {:error, :party_full}
      end)

      assert {:noreply, %{pending_party_invite: nil}} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: true},
                 invited_to(state_for(insert_party_character("Teo")), party.party_id, inviter.id)
               )

      assert_received {:"$gen_cast",
                       {:send_packet,
                        %PartyActionResult{
                          action: "invite_result",
                          success: false,
                          error: :PARTY_FULL,
                          target_name: "Teo"
                        }}}
    end

    test "accept with no pending invite acks a failure without crashing" do
      invitee = insert_party_character("Ursula")

      assert {:noreply, _new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: 42, accept: true},
                 state_for(invitee)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "invite_response", success: false}}}
    end

    test "decline clears the pending invite and acks success without joining" do
      {_leader, party} = start_party("Victor")
      invitee = insert_party_character("Wendy")

      pending = %{
        pending_party_invite: %{
          party_id: party.party_id,
          inviter_char_id: 1,
          owner: self()
        }
      }

      state = Map.merge(state_for(invitee), pending)

      assert {:noreply, new_state} =
               PartyHandler.handle_invite_response(
                 %PartyInviteResponse{party_id: party.party_id, accept: false},
                 state
               )

      assert new_state.pending_party_invite == nil
      assert Repo.get(Character, invitee.id).party_id == 0

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{
                          action: "invite_response",
                          success: true,
                          error: :NONE
                        }}}
    end
  end

  describe "handle_kick_request/2" do
    test "the leader kicks a member and acks success" do
      {leader, party} = start_party("Xena")
      member = insert_party_character("Yusuf")
      {:ok, _joined} = PartyManager.add_member(party.party_id, member)

      assert {:noreply, _state} =
               PartyHandler.handle_kick_request(
                 %PartyKickRequest{target_char_id: member.id},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "kick", success: true, error: :NONE}}}

      assert Repo.get(Character, member.id).party_id == 0
    end

    test "a non-leader is rejected with NOT_LEADER" do
      {_leader, party} = start_party("Zane")
      member = insert_party_character("Abel")
      {:ok, _joined} = PartyManager.add_member(party.party_id, member)

      assert {:noreply, _state} =
               PartyHandler.handle_kick_request(
                 %PartyKickRequest{target_char_id: member.id},
                 state_for(member)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "kick", success: false, error: :NOT_LEADER}}}
    end
  end

  describe "handle_leader_request/2" do
    test "the leader transfers leadership to an online, same-map member" do
      {leader, party} = start_party("Beth")
      target = insert_party_character("Cleo")
      {:ok, _joined} = PartyManager.add_member(party.party_id, target)

      assert {:noreply, _state} =
               PartyHandler.handle_leader_request(
                 %PartyLeaderRequest{target_char_id: target.id},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "leader", success: true, error: :NONE}}}

      assert Repo.get(Aesir.Commons.Models.Party, party.party_id).leader_char_id == target.id
    end
  end

  describe "handle_options_request/2" do
    test "the leader enables even-share and item pickup share" do
      {leader, party} = start_party("Dagny")

      assert {:noreply, _state} =
               PartyHandler.handle_options_request(
                 %PartyOptionsRequest{exp_share: true, item_pickup_share: true},
                 state_for(leader)
               )

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "options", success: true, error: :NONE}}}

      persisted = Repo.get(Aesir.Commons.Models.Party, party.party_id)
      assert persisted.exp_share == true
      assert persisted.item_pickup_share == true
    end
  end

  describe "handle_leave_request/2" do
    test "a non-leader member leaves and acks success" do
      {_leader, party} = start_party("Elke")
      member = insert_party_character("Felix")
      {:ok, _joined} = PartyManager.add_member(party.party_id, member)

      assert {:noreply, _state} =
               PartyHandler.handle_leave_request(%PartyLeaveRequest{}, state_for(member))

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "leave", success: true, error: :NONE}}}

      assert Repo.get(Character, member.id).party_id == 0
    end

    test "the leader leaving disbands the party" do
      {leader, party} = start_party("Greta")

      assert {:noreply, _state} =
               PartyHandler.handle_leave_request(%PartyLeaveRequest{}, state_for(leader))

      assert_received {:send, :gameplay,
                       {:party_action_result,
                        %PartyActionResult{action: "leave", success: true, error: :NONE}}}

      assert {:error, :not_found} = PartyManager.get(party.party_id)
    end
  end

  describe "PacketHandler routing" do
    setup do
      base = %{game_state: %PlayerState{character_id: 1}}
      {:ok, base: base}
    end

    test "PartyCreateRequest dispatches to PartyHandler.handle_create_request/2", %{base: base} do
      expect(PartyHandler, :handle_create_request, fn %PartyCreateRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%PartyCreateRequest{name: "x"}, base)
    end

    test "PartyInviteRequest dispatches to PartyHandler.handle_invite_request/2", %{base: base} do
      expect(PartyHandler, :handle_invite_request, fn %PartyInviteRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %PartyInviteRequest{target_char_id: 1, target_name: ""},
                 base
               )
    end

    test "PartyInviteResponse dispatches to PartyHandler.handle_invite_response/2", %{base: base} do
      expect(PartyHandler, :handle_invite_response, fn %PartyInviteResponse{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(
                 %PartyInviteResponse{party_id: 1, accept: true},
                 base
               )
    end

    test "PartyLeaveRequest dispatches to PartyHandler.handle_leave_request/2", %{base: base} do
      expect(PartyHandler, :handle_leave_request, fn %PartyLeaveRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} = PacketHandler.handle_message(%PartyLeaveRequest{}, base)
    end

    test "PartyKickRequest dispatches to PartyHandler.handle_kick_request/2", %{base: base} do
      expect(PartyHandler, :handle_kick_request, fn %PartyKickRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%PartyKickRequest{target_char_id: 2}, base)
    end

    test "PartyOptionsRequest dispatches to PartyHandler.handle_options_request/2", %{base: base} do
      expect(PartyHandler, :handle_options_request, fn %PartyOptionsRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%PartyOptionsRequest{exp_share: true}, base)
    end

    test "PartyLeaderRequest dispatches to PartyHandler.handle_leader_request/2", %{base: base} do
      expect(PartyHandler, :handle_leader_request, fn %PartyLeaderRequest{}, ^base ->
        {:noreply, base}
      end)

      assert {:noreply, ^base} =
               PacketHandler.handle_message(%PartyLeaderRequest{target_char_id: 2}, base)
    end
  end
end
