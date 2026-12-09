defmodule Aesir.ZoneServer.Integration.LootOwnershipIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.ClusterTestHelper
  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ItemAdded
  alias Aesir.Net.ItemOnGround
  alias Aesir.Net.PickupItemRequest
  alias Aesir.Net.PickupResult
  alias Aesir.Net.SkillCast
  alias Aesir.Repo
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItem
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.ItemDrop.LootOwnership
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDrop
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Phoenix.PubSub

  @map "prontera"
  # A field map outside every skill-restricted zone: renewal refuses Greed in towns.
  @field_map "loot_greed_field"
  @potion 501
  @normal_windows {100, 60, 40}
  @boss_windows {170, 90, 50}

  setup do
    {:ok, _coordinator} = start_per_test_map(@map)
    previous = override_loot_config()

    on_exit(fn ->
      restore_loot_config(previous)
      ClusterTestHelper.clear_all()
    end)

    :ok
  end

  test "kill stamps protection, denies a bystander, and becomes public after all windows" do
    owner = start_looter("Owner")
    bystander = start_looter("Bystander")

    ground_id = kill_and_get_drop(owner, %LootOwnership{first: owner.character.id})
    flush_packets()

    pick_up(bystander, ground_id)

    assert_receive {:packet_sent, %PickupResult{ground_id: ^ground_id, result: :LOOT_PROTECTED},
                    _},
                   1_000

    assert {:ok, %GroundItem{owners: {owner_id, nil, nil}}} =
             GroundItemStore.get(@map, ground_id)

    assert owner_id == owner.character.id

    await_unlock(ground_id, 2, Enum.sum(Tuple.to_list(@normal_windows)) + 60)
    pick_up(bystander, ground_id)

    assert_receive {:packet_sent, %ItemAdded{nameid: @potion}, _}, 1_000
    assert_receive {:packet_sent, %PickupResult{ground_id: ^ground_id, result: :OK}, _}, 1_000
    assert {:error, :gone} = GroundItemStore.get(@map, ground_id)
  end

  test "second owner unlocks after the first phase" do
    first = start_looter("First")
    second = start_looter("Second")

    ground_id =
      drop_owned(%LootOwnership{first: first.character.id, second: second.character.id})

    flush_packets()
    pick_up(second, ground_id)

    assert_receive {:packet_sent, %PickupResult{ground_id: ^ground_id, result: :LOOT_PROTECTED},
                    _},
                   1_000

    await_unlock(ground_id, 0, elem(@normal_windows, 0) + 60)
    pick_up(second, ground_id)

    assert_receive {:packet_sent, %PickupResult{ground_id: ^ground_id, result: :OK}, _}, 1_000
    assert {:error, :gone} = GroundItemStore.get(@map, ground_id)
  end

  test "the first-attack bonus keeps a moderately out-damaged tagger first" do
    first = start_looter("Tagger")
    later = start_looter("Later")

    mob_state =
      %MobState{
        instance_id: 1,
        mob_id: 1002,
        mob_data: Aesir.TestMob.definition(),
        spawn_ref: nil,
        x: 150,
        y: 150,
        map_name: @map,
        hp: 0,
        sp: 0,
        spawned_at: 0,
        aggro_list: %{first.character.id => 40, later.character.id => 60},
        aggro_order: [later.character.id, first.character.id]
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)

    ownership = LootOwnership.determine(mob_state)
    assert ownership == %LootOwnership{first: first.character.id, second: later.character.id}

    ground_id = kill_and_get_drop(first, ownership)

    assert {:ok, %GroundItem{owners: {first_id, second_id, nil}}} =
             GroundItemStore.get(@map, ground_id)

    assert first_id == first.character.id
    assert second_id == later.character.id
  end

  test "boss kills stamp the configured MVP windows" do
    owner = start_looter("BossKiller")
    ground_id = kill_and_get_drop(owner, %LootOwnership{first: owner.character.id}, boss?: true)

    assert {:ok, %GroundItem{dropped_at: dropped_at, unlock_at: {t1, t2, t3}}} =
             GroundItemStore.get(@map, ground_id)

    assert (t1 - dropped_at) in (elem(@boss_windows, 0) - 10)..elem(@boss_windows, 0)

    assert {t2 - t1, t3 - t2} ==
             {elem(@boss_windows, 1), elem(@boss_windows, 2)}

    assert elem(@boss_windows, 0) > elem(@normal_windows, 0)
  end

  test "party pickup-share grants and revokes the first owner's phase" do
    leader_character = insert_looter("Leader")
    member_character = insert_looter("Member")

    {:ok, party} = PartyManager.create("Looters#{leader_character.id}", leader_character)
    {:ok, party} = PartyManager.add_member(party.party_id, member_character)

    leader = start_looter(Repo.get!(Character, leader_character.id))
    member = start_looter(Repo.get!(Character, member_character.id))

    assert {:ok, enabled} =
             PartyManager.set_options(party.party_id, leader.character.id, false, true)

    assert enabled.item_pickup_share

    shared_id = kill_and_get_drop(leader, %LootOwnership{first: leader.character.id})
    flush_packets()
    pick_up(member, shared_id)

    assert_receive {:packet_sent, %PickupResult{ground_id: ^shared_id, result: :OK}, _}, 1_000

    assert {:ok, disabled} =
             PartyManager.set_options(party.party_id, leader.character.id, false, false)

    refute disabled.item_pickup_share

    protected_id = kill_and_get_drop(leader, %LootOwnership{first: leader.character.id})
    flush_packets()
    pick_up(member, protected_id)

    assert_receive {:packet_sent,
                    %PickupResult{ground_id: ^protected_id, result: :LOOT_PROTECTED}, _},
                   1_000

    assert {:ok, %GroundItem{}} = GroundItemStore.get(@map, protected_id)
  end

  test "Greed collects public loot and leaves a neighbor's protected loot" do
    :ets.insert(EtsTable.table_for(:map_cache), {@field_map, MapData.new(@field_map, 200, 200)})
    {:ok, _coordinator} = start_per_test_map(@field_map)

    owner = start_looter("Neighbor", @field_map)

    smith =
      start_looter(
        insert_looter("Smith", class: 10, learned_skills: %{"1013" => 1}),
        @field_map
      )

    protected_id = drop_owned(%LootOwnership{first: owner.character.id}, {151, 150}, @field_map)
    flush_packets()
    public_id = drop_public({149, 150}, @field_map)
    flush_packets()

    simulate_incoming_message(smith.pid, %SkillCast{
      skill_id: 1013,
      level: 1,
      target_id: smith.character.id
    })

    assert_receive {:packet_sent, %ItemAdded{nameid: @potion}, _}, 1_000
    assert {:ok, %GroundItem{}} = GroundItemStore.get(@field_map, protected_id)
    assert {:error, :gone} = GroundItemStore.get(@field_map, public_id)
  end

  defp kill_and_get_drop(player, ownership, opts \\ []) do
    payload = %{
      mob_id: 1002,
      drops: [%MobDrop{item: "Red_Potion", rate: 10_000}],
      mob_level: player.character.base_level,
      map: @map,
      x: 150,
      y: 150,
      ownership: ownership,
      boss?: Keyword.get(opts, :boss?, false)
    }

    PubSub.broadcast(
      Aesir.PubSub,
      "player:#{player.character.id}",
      {:loot, {:mob_killed, payload}}
    )

    assert_receive {:packet_sent, %ItemOnGround{nameid: @potion, ground_id: ground_id}, _}, 1_000
    ground_id
  end

  defp drop_owned(ownership, position \\ {150, 150}, map \\ @map) do
    {x, y} = position

    Coordinator.drop_items(
      map,
      [{@potion, 1, x, y, true}],
      x,
      y,
      ownership: {ownership, false}
    )

    assert_receive {:packet_sent, %ItemOnGround{nameid: @potion, ground_id: ground_id}, _}, 1_000
    ground_id
  end

  defp drop_public({x, y}, map) do
    Coordinator.drop_items(map, [{@potion, 1, x, y, true}], x, y)
    assert_receive {:packet_sent, %ItemOnGround{nameid: @potion, ground_id: ground_id}, _}, 1_000
    ground_id
  end

  defp pick_up(player, ground_id) do
    simulate_incoming_message(player.pid, %PickupItemRequest{ground_id: ground_id})
  end

  defp start_looter(character, map \\ @map)

  defp start_looter(%Character{} = character, map) do
    session =
      start_player_session(character: character, map_name: map, position: {150, 150})

    on_exit(fn -> end_player_session(session) end)
    flush_packets()
    session
  end

  defp start_looter(name, map), do: name |> insert_looter() |> start_looter(map)

  @looter_attrs [
    base_level: 50,
    job_level: 50,
    hp: 500,
    max_hp: 500,
    sp: 500,
    max_sp: 500,
    zeny: 500,
    status_point: 48,
    hair: 1,
    hair_color: 1,
    clothes_color: 1,
    last_map: @map,
    last_x: 150,
    last_y: 150,
    save_map: @map,
    save_x: 150,
    save_y: 150
  ]
  defp insert_looter(prefix, attrs \\ []),
    do:
      insert(
        :character,
        Keyword.merge(
          [{:name, "#{prefix}#{System.unique_integer([:positive])}"} | @looter_attrs],
          attrs
        )
      )

  defp await_unlock(ground_id, phase, timeout) do
    {:ok, %GroundItem{unlock_at: unlock_at}} = GroundItemStore.get(@map, ground_id)

    assert_eventually(
      fn -> System.monotonic_time(:millisecond) >= elem(unlock_at, phase) end,
      timeout
    )
  end

  defp override_loot_config do
    overrides = [
      item_first_get_time: elem(@normal_windows, 0),
      item_second_get_time: elem(@normal_windows, 1),
      item_third_get_time: elem(@normal_windows, 2),
      mvp_item_first_get_time: elem(@boss_windows, 0),
      mvp_item_second_get_time: elem(@boss_windows, 1),
      mvp_item_third_get_time: elem(@boss_windows, 2),
      first_attack_loot_bonus: 30
    ]

    Enum.map(overrides, fn {key, value} ->
      previous = Application.get_env(:zone_server, key)
      Application.put_env(:zone_server, key, value)
      {key, previous}
    end)
  end

  defp restore_loot_config(previous) do
    Enum.each(previous, fn
      {key, nil} -> Application.delete_env(:zone_server, key)
      {key, value} -> Application.put_env(:zone_server, key, value)
    end)
  end
end
