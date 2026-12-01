defmodule Aesir.ZoneServer.Integration.NinjaCicadaIntegrationTest do
  @moduledoc """
  A player's swing at a Cicada Skin Sheeding holder runs the block in order:
  the attacker's additional effects, then the holder's counter stage inline in
  its own session (a when-hit autocast), then the 7-cell push from the cell
  the holder stands on after that stage, then the charge spent on the entry as
  the stage left it.
  """
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.Knockback
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.MapMove
  alias Aesir.Net.SelfMove
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.AutospellForceFlag
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Bleeding
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @map "prontera"
  @armor 16
  @right_hand 2
  @left_hand 32
  @knife 1_201
  @blinding_item 990_260
  @utsusemi_item 990_261
  @teleport_item 990_262
  @firebolt_item 990_263
  @kyrie_item 990_264
  @splash_item 990_265
  @utsusemi 531
  @teleport 26
  @firebolt 19
  @assassin 12

  setup do
    stub(ItemManagement, :get_item_by_id, fn item_id ->
      case counter_item(item_id) do
        nil -> call_original(ItemManagement, :get_item_by_id, [item_id])
        item -> {:ok, item}
      end
    end)

    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    stub(Resistance, :roll_rate, fn _rate -> true end)
    :ok = MapFlags.set_runtime(@map, :pvp, true)
    on_exit(fn -> MapFlags.clear_runtime(@map, :pvp) end)
    :ok
  end

  setup {Aesir.MimicMode, :global}

  test "a blocked swing applies the attacker's bAddEff, recasts, pushes and then spends the refreshed charge" do
    attacker = start_session(%{}, [{@blinding_item, @armor}], {150, 150})
    holder = start_session(%{}, [{@utsusemi_item, @armor}], {151, 150})
    holder_id = holder.character.id
    hold_utsusemi(holder_id)

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: holder_id, action: 0})

    assert eventually(fn ->
             match?(
               %StatusEntry{val2: 2},
               StatusStorage.get_status(:player, holder_id, :sc_utsusemi)
             ) and get_player_state(holder.pid).x == 158 and
               StatusStorage.has_status?(:player, holder_id, :sc_blind)
           end)
  end

  test "a counter Teleport keeps the push, from the teleported cell, and its warp tells the holder the pushed cell" do
    stub(Cell, :random_traversable, fn _map -> {:ok, {170, 150}} end)
    attacker = start_session(%{}, [], {150, 150})
    test_pid = self()
    holder_conn = spawn_link(fn -> forward_packets(test_pid) end)
    holder = start_session(%{}, [{@teleport_item, @armor}], {151, 150}, holder_conn)
    holder_id = holder.character.id
    hold_utsusemi(holder_id)

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: holder_id, action: 0})

    assert_receive {:holder_packet, %MapMove{x: 177, y: 150}}, 2_000
    assert %{x: 177, y: 150} = get_player_state(holder.pid)
    send(holder_conn, {:sync, self()})
    assert_receive :synced
    refute_received {:holder_packet, %MapMove{}}
    refute_received {:holder_packet, %Knockback{}}
    refute StatusStorage.has_status?(:player, holder_id, :sc_utsusemi)
  end

  test "the off-hand packet follows a counter Teleport but the detached primary cannot splash" do
    stub(Cell, :random_traversable, fn _map -> {:ok, {170, 150}} end)

    attacker =
      start_session(
        %{class: @assassin},
        [{@knife, @right_hand}, {@knife, @left_hand}, {@splash_item, @armor}],
        {150, 150}
      )

    holder = start_session(%{}, [{@teleport_item, @armor}], {151, 150})
    test_pid = self()
    conn = spawn_link(fn -> forward_packets(test_pid) end)
    neighbour = start_session(%{}, [], {178, 150}, conn)
    hp = get_player_state(neighbour.pid).stats.current_state.hp
    id = holder.character.id
    hold_utsusemi(id)

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: id, action: 0})

    assert_receive {:holder_packet, %DamageDealt{target_id: ^id, damage: 0, damage2: left}}, 2_000
    assert left > 0
    # The primary packet precedes splash. Finish the attacker's turn before reading the neighbour.
    get_player_state(attacker.pid)
    assert get_player_state(holder.pid).pending_map_load == :warp
    assert get_player_state(neighbour.pid).stats.current_state.hp == hp
  end

  test "a second evasion while loading pushes only the server cell until the owner acknowledges its warp" do
    {holder, _conn} = double_evasion_while_loading()
    id = holder.character.id
    simulate_incoming_message(holder.pid, %MapLoaded{})
    assert_receive {:holder_packet, %Knockback{unit_id: ^id, dst_x: 169, dst_y: 150}}, 2_000
    assert %{pending_map_load: nil, x: 169, y: 150} = get_player_state(holder.pid)
  end

  test "a lethal tick on the detached landing does not cancel the owner's correction" do
    {holder, _conn} = double_evasion_while_loading(%{hp: 1})
    id = holder.character.id
    Bleeding.on_tick({:player, id}, %StatusEntry{}, %{})
    assert %{pending_map_load: :warp, action_state: :dead, x: 169} = get_player_state(holder.pid)
    simulate_incoming_message(holder.pid, %MapLoaded{})
    assert_receive {:holder_packet, %Knockback{unit_id: ^id, dst_x: 169, dst_y: 150}}, 2_000
  end

  test "a portal at the second push's landing sends its MapMove without a superseded correction" do
    {holder, conn} = double_evasion_while_loading()
    portal = %Warp{id: "landing", map: @map, x: 169, y: 150, to_map: @map, to_x: 155, to_y: 150}
    stub(Warps, :for_map, fn @map -> {:ok, [portal]} end)

    simulate_incoming_message(holder.pid, %MapLoaded{})
    assert_receive {:holder_packet, %MapMove{x: 155, y: 150}}, 2_000
    assert %{pending_map_load: :warp, x: 155, y: 150} = get_player_state(holder.pid)
    send(conn, {:sync, self()})
    assert_receive :synced
    refute_received {:holder_packet, %Knockback{}}
    refute_received {:holder_packet, %MapMove{}}
  end

  defmodule LandingNpc do
    @moduledoc false
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 169, y: 150, sprite: -1, name: "Landing", trigger: {0, 0}}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch_", ctx), do: warp(ctx, "prontera", 155, 150)
  end

  test "a touch script that warps from the second push's landing supersedes the correction" do
    {holder, conn} = double_evasion_while_loading()
    NpcRegistry.reload([LandingNpc])
    on_exit(fn -> :persistent_term.erase(NpcRegistry) end)

    simulate_incoming_message(holder.pid, %MapLoaded{})
    assert_receive {:holder_packet, %MapMove{x: 155, y: 150}}, 2_000
    assert eventually(fn -> is_nil(:sys.get_state(holder.pid).interaction_lock) end)
    send(conn, {:sync, self()})
    assert_receive :synced
    refute_received {:holder_packet, %Knockback{}}
  end

  defmodule NonWarpingLandingNpc do
    @moduledoc false
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{map: "prontera", x: 169, y: 150, sprite: -1, name: "Quiet Landing", trigger: {0, 0}}
      ]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnTouch_", ctx), do: ctx
  end

  test "an accepted walk supersedes the correction waiting for a landing script to exit" do
    {holder, conn} = double_evasion_while_loading()
    NpcRegistry.reload([NonWarpingLandingNpc])
    on_exit(fn -> :persistent_term.erase(NpcRegistry) end)

    :sys.suspend(holder.pid)

    try do
      simulate_incoming_message(holder.pid, %MapLoaded{})
      simulate_move_request(holder.pid, 170, 150)
    after
      :sys.resume(holder.pid)
    end

    assert_receive {:holder_packet, %SelfMove{src_x: 169, dst_x: 170}}, 2_000
    assert eventually(fn -> is_nil(:sys.get_state(holder.pid).interaction_lock) end)
    send(conn, {:sync, self()})
    assert_receive :synced
    refute_received {:holder_packet, %Knockback{}}
  end

  test "a disconnected attacker stops even if the live holder never acknowledges its block" do
    attacker =
      start_session(
        %{class: @assassin},
        [{@knife, @right_hand}, {@knife, @left_hand}],
        {150, 150}
      )

    holder = start_session(%{}, [], {151, 150})
    id = holder.character.id
    hold_utsusemi(id)
    hp = get_player_state(holder.pid).stats.current_state.hp
    :sys.suspend(holder.pid)

    try do
      simulate_incoming_message(attacker.pid, %ActionRequest{target_id: id, action: 0})
      assert :sys.get_state(attacker.pid).parked_swing
      # The ordinary combat logout window has already elapsed.
      :sys.replace_state(attacker.pid, &%{&1 | canlog_at: &1.canlog_at - 10_001})
      ref = Process.monitor(attacker.pid)
      send(attacker.connection_pid, :stop)
      refute_receive {:DOWN, ^ref, :process, _, _}, 100
      assert_receive {:DOWN, ^ref, :process, _, :normal}, 11_000
      assert :pass = Cicada.evade(:player, id, %{dmg_type: :physical})
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:player, id, :sc_utsusemi)
    after
      :sys.resume(holder.pid)
    end

    assert %{x: 158, stats: %{current_state: %{hp: ^hp}}} = get_player_state(holder.pid)
    refute StatusStorage.has_status?(:player, id, :sc_utsusemi)
  end

  for ack <- [:not_sent, :queued, :completed] do
    @ack ack
    test "a pre-warp evasion cannot counter or push at the new landing (ack: #{ack})" do
      stub(Cell, :random_traversable, fn _map -> {:ok, {155, 150}} end)
      earlier = start_session(%{}, [], {150, 150})
      attacker = start_session(%{}, [], {150, 150})
      holder = start_session(%{}, [{@teleport_item, @armor}], {151, 150})
      id = holder.character.id
      :ok = StatusInterpreter.apply_status(:player, id, :sc_utsusemi, val1: 3, duration: 60_000)
      source = PlayerState.to_combatant(get_player_state(earlier.pid))
      proc = %{attacker: source, attack_flag: BattleFlags.build(:weapon, :short, false)}
      hit = %{dmg_type: :physical, swing: make_ref(), proc: proc}
      assert {:evaded, reserved} = Cicada.evade(:player, id, hit)

      simulate_incoming_message(attacker.pid, %ActionRequest{target_id: id, action: 0})
      assert_receive {:packet_sent, %MapMove{x: 162, y: 150}, _}, 2_000

      if @ack == :completed do
        simulate_incoming_message(holder.pid, %MapLoaded{})
        assert get_player_state(holder.pid).pending_map_load == nil
      end

      :sys.suspend(holder.pid)

      try do
        if @ack == :queued, do: simulate_incoming_message(holder.pid, %MapLoaded{})
        counter = {EquipProcDispatch.block_event(hit, true), []}
        :ok = Cicada.block(:player, id, reserved, hit, counter)
      after
        :sys.resume(holder.pid)
      end

      expected_load = if @ack == :not_sent, do: :warp, else: nil
      assert %{pending_map_load: ^expected_load, x: 162, y: 150} = get_player_state(holder.pid)
      refute_received {:packet_sent, %MapMove{}, _}
      refute StatusStorage.has_status?(:player, id, :sc_utsusemi)
    end
  end

  test "a dual-wield block whose other hand kills still runs the holder's counter first" do
    attacker =
      start_session(
        %{class: @assassin},
        [{@knife, @right_hand}, {@knife, @left_hand}],
        {150, 150}
      )

    holder = start_session(%{hp: 1}, [{@firebolt_item, @armor}], {151, 150})
    holder_id = holder.character.id
    hold_utsusemi(holder_id)
    attacker_hp = get_player_state(attacker.pid).stats.current_state.hp

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: holder_id, action: 0})

    assert eventually(fn -> get_player_state(holder.pid).action_state == :dead end)
    assert get_player_state(attacker.pid).stats.current_state.hp < attacker_hp
  end

  test "a dual-wield Assassin's off-hand spends one hit of the barrier cast by the blocked right hand" do
    attacker =
      start_session(
        %{class: @assassin},
        [{@knife, @right_hand}, {@knife, @left_hand}],
        {150, 150}
      )

    holder = start_session(%{}, [{@kyrie_item, @armor}], {151, 150})
    id = holder.character.id
    hp = get_player_state(holder.pid).stats.current_state.hp
    hold_utsusemi(id)

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: id, action: 0})

    assert eventually(fn ->
             match?(
               %StatusEntry{state: %{hits_remaining: 9}},
               StatusStorage.get_status(:player, id, :sc_kyrie)
             )
           end)

    assert %{x: 158, stats: %{current_state: %{hp: ^hp}}} = get_player_state(holder.pid)
    refute StatusStorage.has_status?(:player, id, :sc_utsusemi)
  end

  defp double_evasion_while_loading(attrs \\ %{}) do
    stub(Cell, :random_traversable, fn _map -> {:ok, {155, 150}} end)

    attacker =
      start_session(
        %{class: @assassin},
        [{@knife, @right_hand}, {@knife, @left_hand}],
        {150, 150}
      )

    owner = self()
    conn = spawn_link(fn -> forward_packets(owner) end)
    holder = start_session(attrs, [{@teleport_item, @armor}], {151, 150}, conn)
    id = holder.character.id
    hp = get_player_state(holder.pid).stats.current_state.hp
    :ok = StatusInterpreter.apply_status(:player, id, :sc_utsusemi, val1: 3, duration: 60_000)

    simulate_incoming_message(attacker.pid, %ActionRequest{target_id: id, action: 0})

    assert_receive {:holder_packet, %MapMove{x: 162, y: 150}}, 2_000
    assert_receive {:packet_sent, %DamageDealt{target_id: ^id, damage: 0, damage2: 0}, _}, 2_000
    refute StatusStorage.has_status?(:player, id, :sc_utsusemi)
    refute_received {:packet_sent, %Knockback{unit_id: ^id}, _}

    assert %{pending_map_load: :warp, x: 169, y: 150, stats: %{current_state: %{hp: ^hp}}} =
             get_player_state(holder.pid)

    send(conn, {:sync, self()})
    assert_receive :synced
    refute_received {:holder_packet, %MapMove{}}
    refute_received {:holder_packet, %Knockback{}}
    {holder, conn}
  end

  defp hold_utsusemi(holder_id) do
    :ok =
      StatusInterpreter.apply_status(:player, holder_id, :sc_utsusemi, val1: 1, duration: 60_000)
  end

  defp counter_item(@blinding_item),
    do: item(@blinding_item, [{:bonus, {:add_eff, :sc_blind}, 10_000}])

  defp counter_item(@utsusemi_item), do: item(@utsusemi_item, [when_hit(@utsusemi, 5, 0)])
  defp counter_item(@teleport_item), do: item(@teleport_item, [when_hit(@teleport, 1, 0)])

  defp counter_item(@firebolt_item),
    do: item(@firebolt_item, [when_hit(@firebolt, 1, AutospellForceFlag.id(:target))])

  defp counter_item(@kyrie_item), do: item(@kyrie_item, [when_hit(73, 10, 0)])

  defp counter_item(@splash_item), do: item(@splash_item, [{:bonus, :splash_range, 1}])
  defp counter_item(_item_id), do: nil

  defp when_hit(skill_id, level, force) do
    any_weapon =
      BattleFlags.type_bit(:weapon)
      |> Bitwise.bor(BattleFlags.range_bit(:short))
      |> Bitwise.bor(BattleFlags.range_bit(:long))
      |> Bitwise.bor(BattleFlags.origin_bit(false))
      |> Bitwise.bor(BattleFlags.origin_bit(true))

    {:auto_cast, %{trigger: :when_hit, skill_id: skill_id, flag: any_weapon, force: force}, level,
     1_000}
  end

  defp item(id, on_equip) do
    %ItemDefinition{
      id: id,
      aegis_name: "CICADA_TEST_#{id}",
      name: "Cicada Test #{id}",
      type: :armor,
      locations: [:armor],
      on_equip: on_equip
    }
  end

  defp forward_packets(test_pid) do
    receive do
      {:send, _channel, {_tag, proto}} -> send(test_pid, {:holder_packet, proto})
      {:sync, from} -> send(from, :synced)
      _other -> :ok
    end

    forward_packets(test_pid)
  end

  defp start_session(attrs, items, position, connection_pid \\ nil) do
    character =
      Aesir.Factory.insert(
        :character,
        Map.merge(
          %{
            class: 4,
            base_level: 99,
            job_level: 50,
            dex: 99,
            vit: 1,
            luk: 1,
            hp: 100_000,
            max_hp: 100_000,
            sp: 10_000,
            max_sp: 10_000
          },
          attrs
        )
      )

    for {item_id, equip} <- items do
      {:ok, _row} =
        InventoryPersistence.insert_item(character.id, %{
          nameid: item_id,
          amount: 1,
          identify: 1,
          equip: equip
        })
    end

    session =
      start_player_session(
        character: character,
        map_name: @map,
        position: position,
        connection_pid: connection_pid
      )

    on_exit(fn -> if Process.alive?(session.pid), do: end_player_session(session) end)
    session
  end
end
