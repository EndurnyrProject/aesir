defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.MissionCreditTest do
  @moduledoc """
  Taekwon Mission kill credit: the count and completion rule, who a monster's
  final death credits, and how the holder stores, awards and tells a credited
  kill, in order.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import ExUnit.CaptureLog

  alias Aesir.Net.FameUpdate
  alias Aesir.Net.TaekwonMissionInfo
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.LootHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @taekwon 4046
  @star_gladiator 4047
  @poring 1002
  @lunatic 1063

  describe "the count" do
    test "a kill of another monster, or with no mission, is ignored" do
      no_draw = fn -> flunk("drew") end

      assert TaekwonMission.credit(%TaekwonMission{mob_id: @lunatic}, @poring, no_draw) ==
               :ignore

      assert TaekwonMission.credit(%TaekwonMission{count: 7}, @poring, no_draw) == :ignore
    end

    test "a kill below the hundredth counts without a draw" do
      assert TaekwonMission.credit(
               %TaekwonMission{mob_id: @poring, count: 5},
               @poring,
               fn -> flunk("drew") end
             ) == {:progress, %TaekwonMission{mob_id: @poring, count: 6}}
    end

    test "the count wraps from 255 to 0, where it no longer draws" do
      assert TaekwonMission.credit(%TaekwonMission{mob_id: @poring, count: 254}, @poring, fn ->
               0
             end) == {:progress, %TaekwonMission{mob_id: @poring, count: 255}}

      assert TaekwonMission.credit(
               %TaekwonMission{mob_id: @poring, count: 255},
               @poring,
               fn -> flunk("drew") end
             ) == {:progress, %TaekwonMission{mob_id: @poring, count: 0}}
    end
  end

  describe "the final death" do
    setup do
      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
      stub(Coordinator, :mob_died, fn _map, _instance_id, _killer -> :ok end)
      :ok
    end

    test "a drop-suppressed final kill credits only its owner" do
      party_id = System.unique_integer([:positive])
      owner_id = System.unique_integer([:positive]) + 1_000_000
      member_id = owner_id + 1
      register_party_member(owner_id, party_id)
      register_party_member(member_id, party_id)
      stub(PartyManager, :get, fn ^party_id -> {:ok, party(party_id, [owner_id, member_id])} end)

      summon =
        build(:mob_state, instance_id: owner_id)
        |> MobState.configure_summon(owner_player_id: owner_id)

      :ok = UnitRegistry.register_unit(:mob, summon.instance_id, MobState, summon, nil)
      listen(owner_id)
      listen(member_id)

      # The member is the top damage dealer; the owner's summon lands the final blow.
      victim = build(:mob_state, no_drops: true, no_exp: true)
      {:noreply, victim} = CombatHandler.handle_apply_damage(90, {:player, member_id}, victim)
      {:noreply, dead} = CombatHandler.handle_apply_damage(10, {:mob, summon.instance_id}, victim)

      assert dead.is_dead
      assert_receive {^owner_id, {:loot, {:mission_kill, @poring}}}
      assert_receive {^member_id, {:loot, {:quest_kill, %{mob_id: @poring}}}}
      refute_received {^member_id, {:loot, {:mission_kill, _mob_id}}}
      refute_received {_char_id, {:loot, {:mob_killed, _payload}}}
    end
  end

  describe "the holder's settlement" do
    test "a counted kill stores only the count and tells nothing" do
      reject(&TaekwonBoard.invalidate/0)
      reject(&Store.complete_mission/3)
      player = holder(@taekwon, %TaekwonMission{mob_id: @poring, count: 5})
      character_id = player.character_id
      expect(Store, :persist_mission_count, fn ^character_id, 6 -> :ok end)

      done = kill(player)

      assert done.taekwon_mission == %TaekwonMission{mob_id: @poring, count: 6}
      assert {:ok, {_module, %{taekwon_mission: %{count: 6}}, _pid}} = registered(player)
      assert packets() == []
    end

    test "no replacement preserves progress without fame" do
      player = holder(@taekwon, %TaekwonMission{mob_id: @poring, count: 99}, fame: 41)
      character_id = player.character_id
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> 0 end)
      expect(Store, :persist_mission_count, fn ^character_id, 100 -> :ok end)

      kept = kill(player)

      assert kept.taekwon_mission == %TaekwonMission{mob_id: @poring, count: 100}
      assert kept.fame == 41
      assert packets() == []

      # The next kill draws again, and a monster now completes the Mission. Each
      # store and the board refresh are expected once, so neither ran above.
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)
      expect(Store, :complete_mission, fn ^character_id, %{mob_id: @lunatic}, 42 -> :ok end)
      expect(TaekwonBoard, :invalidate, fn -> :ok end)

      assert kill(kept).taekwon_mission == %TaekwonMission{mob_id: @lunatic, count: 0}
    end

    test "a completion stores target, count and fame in one write, then tells fame before the target" do
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)

      for {fame, total} <- [{41, 42}, {1_000_000_000, 1_000_000_000}] do
        player = holder(@taekwon, %TaekwonMission{mob_id: @poring, count: 99}, fame: fame)
        character_id = player.character_id

        expect(Store, :complete_mission, fn ^character_id, mission, ^total ->
          assert mission == %TaekwonMission{mob_id: @lunatic, count: 0}
          assert packets() == []
          :ok
        end)

        expect(TaekwonBoard, :invalidate, fn -> :ok end)

        done = kill(player)

        assert done.fame == total
        assert done.pending_fame_awards == []
        assert done.taekwon_mission == %TaekwonMission{mob_id: @lunatic, count: 0}

        assert [
                 %FameUpdate{category: :RANKING_TAEKWON, awarded_points: 1, total_fame: ^total},
                 %TaekwonMissionInfo{mob_id: @lunatic, count: 0}
               ] = packets()
      end
    end

    test "a completion also stores and tells an award still waiting to be stored" do
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)
      waiting = %{category: :taekwon, awarded_points: 3, total_fame: 44}

      player =
        holder(@taekwon, %TaekwonMission{mob_id: @poring, count: 99},
          fame: 44,
          pending_fame_awards: [waiting]
        )

      character_id = player.character_id
      expect(Store, :complete_mission, fn ^character_id, _mission, 45 -> :ok end)
      expect(TaekwonBoard, :invalidate, fn -> :ok end)

      assert kill(player).pending_fame_awards == []

      assert [
               %FameUpdate{awarded_points: 3, total_fame: 44},
               %FameUpdate{awarded_points: 1, total_fame: 45},
               %TaekwonMissionInfo{mob_id: @lunatic}
             ] = packets()
    end

    test "a job no board ranks completes without fame" do
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)
      reject(&TaekwonBoard.invalidate/0)
      player = holder(@star_gladiator, %TaekwonMission{mob_id: @poring, count: 99}, fame: 9)
      character_id = player.character_id
      expect(Store, :complete_mission, fn ^character_id, %{mob_id: @lunatic}, nil -> :ok end)

      done = kill(player)

      assert done.fame == 9
      assert done.taekwon_mission == %TaekwonMission{mob_id: @lunatic, count: 0}
      assert [%TaekwonMissionInfo{mob_id: @lunatic, count: 0}] = packets()
    end

    test "a failed store keeps the mission and fame and tells nothing" do
      stub(SummonGroups, :pick_mission, fn {:replacement, 50} -> @lunatic end)
      stub(Store, :persist_mission_count, fn _id, _count -> {:error, :unavailable} end)
      stub(Store, :complete_mission, fn _id, _mission, _total -> {:error, :unavailable} end)
      reject(&TaekwonBoard.invalidate/0)

      for count <- [5, 99] do
        player = holder(@taekwon, %TaekwonMission{mob_id: @poring, count: count}, fame: 41)

        capture_log(fn -> assert kill(player) == player end)
        assert {:ok, {_module, ^player, _pid}} = registered(player)
        assert packets() == []
      end
    end
  end

  defp kill(player) do
    session = build(:session_state, game_state: player)
    {:noreply, done} = LootHandler.info({:mission_kill, @poring}, session)
    done.game_state
  end

  defp holder(job_id, mission, attrs \\ []) do
    player =
      build(
        :player_state,
        Keyword.merge(
          [
            taekwon_mission: mission,
            stats: %{progression: %{base_level: 50, job_level: 10, job_id: job_id}}
          ],
          attrs
        )
      )

    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    player
  end

  defp registered(player), do: UnitRegistry.get_unit(:player, player.character_id)

  # The Mission and fame packets the holder received, in order.
  defp packets do
    receive do
      {:send, _channel, {_tag, %kind{} = packet}} when kind in [FameUpdate, TaekwonMissionInfo] ->
        [packet | packets()]

      {:send, _channel, _other} ->
        packets()
    after
      0 -> []
    end
  end

  defp register_party_member(character_id, party_id) do
    player = build(:player_state, character_id: character_id, party_id: party_id, x: 100, y: 100)
    :ok = UnitRegistry.register_unit(:player, character_id, PlayerState, player, self())
  end

  defp party(party_id, character_ids) do
    %PartyState{
      party_id: party_id,
      name: "Party",
      leader_char_id: hd(character_ids),
      exp_share: false,
      item_pickup_share: false,
      members: Map.new(character_ids, &{&1, Member.new(&1, "Member#{&1}", 1, true, "prontera")})
    }
  end

  # Forwards what a player's session would receive, tagged with the player.
  defp listen(character_id) do
    test = self()

    spawn_link(fn ->
      DirectoryHelpers.receive_as(character_id)
      send(test, {:listening, character_id})
      forward(test, character_id)
    end)

    assert_receive {:listening, ^character_id}
  end

  defp forward(test, character_id) do
    receive do
      message ->
        send(test, {character_id, message})
        forward(test, character_id)
    end
  end
end
