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
  alias Aesir.Net.Knockback
  alias Aesir.Net.MapMove
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.AutospellForceFlag
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence

  @map "prontera"
  @armor 16
  @right_hand 2
  @left_hand 32
  @knife 1_201
  @blinding_item 990_260
  @utsusemi_item 990_261
  @teleport_item 990_262
  @firebolt_item 990_263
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
