defmodule Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandlerActionBlockTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.MoveStop
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup context do
    player = build(:player_state, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(player, self())

    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        x: player.x + Map.get(context, :target_distance, 1),
        y: player.y
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    %{state: build(:session_state, game_state: player), mob: mob}
  end

  test "an attack block drops a queued swing without interrupting a normal walk", %{
    state: state,
    mob: mob
  } do
    player = state.game_state
    path = [{player.x, player.y + 1}, {player.x, player.y + 2}]
    swing = Process.send_after(self(), :pending_swing, 60_000)

    walking = %{
      player
      | action_blocks: 0x002,
        action_state: :moving,
        movement_state: :moving,
        movement_intent: :normal,
        walk_path: path,
        combat_target_id: mob.instance_id,
        continuous_attack_timer: swing
    }

    assert {:noreply, %{game_state: refused}} =
             CombatActionHandler.handle_attack_request(
               %{state | game_state: walking},
               mob.instance_id,
               7
             )

    assert %{
             action_state: :moving,
             movement_state: :moving,
             movement_intent: :normal,
             walk_path: ^path,
             combat_target_id: nil,
             continuous_attack_timer: nil
           } = refused

    assert Process.read_timer(swing) == false
    refute_received {:send, :gameplay, {:move_stop, %MoveStop{}}}
  end

  test "blocking an ongoing auto-attack drops the target without another hit", %{
    state: state,
    mob: %{instance_id: target_id}
  } do
    stub(Combat, :execute_attack, fn _stats, attacker, ^target_id, _opts ->
      send(self(), :hit)
      {:ok, attacker}
    end)

    assert {:noreply,
            %{game_state: %{action_state: :attacking, combat_target_id: ^target_id}} = attacking} =
             CombatActionHandler.handle_attack_request(state, target_id, 7)

    assert_received :hit

    timer = attacking.game_state.continuous_attack_timer

    blocked = %{
      attacking.game_state
      | action_blocks: 0x002,
        last_attack_timestamp: AttackSpeed.current_timestamp() - 60_000
    }

    assert {:noreply, %{game_state: stopped}} =
             CombatActionHandler.handle_auto_attack(%{attacking | game_state: blocked}, target_id)

    refute_received :hit
    assert %{action_state: :idle, combat_target_id: nil, continuous_attack_timer: nil} = stopped
    assert Process.read_timer(timer) == false
  end

  test "blocking a Free Caster's queued swing ends the attack and keeps the cast in flight", %{
    state: state,
    mob: %{instance_id: target_id}
  } do
    reject(&Combat.execute_attack/4)
    cast = %{token: make_ref(), skill_id: 29, skill_level: 1}
    swing = Process.send_after(self(), :pending_swing, 60_000)
    %{game_state: player} = put_in(state.game_state.stats.progression.learned_skills, %{278 => 5})

    caster = %{
      player
      | action_blocks: 0x002,
        action_state: :casting,
        casting: cast,
        combat_target_id: target_id,
        combat_action_type: 7,
        continuous_attack_timer: swing
    }

    assert {:noreply, %{game_state: stopped}} =
             CombatActionHandler.handle_auto_attack(%{state | game_state: caster}, target_id)

    assert %{
             action_state: :casting,
             casting: ^cast,
             combat_target_id: nil,
             continuous_attack_timer: nil
           } = stopped

    assert Process.read_timer(swing) == false
  end

  test "a Free Caster's queued swing at a vanished target keeps the cast in flight", %{
    state: state
  } do
    reject(&Combat.execute_attack/4)
    cast = %{token: make_ref(), skill_id: 29, skill_level: 1}
    vanished_id = System.unique_integer([:positive])
    %{game_state: player} = put_in(state.game_state.stats.progression.learned_skills, %{278 => 5})

    caster = %{
      player
      | action_state: :casting,
        casting: cast,
        combat_target_id: vanished_id,
        combat_action_type: 7
    }

    assert {:noreply, %{game_state: stopped}} =
             CombatActionHandler.handle_auto_attack(%{state | game_state: caster}, vanished_id)

    assert %{action_state: :casting, casting: ^cast, combat_target_id: nil} = stopped
  end

  @tag target_distance: 4
  test "blocking an ongoing pursuit prevents a hit on arrival", %{
    state: state,
    mob: %{instance_id: target_id, x: target_x}
  } do
    stub(MapCache, :get, fn _map -> {:ok, :map_data} end)
    stub(Cell, :traversable?, fn _map, _x, _y -> true end)
    stub(Pathfinding, :rewalk_path, fn _map, _from, to -> {:ok, [to]} end)
    stub(MovementHandler, :handle_request_move, fn s, _x, _y, _opts -> {:noreply, s} end)

    assert {:noreply, %{game_state: %{action_state: :combat_moving} = walking} = approaching} =
             CombatActionHandler.handle_attack_request(state, target_id, 7)

    stub(Combat, :execute_attack, fn _stats, attacker, ^target_id, _opts ->
      send(self(), :hit)
      {:ok, attacker}
    end)

    arrived = %{approaching | game_state: %{walking | x: target_x - 1, action_blocks: 0x002}}

    assert {:noreply, %{game_state: stopped}} =
             CombatActionHandler.handle_reached_attack_position(arrived)

    refute_received :hit
    assert %{action_state: :idle, combat_target_id: nil, continuous_attack_timer: nil} = stopped
  end
end
