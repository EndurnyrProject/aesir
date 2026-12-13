defmodule Aesir.ZoneServer.Unit.Player.Handlers.CombatActionPermissionsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "an attack order and resumed chase refuse a PvM-banned monster before pathfinding" do
    player = build(:player_state, combat_bans: MapSet.new([:pvm]))
    :ok = UnitRegistry.register_player(player, self())

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        x: player.x + 4,
        y: player.y
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    state = build(:session_state, game_state: player)
    stub(MapCache, :get, fn _map -> flunk("refused target reached combat pathfinding") end)

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_attack_request(state, mob.instance_id, 7)

    chasing = %{player | combat_target_id: mob.instance_id, combat_action_type: 7}

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_auto_attack(
               %{state | game_state: %{chasing | action_state: :attacking}},
               mob.instance_id
             )

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_reached_attack_position(%{
               state
               | game_state: %{chasing | action_state: :combat_moving}
             })
  end

  test "an attack order, the auto-attack loop and arrival refuse a player playing dead" do
    player = build(:player_state)
    :ok = UnitRegistry.register_player(player, self())
    target = build(:player_state, x: player.x + 4, y: player.y)
    :ok = UnitRegistry.register_player(target, self())
    :ok = SpatialIndex.add_unit(:player, target.character_id, target.x, target.y, target.map_name)
    :ok = StatusStorage.apply_status(:player, target.character_id, :sc_trickdead, [])
    state = build(:session_state, game_state: player)
    stub(MapCache, :get, fn _map -> flunk("refused target reached combat pathfinding") end)

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_attack_request(state, target.character_id, 7)

    chasing = %{player | combat_target_id: target.character_id, combat_action_type: 7}

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_auto_attack(
               %{state | game_state: %{chasing | action_state: :attacking}},
               target.character_id
             )

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_reached_attack_position(%{
               state
               | game_state: %{chasing | action_state: :combat_moving}
             })
  end

  test "retargeting an immune player during the swing cooldown drops the old target and its swing" do
    immune = build(:player_state, attack_immune: true)
    :ok = UnitRegistry.register_player(immune, self())
    :ok = SpatialIndex.add_unit(:player, immune.character_id, immune.x, immune.y, immune.map_name)
    pending_swing = Process.send_after(self(), :old_swing, 60_000)

    attacking =
      build(:player_state,
        action_state: :attacking,
        combat_target_id: System.unique_integer([:positive]),
        combat_action_type: 7,
        continuous_attack_timer: pending_swing,
        last_attack_timestamp: AttackSpeed.current_timestamp()
      )

    :ok = UnitRegistry.register_player(attacking, self())

    assert {:noreply, %{game_state: refused}} =
             CombatActionHandler.handle_attack_request(
               build(:session_state, game_state: attacking),
               immune.character_id,
               7
             )

    assert %{action_state: :idle, combat_target_id: nil, continuous_attack_timer: nil} = refused
    assert Process.read_timer(pending_swing) == false
  end

  test "arriving at the attack position refuses a summon whose owner turned immune mid-approach" do
    owner = build(:player_state)
    :ok = UnitRegistry.register_player(owner, self())
    player = build(:player_state)
    :ok = UnitRegistry.register_player(player, self())

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        owner_player_id: owner.character_id,
        x: player.x + 4,
        y: player.y
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    stub(MapCache, :get, fn _map -> {:ok, :map_data} end)
    stub(Cell, :traversable?, fn _map, _x, _y -> true end)
    stub(Pathfinding, :rewalk_path, fn _map, _from, to -> {:ok, [to]} end)
    stub(MovementHandler, :handle_request_move, fn s, _x, _y, _opts -> {:noreply, s} end)

    assert {:noreply, %{game_state: %{action_state: :combat_moving} = walking} = approaching} =
             CombatActionHandler.handle_attack_request(
               build(:session_state, game_state: player),
               mob.instance_id,
               7
             )

    :ok = UnitRegistry.put_combat_flags(owner.character_id, self(), MapSet.new([:immune]))
    reject(&Combat.execute_attack/4)
    arrived = %{approaching | game_state: %{walking | x: mob.x - 1}}

    assert {:noreply, %{game_state: %{action_state: :idle, combat_target_id: nil}}} =
             CombatActionHandler.handle_reached_attack_position(arrived)
  end
end
