defmodule Aesir.ZoneServer.Mmo.StatusTransferTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Kaahi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Knowledge
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    Process.put({StatusTickManager, :server}, self())
    :ok
  end

  test "late tick cannot resurrect an exported status" do
    player = build(:player_state, stats: %{combat_stats: %CombatStats{}})
    id = player.character_id
    :ok = UnitRegistry.register_player(player, self())

    :ok =
      StatusStorage.apply_status(:player, id, :sc_blessing,
        tick: 20_000,
        first_tick: 10_000,
        duration: 60_000
      )

    held = StatusStorage.get_status(:player, id, :sc_blessing)
    writer = self()

    :ok =
      StatusStorage.update_status(:player, id, :sc_blessing, fn entry ->
        send(writer, {:moved, StatusStorage.export_unit(:player, id)})
        %{entry | tick_count: 9}
      end)

    assert_received {:moved, export}
    refute StatusStorage.get_status(:player, id, :sc_blessing)
    refute StatusStorage.replace_status_if_current(:player, id, :sc_blessing, held, held)
    refute StatusStorage.remove_status_if_current(:player, id, :sc_blessing, held)
    :ok = StatusStorage.import_unit(export)
    assert ^held = StatusStorage.get_status(:player, id, :sc_blessing)
    assert_received {:"$gen_cast", {:arm, :player, ^id, ^held} = arm}
    {:noreply, state} = StatusTickManager.handle_cast(arm, %StatusTickManager.State{})
    timer = {:status_timer, {:player, id, :sc_blessing}, held.generation, held.next_tick_at}
    {:noreply, state} = StatusTickManager.handle_info(timer, state)
    {:noreply, _} = StatusTickManager.handle_info(timer, state)
    ticked = StatusStorage.get_status(:player, id, :sc_blessing)
    assert ticked.tick_count == 1
    assert ticked.next_tick_at == held.next_tick_at + 20_000
    :ok = StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5)
    refute StatusStorage.replace_status_if_current(:player, id, :sc_blessing, ticked, held)
    assert %{val1: 5, tick_count: 0} = StatusStorage.get_status(:player, id, :sc_blessing)
  end

  test "an old timer for a reused unit id cannot suppress the imported deadline" do
    for _ <- 1..3, do: StatusStorage.apply_status(:homunculus, 10, :sc_blessing, duration: 60_000)
    old = StatusStorage.get_status(:homunculus, 10, :sc_blessing)

    {:noreply, state} =
      StatusTickManager.handle_cast({:arm, :homunculus, 10, old}, %StatusTickManager.State{})

    :ok = StatusStorage.clear_unit_statuses(:homunculus, 10)
    :ok = StatusStorage.apply_status(:homunculus, 11, :sc_blessing, duration: 5_000)

    :ok =
      :homunculus
      |> StatusStorage.export_unit(11)
      |> StatusStorage.rekey_unit(%{11 => 10})
      |> StatusStorage.import_unit()

    assert_received {:"$gen_cast", {:arm, :homunculus, 10, current} = arm}
    {:noreply, state} = StatusTickManager.handle_cast(arm, state)
    assert {_, generation, deadline} = state.timers[{:homunculus, 10, :sc_blessing}]
    assert {generation, deadline} == {current.generation, current.expires_at}
  end

  test "a queued heal survives transfer but not replacement" do
    :ok = StatusStorage.apply_status(:player, 1, :sc_kaahi, val2: 200, val3: 5)
    held = StatusStorage.get_status(:player, 1, :sc_kaahi)
    vitals = %{hp: 100, max_hp: 500, sp: 20}
    :ok = :player |> StatusStorage.export_unit(1) |> StatusStorage.import_unit()
    assert {:paid, 15, 200} = Kaahi.settle({:player, 1}, held.generation, vitals)
    :ok = StatusStorage.apply_status(:player, 1, :sc_kaahi, val2: 400, val3: 10)
    assert :unpaid = Kaahi.settle({:player, 1}, held.generation, vitals)
  end

  test "a Knowledge restart outranks imported applications and retains their lineage" do
    :ok = StatusStorage.apply_status(:player, 1, :sc_knowledge)
    :ok = StatusStorage.apply_status(:player, 1, :sc_knowledge)
    held = StatusStorage.get_status(:player, 1, :sc_knowledge)
    assert held.replaced_generation > 0
    :ok = :player |> StatusStorage.export_unit(1) |> StatusStorage.import_unit()
    assert ^held = StatusStorage.get_status(:player, 1, :sc_knowledge)
    :ok = Knowledge.warp(1)
    renewed = StatusStorage.get_status(:player, 1, :sc_knowledge)
    assert renewed.generation > held.generation
    assert renewed.replaced_generation == held.generation
  end

  test "empty exports retain a target's sequence even after its final status ends" do
    :ok = :player |> StatusStorage.export_unit(3) |> StatusStorage.import_unit()
    assert StatusStorage.next_generation(:player, 3) == 1
    assert StatusStorage.next_generation(:player, 4) == 1
    mark = StatusStorage.next_generation(:player, 3)
    moved = StatusStorage.export_unit(:player, 3)
    assert StatusStorage.next_generation(:player, 3) == 1
    :ok = StatusStorage.import_unit(moved)
    assert StatusStorage.next_generation(:player, 3) > mark
  end

  test "companion ids change on their rows, counters and references, never unrelated sources" do
    ids = %{10 => 20, 11 => 21}

    for {type, id} <- [player: 1, homunculus: 10, pet: 11] do
      :ok =
        StatusStorage.apply_status(type, id, :sc_blessing,
          caster_id: 10,
          source_type: :homunculus
        )

      :ok = StatusStorage.apply_status(type, id, :sc_agiup, caster_id: 99, source_type: :player)
      :ok = StatusStorage.put_endure_tick(type, id, 42)
      :ok = StatusStorage.note_last_effect(type, id, :sc_stun, 10)
      assert 1 = StatusStorage.increment_storm_gust_counter(type, id)
      export = StatusStorage.export_unit(type, id)
      assert [] = StatusStorage.get_unit_statuses(type, id)
      refute StatusStorage.endure_tick(type, id)
      refute StatusStorage.last_effect(type, id, 11)
      assert 0 = StatusStorage.storm_gust_counter(type, id)
      :ok = export |> StatusStorage.rekey_unit(ids) |> StatusStorage.import_unit()
      target = Map.get(ids, id, id)
      assert %{source_id: 20} = StatusStorage.get_status(type, target, :sc_blessing)
      assert %{source_id: 99} = StatusStorage.get_status(type, target, :sc_agiup)
      assert 42 = StatusStorage.endure_tick(type, target)
      assert :sc_stun = StatusStorage.last_effect(type, target, 11)
      assert 1 = StatusStorage.storm_gust_counter(type, target)
      assert StatusStorage.next_generation(type, target) > 2
    end
  end
end
