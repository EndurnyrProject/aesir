defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.RunningTest do
  @moduledoc """
  TaeKwon Running (TK_RUN): the run walk, its collision, how it ends, Spurt,
  and the unarmed ATK the Running level adds.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.MoveStop
  alias Aesir.Net.StatusChange
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.Endure
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRunning, as: Running
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkCounter
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkDownkick
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkRun
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkStormkick
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkTurnkick
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Spurt
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @map "tkrun"
  @book 1550
  @taekwon 4046
  @star_gladiator 4047
  @east 6
  @north 0

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    :ok
  end

  describe "the run walk" do
    test "runs up to 14 cells toward the facing it started with, then on from its end" do
      state = start_run(runner(level: 7, dir: @east))

      assert state.game_state.walk_path == for(x <- 11..24, do: {x, 10})
      assert %{val4: 1} = StatusStorage.get_status(:player, id(state), :sc_run)

      # The player turns before the run ends; the next run keeps the start facing.
      arrived = %{state.game_state | x: 23, walk_path: [{24, 10}], dir: @north}
      {:noreply, running} = MovementHandler.handle_movement_tick(%{state | game_state: arrived})

      assert {running.game_state.x, running.game_state.y} == {24, 10}
      assert running.game_state.walk_path == for(x <- 25..38, do: {x, 10})
    end

    test "a player, a monster, a shown NPC or a wall ends the run before it" do
      for {blocker, path_end} <- [player: 13, mob: 14, npc: 15, wall: 16] do
        player = runner(level: 7, dir: @east)
        block(blocker, path_end + 1)
        state = start_run(player)

        assert List.last(state.game_state.walk_path) == {path_end, 10}, "#{blocker}"
        clear_world(player, blocker, path_end + 1)
      end
    end

    test "a hidden NPC does not end the run" do
      placement = build(:npc_placement, map: @map, x: 13, y: 10)

      stub(NpcRegistry, :entries_at, fn
        @map, 13, 10 -> [{__MODULE__, placement}]
        _map, _x, _y -> []
      end)

      stub(NpcSession, :hidden?, fn _gid -> true end)

      state = start_run(runner(level: 7, dir: @east))

      assert List.last(state.game_state.walk_path) == {24, 10}
    end

    test "a collision blows the runner back 4 cells from its facing, with no Spurt" do
      test_pid = self()

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
        send(test_pid, {:area, packet})
        :ok
      end)

      state = start_run(runner(level: 7, dir: @east))
      mob(9801, 26, 10)
      old_step = state.game_state.pending_step

      arrived = %{state.game_state | x: 23, walk_path: [{24, 10}]}
      {:noreply, bounced} = MovementHandler.handle_movement_tick(%{state | game_state: arrived})

      assert {bounced.game_state.x, bounced.game_state.y} == {20, 10}
      assert bounced.game_state.movement_state == :standing
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
      refute StatusStorage.has_status?(:player, id(state), :sc_spurt)
      assert_received {:area, %StatusChange{efst: 134, on: true}}
      assert_received {:area, %StatusChange{efst: 134, on: false}}

      # The stopped walk's step timer takes no step.
      {_due, _duration, timer} = old_step
      assert {:noreply, ^bounced} = MovementHandler.handle_step(timer, bounced)
    end

    test "the blow goes against the facing and stops at a wall" do
      wall(10, 7)
      mob(9802, 10, 12)

      {:noreply, bounced} = runner(level: 7, dir: @north) |> session() |> run_now()

      assert {bounced.game_state.x, bounced.game_state.y} == {10, 8}
    end

    test "a Running ended elsewhere stops the run walk on its cell, before its notice" do
      state = start_run(runner(level: 7, dir: @east))
      %{generation: generation} = StatusStorage.get_status(:player, id(state), :sc_run)

      Task.await(Task.async(fn -> Interpreter.remove_status(:player, id(state), :sc_run) end))
      {:noreply, stopped} = MovementHandler.handle_movement_tick(state)

      assert {stopped.game_state.x, stopped.game_state.movement_state} == {10, :standing}
      assert_received {:send, :gameplay, {:move_stop, %MoveStop{x: 10, y: 10}}}
      assert_received {:"$gen_cast", {:movement, {:run_ended, ^generation}}}
      assert {:noreply, ^stopped} = MovementHandler.handle_run_ended(stopped, generation)
    end

    test "a walk delay leaves the run going; Running restarts after it only once lost" do
      state = start_run(runner(level: 7, dir: @east))
      %{generation: generation} = StatusStorage.get_status(:player, id(state), :sc_run)

      {:noreply, delayed} = MovementHandler.handle_walk_delay(state, 5)

      assert delayed.game_state.walk_path == state.game_state.walk_path
      assert_receive {:movement, :resume_run}
      MovementHandler.handle_resume_run(delayed)
      assert %{generation: ^generation} = StatusStorage.get_status(:player, id(state), :sc_run)

      :ok = Interpreter.remove_status(:player, id(state), :sc_run)
      MovementHandler.handle_resume_run(delayed)

      assert %{val1: 0} = StatusStorage.get_status(:player, id(state), :sc_run)
      assert_received {:"$gen_cast", {:movement, :run}}
    end

    test "a 1 ms walk delay stops the run, as any stop does" do
      state = start_run(runner(level: 7, dir: @east))

      {:noreply, stopped} = MovementHandler.handle_walk_delay(state, 1)

      assert stopped.game_state.movement_state == :standing
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
      assert StatusStorage.has_status?(:player, id(state), :sc_spurt)
    end

    test "a push a wall shortens to nothing still stops the run" do
      wall(9, 10)
      state = start_run(runner(level: 7, dir: @east))
      stamp = {@map, state.game_state.deferred_epoch}
      remembered = %{state | step_action: %{skill_id: 419}}

      {:noreply, pushed} = MovementHandler.handle_blow(stamp, {11, 10}, 3, [], remembered)

      assert {pushed.game_state.x, pushed.game_state.movement_state} == {10, :standing}
      assert pushed.step_action == nil
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
      assert StatusStorage.has_status?(:player, id(state), :sc_spurt)
    end

    test "a caster's push a wall keeps on the runner's cell still stops the run" do
      state = start_run(runner(level: 7, dir: @east))
      remembered = %{state | step_action: %{skill_id: 419}}

      {:noreply, pushed} = MovementHandler.handle_knockback(10, 10, @map, 10, 10, remembered)

      assert {pushed.game_state.x, pushed.game_state.movement_state} == {10, :standing}
      assert pushed.step_action == nil
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
    end

    test "a walk request is ignored while running" do
      state = start_run(runner(level: 7, dir: @east))

      assert MovementHandler.handle_walk_request(state, 5, 5) == {:noreply, state}
    end

    test "damage never stops a runner and shows no endure" do
      player = runner(level: 7, dir: @east)
      start_run(player)

      assert Endure.holds?(:player, player.character_id, player, false)
      refute Endure.holds?(:player, player.character_id, player, true)
    end
  end

  describe "ending Running" do
    test "a deliberate stop within a second at level 7, unarmed, grants Spurt" do
      state = start_run(runner(level: 7, dir: @east))
      %{generation: generation} = StatusStorage.get_status(:player, id(state), :sc_run)

      assert {:ok, _caster} = TkRun.cast(state.game_state, :self, 7, TkRun.definition())

      assert %{val1: 7} = spurt = StatusStorage.get_status(:player, id(state), :sc_spurt)
      assert spurt.expires_at - spurt.started_at == 150_000
      assert Spurt.modifiers(spurt, %{}) == %{str: 10}

      {:noreply, stopped} = MovementHandler.handle_run_ended(state, generation)
      assert {stopped.game_state.x, stopped.game_state.movement_state} == {10, :standing}
    end

    test "no Spurt below level 7, after a second, while armed, or before running" do
      stub(ItemManagement, :get_item_by_id, fn @book ->
        {:ok, build(:item_definition, type: :weapon, subtype: :book)}
      end)

      cases = [
        level_6: fn -> start_run(runner(level: 6, dir: @east)) end,
        late: fn ->
          state = start_run(runner(level: 7, dir: @east))
          :ok = age_run(id(state), 1_001)
          state
        end,
        armed: fn ->
          start_run(runner(level: 7, dir: @east, right_hand: @book, job_id: @star_gladiator))
        end,
        never_ran: fn ->
          player = runner(level: 7, dir: @east)
          {:ok, _caster} = TkRun.cast(player, :self, 7, TkRun.definition())
          session(player)
        end
      ]

      for {label, arrange} <- cases do
        state = arrange.()
        {:ok, _caster} = TkRun.cast(state.game_state, :self, 7, TkRun.definition())

        refute StatusStorage.has_status?(:player, id(state), :sc_run), "#{label}"
        refute StatusStorage.has_status?(:player, id(state), :sc_spurt), "#{label}"
      end
    end

    test "a forced stop ends Running as a deliberate stop does" do
      state = start_run(runner(level: 7, dir: @east))

      {:noreply, stopped} = MovementHandler.handle_force_stop(state)

      assert stopped.game_state.movement_state == :standing
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
      assert StatusStorage.has_status?(:player, id(state), :sc_spurt)
      # The stats the player acts with next already count Spurt.
      assert PlayerStats.get_status_modifier(stopped.game_state.stats, :str) == 10
    end

    test "a kick stops the run at its cast end with Spurt counted; Running keeps the walk" do
      state = start_run(runner(level: 7, dir: @east))

      assert MovementHandler.stop_at_cast_end(state.game_state, TkRun.definition()) ==
               state.game_state

      kicked = MovementHandler.stop_at_cast_end(state.game_state, TkStormkick.definition())

      assert kicked.movement_state == :standing
      assert kicked.running == nil
      refute StatusStorage.has_status?(:player, id(state), :sc_run)
      assert PlayerStats.get_status_modifier(kicked.stats, :str) == 10
    end
  end

  describe "the Running cast" do
    test "starting needs a caster that can move" do
      definition = TkRun.definition()
      player = runner(level: 7, dir: @east)
      delayed = %{player | walk_delay_until: System.monotonic_time(:millisecond) + 5_000}

      assert {:ok, ^player} = TkRun.begin_attempt(player, :self, 7, definition)
      assert {:error, :skill_failed} = TkRun.begin_attempt(delayed, :self, 7, definition)

      assert {:error, :skill_failed} =
               TkRun.begin_attempt(%{player | action_state: :sitting}, :self, 7, definition)
    end

    @tag game_mode: :renewal
    test "a renewal start casts 3 s fixed plus the DEX-scaled 3 s" do
      player = runner(level: 1, dir: @east)

      # DEX 7 (1 + 6 job bonus), INT 1:
      # 3000 * (1 - sqrt((2 * 7 + 1) / 530)) truncated, plus 3000 fixed.
      assert {:casting, _caster, %{fixed: 3_000, total: 5_495}} =
               SkillInterpreter.begin_cast(player, 411, 1, :self)
    end

    @tag game_mode: :pre_renewal
    test "a classic start casts 6 s scaled by DEX" do
      player = runner(level: 1, dir: @east)

      # 6000 * (150 - 7 DEX) / 150, DEX 1 plus the 6 job bonus.
      assert {:casting, _caster, %{fixed: 0, total: 5_720}} =
               SkillInterpreter.begin_cast(player, 411, 1, :self)
    end

    test "ending Running is an instant cast that spends no SP" do
      player = runner(level: 1, dir: @east)
      {:ok, _caster} = TkRun.cast(player, :self, 1, TkRun.definition())

      assert {:instant, ended} = SkillInterpreter.begin_cast(player, 411, 1, :self)

      assert ended.stats.current_state.sp == player.stats.current_state.sp
      refute StatusStorage.has_status?(:player, player.character_id, :sc_run)
    end

    test "takes the mode's cast table to start and no cast at all to end" do
      player = runner(level: 7, dir: @east)
      renewal = TkRun.definition(:renewal)
      classic = TkRun.definition(:pre_renewal)

      assert %{cast_time: 3_000, fixed_cast_time: 3_000} =
               TkRun.dynamic_cast_time(player, :self, 1, renewal)

      assert %{cast_time: 100, fixed_cast_time: 1_000} =
               TkRun.dynamic_cast_time(player, :self, 5, renewal)

      assert %{cast_time: 6_000, fixed_cast_time: 0} =
               TkRun.dynamic_cast_time(player, :self, 1, classic)

      {:ok, _caster} = TkRun.cast(player, :self, 1, TkRun.definition())

      for definition <- [renewal, classic] do
        assert %{cast_time: -1, fixed_cast_time: 0} =
                 TkRun.dynamic_cast_time(player, :self, 1, definition)
      end
    end
  end

  describe "unarmed ATK" do
    setup do
      stub(ItemManagement, :get_item_by_id, fn @book ->
        {:ok, build(:item_definition, type: :weapon, subtype: :book)}
      end)

      :ok
    end

    test "each Running level adds 10 ATK to an unarmed hand's masteries only" do
      unarmed = runner(level: 5, dir: @east)
      armed = runner(level: 5, dir: @east, right_hand: @book, job_id: @star_gladiator)

      # The calculated snapshot the damage pipeline reads, for each hand.
      assert %{weapon_mastery_atk: 50, left_weapon_mastery_atk: 50} =
               unarmed.stats.combat_stats.physical_attack

      assert %{weapon_mastery_atk: 0} = armed.stats.combat_stats.physical_attack
    end

    test "a stance kick gets 10 ATK per Running level with both hands unarmed only" do
      assert Running.kick_atk(runner(level: 5, dir: @east)) == 50

      assert Running.kick_atk(
               runner(level: 5, dir: @east, right_hand: @book, job_id: @star_gladiator)
             ) == 0

      assert Running.kick_atk(
               runner(level: 5, dir: @east, left_hand: @book, job_id: @star_gladiator)
             ) == 0

      assert Running.kick_atk(build(:mob_state)) == 0
    end

    test "single-target and splash kicks pass it to the damage calculation" do
      test_pid = self()
      player = runner(level: 5, dir: @east)
      mob(9803, 12, 10)

      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

      stub(DamageCalculator, :calculate_damage, fn _source, _target, opts ->
        send(test_pid, {:late_atk, opts[:skill_id], opts[:late_atk_bonus]})
        {:ok, %{damage: 10, is_critical: false}}
      end)

      target = {:unit, {:mob, 9803}}

      for kick <- [TkStormkick, TkDownkick, TkTurnkick, TkCounter] do
        kick.cast(player, target, 1, kick.definition())
      end

      assert_received {:late_atk, 413, 50}
      assert_received {:late_atk, 415, 50}
      assert_received {:late_atk, 417, 50}
      assert_received {:late_atk, 419, 50}
    end
  end

  describe "the kick ATK's stage" do
    setup do
      stub(ModifierCalculator, :get_all_modifiers, fn _, _ -> %{} end)
      stub(ModifierCalculator, :get_battle_modifiers, fn _, _ -> %{} end)
      :ok
    end

    @tag game_mode: :renewal
    test "renewal adds it after the critical bonus, a fled kick included" do
      attacker = build(:player_combatant, luk: 0, flat_atk: 100)

      assert damage(attacker, force_crit: true, late_atk_bonus: 70) -
               damage(attacker, force_crit: true) == 70

      assert fled(attacker, late_atk_bonus: 70) == 70
    end

    @tag game_mode: :pre_renewal
    test "classic adds it before the attacker's cards, a fled kick included" do
      attacker = build(:player_combatant, luk: 0, flat_atk: 100)
      carded = %{attacker | equip_modifiers: %{{:addrace, :all} => 100}}

      assert damage(carded, late_atk_bonus: 70) - damage(carded, []) == 140
      assert fled(attacker, late_atk_bonus: 70) == 70
    end
  end

  defp runner(opts) do
    level = Keyword.fetch!(opts, :level)

    player =
      build(:player_state,
        map_name: @map,
        x: 10,
        y: 10,
        dir: Keyword.fetch!(opts, :dir),
        walk_speed: 150,
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
          progression: %{
            base_level: 99,
            job_level: 50,
            job_id: Keyword.get(opts, :job_id, @taekwon),
            learned_skills: %{411 => level}
          },
          equipment: %{
            right_hand: Keyword.get(opts, :right_hand),
            left_hand: Keyword.get(opts, :left_hand)
          }
        }
      )

    # Stats as a live session holds them: calculated, SP full.
    stats = Calculator.calculate_stats(player.stats, player.character_id)
    stats = put_in(stats.current_state.sp, stats.derived_stats.max_sp)
    player = %{player | stats: stats}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, @map)
    player
  end

  defp session(player), do: build(:session_state, game_state: player)

  # Casts Running and lets the session start the run it asks for.
  defp start_run(player) do
    {:ok, _caster} = TkRun.cast(player, :self, level(player), TkRun.definition())
    {:noreply, state} = player |> session() |> run_now()
    state
  end

  defp run_now(state) do
    unless StatusStorage.has_status?(:player, state.game_state.character_id, :sc_run) do
      {:ok, _caster} =
        TkRun.cast(state.game_state, :self, level(state.game_state), TkRun.definition())
    end

    assert_received {:"$gen_cast", {:movement, :run}}
    MovementHandler.handle_run(state)
  end

  defp level(player), do: PlayerStats.skill_level(player.stats, 411)
  defp id(state), do: state.game_state.character_id

  defp age_run(id, ms),
    do: StatusStorage.update_status(:player, id, :sc_run, &%{&1 | started_at: &1.started_at - ms})

  defp block(:player, x) do
    other = build(:player_state, map_name: @map, x: x, y: 10)
    SpatialIndex.add_player(other.character_id, x, 10, @map)
  end

  defp block(:mob, x), do: mob(9800, x, 10)

  defp block(:npc, x) do
    placement = build(:npc_placement, map: @map, x: x, y: 10)

    stub(NpcRegistry, :entries_at, fn
      @map, ^x, 10 -> [{__MODULE__, placement}]
      _, _, _ -> []
    end)
  end

  defp block(:wall, x), do: wall(x, 10)

  defp clear_world(player, blocker, x) do
    StatusStorage.clear_unit_statuses(:player, player.character_id)
    SpatialIndex.remove_player(player.character_id)

    case blocker do
      :player -> SpatialIndex.units_in_cell(@map, x, 10) |> Enum.each(&remove_unit/1)
      :mob -> SpatialIndex.remove_unit(:mob, 9800)
      :npc -> stub(NpcRegistry, :entries_at, fn _, _, _ -> [] end)
      :wall -> :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    end
  end

  defp remove_unit({:player, id}), do: SpatialIndex.remove_player(id)
  defp remove_unit(_unit), do: :ok

  defp mob(id, x, y) do
    mob = build(:mob_state, instance_id: id, x: x, y: y, map_name: @map) |> TestMob.publish()
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
  end

  defp wall(x, y) do
    [{@map, map}] = :ets.lookup(EtsTable.table_for(:map_cache), @map)

    :ets.insert(
      EtsTable.table_for(:map_cache),
      {@map, MapData.set_cell(map, x, y, GatType.wall())}
    )
  end

  defp damage(attacker, opts) do
    :rand.seed(:exsss, {4, 5, 6})

    {:ok, %{damage: damage}} =
      DamageCalculator.calculate_damage(
        attacker,
        build(:mob_combatant, def: 0),
        opts ++ [skill_id: 419, skill_level: 1, skill_ratio: 220, skip_crit: true]
      )

    damage
  end

  defp fled(attacker, opts) do
    {:ok, %{damage: damage}} =
      DamageCalculator.calculate_fled_damage(
        attacker,
        build(:mob_combatant, def: 0),
        [skill_id: 419, skill_level: 1] ++ opts
      )

    damage
  end
end
