defmodule Aesir.ZoneServer.Party.ManagerTest do
  # Horde owners perform database writes outside the test's caller tree.
  use Aesir.DataCase, async: false

  import Aesir.Factory

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.Party
  alias Aesir.Repo
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Factory, as: ZoneFactory
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State

  setup do
    on_exit(&ClusterTestHelper.clear_all/0)
    :ok
  end

  defp start_party(leader_name) do
    leader = insert(:character, name: leader_name)
    {:ok, state} = Manager.create("Party-#{leader_name}", leader)
    {leader, state}
  end

  describe "create/2" do
    test "maps the leader's persisted job and resources into the member snapshot" do
      leader =
        insert(:character,
          name: "CreateStats",
          class: 7,
          hp: 500,
          max_hp: 1_000,
          sp: 60,
          max_sp: 120,
          ap: 0,
          max_ap: 0
        )

      assert {:ok, state} = Manager.create("CreateSnapshot", leader)

      member = Map.fetch!(state.members, leader.id)
      assert member.job_id == 7
      assert member.hp == 500
      assert member.max_hp == 1_000
      assert member.sp == 60
      assert member.max_sp == 120
      assert member.ap == 0
      assert member.max_ap == 0
    end

    test "persists a parties row, sets the leader's party_id, and starts a running entry" do
      leader = insert(:character, name: "Alice")

      assert {:ok, %State{} = state} = Manager.create("Vanguard", leader)
      assert state.name == "Vanguard"
      assert state.leader_char_id == leader.id
      assert state.exp_share == false
      member = Map.fetch!(state.members, leader.id)
      assert member.online == true
      assert member.base_level == leader.base_level

      assert Repo.get_by(Party, name: "Vanguard")
      assert Repo.get(Character, leader.id).party_id == state.party_id

      assert {:ok, ^state} = Manager.get(state.party_id)
    end

    test "duplicate name returns {:error, :name_taken} and performs no partial writes" do
      leader1 = insert(:character, name: "Bobby")
      leader2 = insert(:character, name: "Carol")

      assert {:ok, _state} = Manager.create("Sameteam", leader1)
      assert {:error, :name_taken} = Manager.create("Sameteam", leader2)

      reloaded_leader2 = Repo.get(Character, leader2.id)
      assert reloaded_leader2.party_id == 0

      assert Repo.aggregate(
               Ecto.Query.from(p in Party, where: p.name == "Sameteam"),
               :count
             ) == 1
    end
  end

  describe "ensure_started/1" do
    test "rebuilds an offline member with the persisted character snapshot" do
      leader =
        insert(:character,
          name: "Snapshot",
          class: 42,
          base_level: 73,
          hp: 1_234,
          max_hp: 4_321,
          sp: 234,
          max_sp: 432,
          ap: 12,
          max_ap: 34,
          last_map: "geffen"
        )

      {:ok, created} = Manager.create("PersistedSnapshot", leader)

      ClusterTestHelper.clear_all()

      assert {:ok, rebuilt} = Manager.ensure_started(created.party_id)

      member = Map.fetch!(rebuilt.members, leader.id)
      assert member.char_id == leader.id
      assert member.name == "Snapshot"
      assert member.job_id == 42
      assert member.base_level == 73
      assert member.hp == 1_234
      assert member.max_hp == 4_321
      assert member.sp == 234
      assert member.max_sp == 432
      assert member.ap == 12
      assert member.max_ap == 34
      assert member.map_name == "geffen"
      assert member.online == false
    end

    test "rebuilds an entry from DB when none is running" do
      leader = insert(:character, name: "Dave")
      {:ok, created} = Manager.create("Rebuildable", leader)

      ClusterTestHelper.clear_all()
      assert {:error, :not_found} = Manager.get(created.party_id)

      assert {:ok, rebuilt} = Manager.ensure_started(created.party_id)
      assert rebuilt.party_id == created.party_id
      assert rebuilt.name == "Rebuildable"
      assert rebuilt.leader_char_id == leader.id

      member = Map.fetch!(rebuilt.members, leader.id)
      assert member.online == false
      assert member.base_level == leader.base_level
    end

    test "is a no-op when an entry is already running" do
      leader = insert(:character, name: "Erin")
      {:ok, created} = Manager.create("AlreadyRunning", leader)

      assert {:ok, state} = Manager.ensure_started(created.party_id)
      assert state == created
    end

    test "returns {:error, :not_found} when no party row exists" do
      assert {:error, :not_found} = Manager.ensure_started(0)
    end

    test "concurrent calls racing to rebuild the same not-yet-started party both succeed" do
      leader = insert(:character, name: "Heidi")
      {:ok, created} = Manager.create("Racing", leader)

      ClusterTestHelper.clear_all()
      assert {:error, :not_found} = Manager.get(created.party_id)

      [result_a, result_b] =
        [
          Task.async(fn -> Manager.ensure_started(created.party_id) end),
          Task.async(fn -> Manager.ensure_started(created.party_id) end)
        ]
        |> Task.await_many()

      assert {:ok, %State{party_id: party_id_a}} = result_a
      assert {:ok, %State{party_id: party_id_b}} = result_b
      assert party_id_a == created.party_id
      assert party_id_b == created.party_id
    end
  end

  describe "disband/2" do
    test "deletes the row, resets every member's party_id, and removes the entry" do
      leader = insert(:character, name: "Frank")
      {:ok, created} = Manager.create("Doomed", leader)

      assert :ok = Manager.disband(created.party_id, "leader_left")

      assert {:error, :not_found} = Manager.get(created.party_id)
      assert Repo.get(Party, created.party_id) == nil
      assert Repo.get(Character, leader.id).party_id == 0
    end

    test "sends {:party_disbanded, party_id, reason} to the members" do
      leader = insert(:character, name: "Grace")
      {:ok, created} = Manager.create("Broadcasting", leader)

      DirectoryHelpers.receive_as(leader.id)

      assert :ok = Manager.disband(created.party_id, "leader_left")

      party_id = created.party_id
      assert_receive {:social, {:party_disbanded, ^party_id, "leader_left"}}
    end

    test "returns {:error, :not_found} when no entry is running" do
      assert {:error, :not_found} = Manager.disband(0, "leader_left")
    end
  end

  describe "deliver/2" do
    test "rebuilds the entry when it was lost with its node" do
      {leader, created} = start_party("LostEntry")
      ClusterTestHelper.clear_all()
      DirectoryHelpers.receive_as(leader.id)

      assert :ok = Manager.deliver(created.party_id, :line)
      assert_receive :line
    end

    test "ignores a party that does not exist" do
      assert :ok = Manager.deliver(0, :line)
    end
  end

  describe "add_member/2" do
    test "maps the joining character's persisted job and resources into the member snapshot" do
      {_leader, created} = start_party("JoinLeader")

      joiner =
        insert(:character,
          name: "JoinStats",
          class: 14,
          hp: 750,
          max_hp: 1_500,
          sp: 80,
          max_sp: 160,
          ap: 25,
          max_ap: 50
        )

      assert {:ok, state} = Manager.add_member(created.party_id, joiner)

      member = Map.fetch!(state.members, joiner.id)
      assert member.job_id == 14
      assert member.hp == 750
      assert member.max_hp == 1_500
      assert member.sp == 80
      assert member.max_sp == 160
      assert member.ap == 25
      assert member.max_ap == 50
    end

    test "adds the member, persists party_id, and broadcasts {:party_updated, state}" do
      {_leader, created} = start_party("Ivan")
      joiner = insert(:character, name: "Judy")

      DirectoryHelpers.receive_as(created.leader_char_id)

      assert {:ok, state} = Manager.add_member(created.party_id, joiner)
      member = Map.fetch!(state.members, joiner.id)
      assert member.online == true
      assert member.base_level == joiner.base_level

      assert Repo.get(Character, joiner.id).party_id == created.party_id
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "rejects a same-account character without mutating state" do
      {leader, created} = start_party("Karl")

      alt =
        insert(:character, account: leader.account, char_num: 1)

      assert {:error, :same_account} = Manager.add_member(created.party_id, alt)

      assert {:ok, state} = Manager.get(created.party_id)
      refute Map.has_key?(state.members, alt.id)
      assert Repo.get(Character, alt.id).party_id == 0
    end

    test "rejects a full party without mutating state" do
      {_leader, created} = start_party("Liam")

      full_state =
        Enum.reduce(2..Config.max_party(), created, fn n, acc ->
          joiner = insert(:character, name: "Liam#{n}")
          {:ok, state} = Manager.add_member(acc.party_id, joiner)
          state
        end)

      overflow = insert(:character, name: "Overflow")

      assert {:error, :party_full} = Manager.add_member(full_state.party_id, overflow)
      assert Repo.get(Character, overflow.id).party_id == 0
    end

    test "returns {:error, :not_found} when no party entry is running" do
      joiner = insert(:character, name: "MiaSolo")

      assert {:error, :not_found} = Manager.add_member(0, joiner)
    end

    test "an invite whose entry ended or serves another party adds nobody" do
      {_leader, other} = start_party("Nadir")
      joiner = insert(:character, name: "Nimue")
      gone = other.party_id + 1
      {:ok, entry} = Manager.owner(other.party_id)
      {ended, monitor} = spawn_monitor(fn -> :ok end)
      assert_receive {:DOWN, ^monitor, :process, ^ended, _reason}

      for owner <- [ended, entry],
          do: assert({:error, :not_found} = Manager.add_member(gone, joiner, owner))

      assert {:ok, ^other} = Manager.current(other.party_id)
      assert Repo.get(Character, joiner.id).party_id == 0
    end

    test "two concurrent adds into the last slot yield exactly one success and one party_full" do
      {_leader, created} = start_party("Nora")

      filled_state =
        Enum.reduce(2..(Config.max_party() - 1), created, fn n, acc ->
          joiner = insert(:character, name: "Nora#{n}")
          {:ok, state} = Manager.add_member(acc.party_id, joiner)
          state
        end)

      joiner_a = insert(:character, name: "RaceA")
      joiner_b = insert(:character, name: "RaceB")

      [result_a, result_b] =
        [
          Task.async(fn -> Manager.add_member(filled_state.party_id, joiner_a) end),
          Task.async(fn -> Manager.add_member(filled_state.party_id, joiner_b) end)
        ]
        |> Task.await_many()

      results = [result_a, result_b]
      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &match?({:error, :party_full}, &1)) == 1
    end
  end

  describe "remove_member/2" do
    test "drops a non-leader member, resets party_id, and broadcasts {:party_updated, state}" do
      {_leader, created} = start_party("Oscar")
      joiner = insert(:character, name: "Peggy")
      {:ok, joined} = Manager.add_member(created.party_id, joiner)

      DirectoryHelpers.receive_as(joiner.id)

      assert {:ok, state} = Manager.remove_member(joined.party_id, joiner.id)
      refute Map.has_key?(state.members, joiner.id)
      assert Repo.get(Character, joiner.id).party_id == 0
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "removing the leader disbands the party" do
      {leader, created} = start_party("Quinn")

      assert :ok = Manager.remove_member(created.party_id, leader.id)
      assert {:error, :not_found} = Manager.get(created.party_id)
      assert Repo.get(Character, leader.id).party_id == 0
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.remove_member(0, 1)
    end

    test "old leader leaving after a leadership transfer does not disband the party" do
      {leader, created} = start_party("Xavier")
      target = insert(:character, name: "Yolanda")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      assert {:ok, transferred} = Manager.transfer_leader(joined.party_id, leader.id, target.id)
      assert transferred.leader_char_id == target.id

      assert {:ok, state} = Manager.remove_member(transferred.party_id, leader.id)
      refute Map.has_key?(state.members, leader.id)
      assert state.leader_char_id == target.id
      assert {:ok, ^state} = Manager.get(transferred.party_id)
      assert Repo.get(Character, leader.id).party_id == 0
    end
  end

  describe "kick/3" do
    test "succeeds for an offline target and broadcasts {:party_updated, state}" do
      {leader, created} = start_party("Randy")
      target = insert(:character, name: "Sybil")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      force_member(joined.party_id, target.id, online: false)

      DirectoryHelpers.receive_as(leader.id)

      assert {:ok, state} = Manager.kick(joined.party_id, leader.id, target.id)
      refute Map.has_key?(state.members, target.id)
      assert Repo.get(Character, target.id).party_id == 0
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "rejects a non-leader requester" do
      {_leader, created} = start_party("Trent")
      member = insert(:character, name: "Ursula")
      {:ok, joined} = Manager.add_member(created.party_id, member)

      assert {:error, :not_leader} = Manager.kick(joined.party_id, member.id, member.id)
      assert Repo.get(Character, member.id).party_id == joined.party_id
    end

    test "rejects a target that is not a member" do
      {leader, created} = start_party("Victor")

      assert {:error, :not_member} = Manager.kick(created.party_id, leader.id, 0)
    end

    test "the leader kicking themselves disbands the party" do
      {leader, created} = start_party("Wendy")

      assert :ok = Manager.kick(created.party_id, leader.id, leader.id)
      assert {:error, :not_found} = Manager.get(created.party_id)
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.kick(0, 1, 2)
    end
  end

  describe "transfer_leader/3" do
    defp force_member(party_id, char_id, attrs) do
      [{pid, _value}] = Horde.Registry.lookup(Cluster.registry(), {:party, party_id})

      Entry.update(pid, fn %State{} = state ->
        member = Map.fetch!(state.members, char_id)
        %State{state | members: Map.put(state.members, char_id, struct(member, attrs))}
      end)
    end

    test "swaps the leader for an online same-map target and broadcasts" do
      {leader, created} = start_party("Xena")
      target = insert(:character, name: "Yusuf")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      DirectoryHelpers.receive_as(target.id)

      assert {:ok, state} = Manager.transfer_leader(joined.party_id, leader.id, target.id)
      assert state.leader_char_id == target.id
      assert Repo.get(Party, joined.party_id).leader_char_id == target.id
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "rejects an offline target" do
      {leader, created} = start_party("Zane")
      target = insert(:character, name: "Yara")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      force_member(joined.party_id, target.id, online: false)

      assert {:error, :not_same_map} =
               Manager.transfer_leader(joined.party_id, leader.id, target.id)
    end

    test "rejects a target on a different map" do
      {leader, created} = start_party("Abel")
      target = insert(:character, name: "Beth")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      force_member(joined.party_id, target.id, map_name: "geffen")

      assert {:error, :not_same_map} =
               Manager.transfer_leader(joined.party_id, leader.id, target.id)
    end

    test "rejects a non-leader requester" do
      {_leader, created} = start_party("Cleo")
      target = insert(:character, name: "Dagny")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      assert {:error, :not_leader} =
               Manager.transfer_leader(joined.party_id, target.id, target.id)
    end

    test "rejects a target that is not a member" do
      {leader, created} = start_party("Elke")

      assert {:error, :not_member} = Manager.transfer_leader(created.party_id, leader.id, 0)
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.transfer_leader(0, 1, 2)
    end
  end

  describe "set_options/4" do
    test "leader can toggle exp_share on within the level-spread boundary and it broadcasts" do
      {leader, created} = start_party("Felix")
      target = insert(:character, name: "Greta", base_level: 1 + Config.party_share_level())
      {:ok, joined} = Manager.add_member(created.party_id, target)

      DirectoryHelpers.receive_as(target.id)

      assert {:ok, state} = Manager.set_options(joined.party_id, leader.id, true, false)
      assert state.exp_share == true
      assert state.item_pickup_share == false
      assert Repo.get(Party, joined.party_id).exp_share == true
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "leader toggles item pickup share on and off, persists it, and rebuilds it" do
      {leader, created} = start_party("PickupShare")

      assert {:ok, enabled} = Manager.set_options(created.party_id, leader.id, false, true)
      assert enabled.exp_share == false
      assert enabled.item_pickup_share == true
      assert Repo.get(Party, created.party_id).item_pickup_share == true

      ClusterTestHelper.clear_all()
      assert {:ok, rebuilt} = Manager.ensure_started(created.party_id)
      assert rebuilt.item_pickup_share == true

      assert {:ok, disabled} = Manager.set_options(rebuilt.party_id, leader.id, false, false)
      assert disabled.item_pickup_share == false
      assert Repo.get(Party, created.party_id).item_pickup_share == false
    end

    test "toggling either option preserves the other option" do
      {leader, created} = start_party("IndependentOptions")

      assert {:ok, exp_enabled} = Manager.set_options(created.party_id, leader.id, true, false)
      assert {:ok, item_enabled} = Manager.set_options(created.party_id, leader.id, true, true)
      assert item_enabled.exp_share == exp_enabled.exp_share
      assert item_enabled.item_pickup_share == true

      assert {:ok, exp_disabled} = Manager.set_options(created.party_id, leader.id, false, true)
      assert exp_disabled.exp_share == false
      assert exp_disabled.item_pickup_share == item_enabled.item_pickup_share
    end

    test "allows item pickup share with an out-of-range level spread" do
      {leader, created} = start_party("PickupWithoutLevelGate")

      target =
        insert(:character,
          name: "FarPickup",
          base_level: leader.base_level + Config.party_share_level() + 1
        )

      {:ok, joined} = Manager.add_member(created.party_id, target)

      assert {:ok, state} = Manager.set_options(joined.party_id, leader.id, false, true)
      assert state.exp_share == false
      assert state.item_pickup_share == true
    end

    test "rejects enabling exp_share when the online level spread exceeds party_share_level" do
      {leader, created} = start_party("Harlan")
      target = insert(:character, name: "Ines", base_level: 2 + Config.party_share_level())
      {:ok, joined} = Manager.add_member(created.party_id, target)

      assert {:error, :level_range} = Manager.set_options(joined.party_id, leader.id, true, false)
      assert Repo.get(Party, joined.party_id).exp_share == false
    end

    test "rejects a non-leader requester" do
      {_leader, created} = start_party("Jarod")
      target = insert(:character, name: "Kiona")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      assert {:error, :not_leader} = Manager.set_options(joined.party_id, target.id, false, true)
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.set_options(0, 1, true, false)
    end
  end

  defp force_exp_share(party_id, exp_share) do
    [{pid, _value}] = Horde.Registry.lookup(Cluster.registry(), {:party, party_id})

    Entry.update(pid, fn %State{} = state -> %State{state | exp_share: exp_share} end)
  end

  describe "push_map_change/3" do
    test "updates the member's map_name and broadcasts {:party_updated, state}" do
      {_leader, created} = start_party("Tara")
      target = insert(:character, name: "Ulric")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      DirectoryHelpers.receive_as(target.id)

      assert {:ok, state} = Manager.push_map_change(joined.party_id, target.id, "geffen")
      assert Map.fetch!(state.members, target.id).map_name == "geffen"
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "never touches exp_share even when the spread is already out of range" do
      {leader, created} = start_party("Vito")

      target =
        insert(:character,
          name: "Wren",
          base_level: leader.base_level + Config.party_share_level() + 1
        )

      {:ok, joined} = Manager.add_member(created.party_id, target)
      force_exp_share(joined.party_id, true)

      assert {:ok, state} = Manager.push_map_change(joined.party_id, target.id, "prontera")
      assert state.exp_share == true
    end

    test "returns {:error, :not_member} for a char_id that is not a member" do
      {_leader, created} = start_party("Xander")

      assert {:error, :not_member} = Manager.push_map_change(created.party_id, 0, "geffen")
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.push_map_change(0, 1, "geffen")
    end
  end

  describe "set_online/3" do
    test "updates the member's online flag and broadcasts {:party_updated, state}" do
      {_leader, created} = start_party("Yara")
      target = insert(:character, name: "Zebulon")
      {:ok, joined} = Manager.add_member(created.party_id, target)

      DirectoryHelpers.receive_as(created.leader_char_id)

      assert {:ok, state} = Manager.set_online(joined.party_id, target.id, false)
      assert Map.fetch!(state.members, target.id).online == false
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "bringing a far-level member online auto-disables exp_share" do
      {leader, created} = start_party("Aldo")

      target =
        insert(:character,
          name: "Bianca",
          base_level: leader.base_level + Config.party_share_level() + 1
        )

      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, _offline} = Manager.set_online(joined.party_id, target.id, false)
      {:ok, shared} = Manager.set_options(joined.party_id, leader.id, true, false)
      assert shared.exp_share == true

      assert {:ok, state} = Manager.set_online(shared.party_id, target.id, true)
      assert state.exp_share == false
      assert Repo.get(Party, shared.party_id).exp_share == false
    end

    test "taking the out-of-range member offline narrows the spread but does not re-enable exp_share" do
      {leader, created} = start_party("Cato")

      target =
        insert(:character,
          name: "Della",
          base_level: leader.base_level + Config.party_share_level() + 1
        )

      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, _offline} = Manager.set_online(joined.party_id, target.id, false)
      {:ok, shared} = Manager.set_options(joined.party_id, leader.id, true, false)
      assert shared.exp_share == true

      {:ok, disabled} = Manager.set_online(shared.party_id, target.id, true)
      assert disabled.exp_share == false

      assert {:ok, state} = Manager.set_online(shared.party_id, target.id, false)
      assert state.exp_share == false
      assert State.level_spread(state) == 0
    end

    test "returns {:error, :not_member} for a char_id that is not a member" do
      {_leader, created} = start_party("Egon")

      assert {:error, :not_member} = Manager.set_online(created.party_id, 0, false)
    end

    test "returns {:error, :not_found} when no party entry is running" do
      assert {:error, :not_found} = Manager.set_online(0, 1, false)
    end
  end

  describe "sync_member/3" do
    test "returns {:error, :not_found} when no party entry is running" do
      member = ZoneFactory.build(:party_member, char_id: 1)

      assert {:error, :not_found} = Manager.sync_member(0, 1, member)
    end

    test "missing party takes precedence over a mismatched snapshot identity" do
      member = ZoneFactory.build(:party_member, char_id: 2)

      assert {:error, :not_found} = Manager.sync_member(0, 1, member)
    end

    test "returns {:error, :not_member} without changing the party" do
      {_leader, created} = start_party("SyncMissing")
      member = ZoneFactory.build(:party_member, char_id: created.leader_char_id + 1)

      assert {:error, :not_member} =
               Manager.sync_member(created.party_id, member.char_id, member)

      assert {:ok, ^created} = Manager.get(created.party_id)
    end

    test "rejects a snapshot whose identity differs from the member key" do
      {leader, created} = start_party("SyncIdentity")
      %Member{} = old_member = Map.fetch!(created.members, leader.id)
      member = %Member{old_member | char_id: leader.id + 1}

      DirectoryHelpers.receive_as(leader.id)

      assert {:error, :not_member} = Manager.sync_member(created.party_id, leader.id, member)
      assert {:ok, ^created} = Manager.get(created.party_id)
      refute_receive {:social, {:party_member_updated, _party_id, _member}}
      refute_receive {:social, {:party_updated, _state}}
    end

    test "replaces the complete snapshot and broadcasts only the member event" do
      {leader, created} = start_party("SyncChanged")
      %Member{} = old_member = Map.fetch!(created.members, leader.id)

      member = %Member{
        old_member
        | job_id: 7,
          hp: 500,
          max_hp: 1_000,
          sp: 60,
          max_sp: 120,
          ap: 10,
          max_ap: 20,
          map_name: "geffen"
      }

      DirectoryHelpers.receive_as(leader.id)

      assert {:ok, state} = Manager.sync_member(created.party_id, leader.id, member)
      assert Map.fetch!(state.members, leader.id) == member
      assert_receive {:social, {:party_member_updated, party_id, ^member}}
      assert party_id == created.party_id
      refute_receive {:social, {:party_member_updated, _party_id, _member}}
      refute_receive {:social, {:party_updated, _state}}
    end

    test "identical snapshots are a no-op" do
      {leader, created} = start_party("SyncNoop")
      member = Map.fetch!(created.members, leader.id)

      DirectoryHelpers.receive_as(leader.id)

      assert {:ok, ^created} = Manager.sync_member(created.party_id, leader.id, member)
      refute_receive {:social, {:party_member_updated, _party_id, _member}}
      refute_receive {:social, {:party_updated, _state}}
    end

    test "base-level changes disable invalid EXP share and emit both updates" do
      {leader, created} = start_party("SyncLevelLeader")
      target = insert(:character, name: "SyncLevelTarget")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, shared} = Manager.set_options(joined.party_id, leader.id, true, false)
      %Member{} = old_member = Map.fetch!(shared.members, target.id)

      member = %Member{
        old_member
        | base_level: leader.base_level + Config.party_share_level() + 1
      }

      DirectoryHelpers.receive_as(target.id)

      assert {:ok, state} = Manager.sync_member(shared.party_id, target.id, member)
      assert state.exp_share == false
      assert Repo.get(Party, shared.party_id).exp_share == false
      assert_receive {:social, {:party_member_updated, party_id, ^member}}
      assert party_id == shared.party_id
      assert_receive {:social, {:party_updated, ^state}}
    end

    test "online-only changes stay runtime-only when EXP share is enabled" do
      {leader, created} = start_party("SyncOnlineLeader")

      target =
        insert(:character,
          name: "SyncOnlineTarget",
          base_level: leader.base_level + Config.party_share_level() + 1
        )

      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, offline} = Manager.set_online(joined.party_id, target.id, false)
      {:ok, shared} = Manager.set_options(offline.party_id, leader.id, true, false)
      %Member{} = old_member = Map.fetch!(shared.members, target.id)
      member = %Member{old_member | online: true}

      shared.party_id
      |> then(&Repo.get!(Party, &1))
      |> Repo.delete!()

      DirectoryHelpers.receive_as(leader.id)

      assert {:ok, state} = Manager.sync_member(shared.party_id, target.id, member)
      assert state.exp_share == true
      assert_receive {:social, {:party_member_updated, party_id, ^member}}
      assert party_id == shared.party_id
      refute_receive {:social, {:party_updated, _state}}
    end

    test "valid-spread base-level changes stay runtime-only" do
      {leader, created} = start_party("SyncValidLevelLeader")
      target = insert(:character, name: "SyncValidLevelTarget")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, shared} = Manager.set_options(joined.party_id, leader.id, true, false)
      %Member{} = old_member = Map.fetch!(shared.members, target.id)

      member = %Member{
        old_member
        | base_level: leader.base_level + Config.party_share_level()
      }

      shared.party_id
      |> then(&Repo.get!(Party, &1))
      |> Repo.delete!()

      DirectoryHelpers.receive_as(leader.id)

      assert {:ok, state} = Manager.sync_member(shared.party_id, target.id, member)
      assert state.exp_share == true
      assert_receive {:social, {:party_member_updated, party_id, ^member}}
      assert party_id == shared.party_id
      refute_receive {:social, {:party_updated, _state}}
    end

    test "persistence failure rolls back the entry and emits no updates" do
      {leader, created} = start_party("SyncRollbackLeader")
      target = insert(:character, name: "SyncRollbackTarget")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      {:ok, shared} = Manager.set_options(joined.party_id, leader.id, true, false)
      %Member{} = old_member = Map.fetch!(shared.members, target.id)

      member = %Member{
        old_member
        | base_level: leader.base_level + Config.party_share_level() + 1
      }

      shared.party_id
      |> then(&Repo.get!(Party, &1))
      |> Repo.delete!()

      DirectoryHelpers.receive_as(leader.id)

      assert {:error, :not_found} = Manager.sync_member(shared.party_id, target.id, member)
      assert {:ok, ^shared} = Manager.get(shared.party_id)
      refute_receive {:social, {:party_member_updated, _party_id, _member}}
      refute_receive {:social, {:party_updated, _state}}
    end

    test "ordinary snapshot changes stay runtime-only" do
      {leader, created} = start_party("SyncRuntimeOnly")
      %Member{} = old_member = Map.fetch!(created.members, leader.id)

      member = %Member{
        old_member
        | job_id: 14,
          hp: 750,
          max_hp: 1_500,
          sp: 80,
          max_sp: 160,
          ap: 25,
          max_ap: 50,
          online: false,
          map_name: "prontera"
      }

      created.party_id
      |> then(&Repo.get!(Party, &1))
      |> Repo.delete!()

      assert {:ok, state} = Manager.sync_member(created.party_id, leader.id, member)
      assert Map.fetch!(state.members, leader.id) == member
      assert Repo.get(Character, leader.id).hp == leader.hp
    end

    test "concurrent updates to different members retain both snapshots" do
      {leader, created} = start_party("SyncConcurrentLeader")
      target = insert(:character, name: "SyncConcurrentTarget")
      {:ok, joined} = Manager.add_member(created.party_id, target)
      %Member{} = current_leader = Map.fetch!(joined.members, leader.id)
      %Member{} = current_target = Map.fetch!(joined.members, target.id)

      leader_member = %Member{current_leader | hp: 111}
      target_member = %Member{current_target | sp: 222}

      [leader_result, target_result] =
        [
          Task.async(fn ->
            Manager.sync_member(joined.party_id, leader.id, leader_member)
          end),
          Task.async(fn ->
            Manager.sync_member(joined.party_id, target.id, target_member)
          end)
        ]
        |> Task.await_many()

      assert {:ok, _state} = leader_result
      assert {:ok, _state} = target_result
      assert {:ok, state} = Manager.get(joined.party_id)
      assert Map.fetch!(state.members, leader.id) == leader_member
      assert Map.fetch!(state.members, target.id) == target_member
    end
  end
end
