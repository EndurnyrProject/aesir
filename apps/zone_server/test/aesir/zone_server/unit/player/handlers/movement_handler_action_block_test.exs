defmodule Aesir.ZoneServer.Unit.Player.Handlers.MovementHandlerActionBlockTest do
  @moduledoc """
  The move block: a blocked player's walk requests and approach walks start no
  walk and send nothing, a walk under way and a cast in flight go on, and
  Running can neither start nor run.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.CastCancel
  alias Aesir.Net.SelfMove
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkRun
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Pathfinding
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @move 0x001
  @storm_gust_id 89

  setup :set_mimic_from_context

  describe "a walk request" do
    setup :stub_walk_world

    test "a standing blocked player starts no walk and is sent nothing" do
      {:noreply, refused} = MovementHandler.handle_request_move(blocked(idle_state()), 51, 50)

      assert refused.game_state.movement_state == :standing
      assert refused.game_state.walk_path == []
      refute_received {:send, _channel, _message}
    end

    test "a player blocked mid-walk keeps its walk, with no redirect and nothing sent" do
      {:noreply, walking} = MovementHandler.handle_request_move(idle_state(), 52, 50)

      assert walking.game_state.movement_state == :moving
      assert List.last(walking.game_state.walk_path) == {52, 50}
      assert_received {:send, :gameplay, {:self_move, %SelfMove{dst_x: 52, dst_y: 50}}}

      walking = blocked(walking)

      {:noreply, refused} = MovementHandler.handle_request_move(walking, 51, 52)

      assert refused.game_state.walk_path == walking.game_state.walk_path
      assert refused.game_state.pending_step == walking.game_state.pending_step
      assert refused.game_state.walk_target == nil
      refute_received {:send, _channel, _message}
    end

    test "a blocked caster without Free Cast keeps its cast and cast timer" do
      test_pid = self()
      stub(Broadcast, :to_player, fn _id, packet -> send(test_pid, {:to_player, packet}) end)
      state = blocked(casting_state())
      context = state.game_state.casting

      {:noreply, refused} = MovementHandler.handle_request_move(state, 51, 50)

      assert refused.game_state.casting == context
      assert refused.game_state.action_state == :casting
      assert is_integer(Process.read_timer(context.timer_ref))
      refute_received {:to_player, %CastCancel{}}
    end

    test "a delayed walk of a blocked player starts no walk" do
      {:noreply, refused} = MovementHandler.handle_delayed_walk(blocked(idle_state()), 51, 50)

      assert refused.game_state.movement_state == :standing
      assert refused.game_state.walk_path == []
    end

    test "an attack approach of a blocked player starts no walk and keeps its target" do
      stub(Interpreter, :can_attack?, fn _type, _id -> true end)
      stub(Stats, :weapon_type, fn _equipment -> :dagger end)

      stub(SpatialIndex, :get_unit_position, fn
        :player, 2000 -> {:error, :not_found}
        :mob, 2000 -> {:ok, {54, 54, "prontera"}}
      end)

      stub(SpatialIndex, :get_all_units_in_range, fn _map, _x, _y, _r -> [] end)
      stub(Pathfinding, :rewalk_path, fn _map, _from, to -> {:ok, [to]} end)

      game_state = %PlayerState{
        character_id: 1,
        x: 50,
        y: 50,
        map_name: "prontera",
        movement_state: :standing,
        walk_path: [],
        action_state: :idle,
        last_attack_timestamp: 0,
        act_delay_until: 0,
        combat_action_type: 7,
        action_blocks: @move,
        stats: %{derived_stats: %{aspd: 150}, equipment: %Equipment{}}
      }

      {:noreply, refused} =
        CombatActionHandler.handle_attack_request(
          %{game_state: game_state, connection_pid: self()},
          2000,
          7
        )

      assert refused.game_state.movement_state == :standing
      assert refused.game_state.walk_path == []
      assert refused.game_state.combat_target_id == 2000
      refute_received {:send, _channel, _message}
    end
  end

  describe "Running" do
    setup :setup_ets_tables

    setup do
      :ets.insert(EtsTable.table_for(:map_cache), {"tkrun", MapData.new("tkrun", 40, 40)})
      :ok
    end

    test "the Running cast of a blocked player fails" do
      player = %{runner() | action_blocks: @move}

      assert {:error, :skill_failed} = TkRun.begin_attempt(player, :self, 7, TkRun.definition())
    end

    test "a blocked player holding Running walks nothing and loses Running" do
      player = runner()
      {:ok, _caster} = TkRun.cast(player, :self, 7, TkRun.definition())
      assert_received {:"$gen_cast", {:movement, :run}}

      session = build(:session_state, game_state: %{player | action_blocks: @move})
      {:noreply, refused} = MovementHandler.handle_run(session)

      assert refused.game_state.movement_state == :standing
      refute StatusStorage.has_status?(:player, player.character_id, :sc_run)
    end
  end

  defp stub_walk_world(_context) do
    stub(MapCache, :get, fn "prontera" -> {:ok, %{width: 200, height: 200}} end)
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)
    stub(Cell, :step_traversable?, fn "prontera", _from, _to -> true end)

    paths = fn
      _map, {50, 50}, {52, 50} -> {:ok, [{51, 50}, {52, 50}]}
      _map, {50, 50}, {51, 52} -> {:ok, [{50, 51}, {51, 52}]}
      _map, _from, to -> {:ok, [to]}
    end

    stub(Pathfinding, :walk_path, paths)
    stub(SpatialIndex, :get_visible_players, fn _ -> [] end)
    stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
    stub(SpatialIndex, :get_units_in_range, fn _type, _, _, _, _ -> [] end)
    stub(Broadcast, :to_player, fn _, _ -> :ok end)
    stub(Broadcast, :to_players, fn _, _, _ -> :ok end)
    stub(Broadcast, :to_in_range, fn _, _, _, _, _, _ -> :ok end)
    stub(Warps, :for_map, fn _ -> :error end)
    stub(Interpreter, :can_move?, fn _type, _id -> true end)
    stub(Interpreter, :on_movement_intent, fn _type, _id, _position -> :unchanged end)
    stub(StatusManager, :recalculate_after_status_change, fn state -> state end)
    stub(SkillUnit, :in_range, fn _map, _x, _y, _range, _observer_id, _party_id -> [] end)
    stub(Storage, :get_groups_at_cell, fn _map, _x, _y -> [] end)
    stub(Movement, :set_position, fn _type, _id, _state, _map -> :ok end)
    stub(SkillUnitManager, :sync_view, fn _observer_id, _enter, _leave -> MapSet.new() end)
    :ok
  end

  defp blocked(%{game_state: game_state} = state),
    do: %{state | game_state: %{game_state | action_blocks: @move}}

  defp idle_state do
    %{game_state: %{PlayerState.new(character()) | pending_map_load: nil}, connection_pid: self()}
  end

  defp casting_state do
    base = PlayerState.new(character())
    learned = %{@storm_gust_id => 10}

    stats =
      put_in(base.stats, [Access.key!(:progression), Access.key!(:learned_skills)], learned)

    now = System.monotonic_time(:millisecond)

    context = %{
      skill_id: @storm_gust_id,
      skill_level: 10,
      target: {:ground, 60, 60},
      element: :water,
      started_at: now,
      fixed_until: now + 60_000,
      total_until: now + 60_000,
      timer_ref: Process.send_after(self(), {:cast_complete, make_ref()}, 60_000),
      token: make_ref(),
      interruptible: true,
      combat_target_id: nil
    }

    {:ok, casting} = PlayerState.transition_to(%{base | stats: stats}, :casting, context)
    %{game_state: casting, connection_pid: self()}
  end

  defp runner do
    player =
      build(:player_state,
        map_name: "tkrun",
        x: 10,
        y: 10,
        dir: 6,
        walk_speed: 150,
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
          progression: %{base_level: 99, job_level: 50, job_id: 4046, learned_skills: %{411 => 7}},
          equipment: %{right_hand: nil, left_hand: nil}
        }
      )

    stats = Calculator.calculate_stats(player.stats, player.character_id)
    stats = put_in(stats.current_state.sp, stats.derived_stats.max_sp)
    player = %{player | stats: stats}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, "tkrun")
    player
  end

  defp character do
    %Character{
      id: 1,
      account_id: 100,
      name: "Blocked",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 1,
      job_level: 1,
      class: 0
    }
  end
end
