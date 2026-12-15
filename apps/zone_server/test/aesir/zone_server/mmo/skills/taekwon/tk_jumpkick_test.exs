defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkJumpkickTest do
  @moduledoc """
  Flying Kick (TK_JUMPKICK): its leap onto the target's cell and the kick from
  the landed cell, the ratio of each variant, the guards at each phase, the
  Running stop, the Tumbling aim, the additional effect, a monster's cast and
  the copy path.
  """
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.Net.SkillInfo
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkJumpkick
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SkillListView
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  @map "tkjumpkick"
  @mob 9_720
  @taekwon 4046
  @soul_linker 4049
  @rogue 17

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    mob(@mob, 14, 10)
    test_pid = self()

    # An attack with base damage 100 turns the requested ratio into damage.
    stub(DamageCalculator, :calculate_damage, fn _source, _target, opts ->
      {:ok, %{damage: Keyword.fetch!(opts, :skill_ratio), is_critical: false}}
    end)

    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
      send(test_pid, {:area, packet})
      :ok
    end)

    stub(Broadcast, :to_in_range, fn _, _, _, _, packet, _opts ->
      send(test_pid, {:area, packet})
      :ok
    end)

    stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
    stub(CharacterPersistence, :update_stats, fn _id, _attrs, _opts -> :ok end)
    :ok
  end

  describe "the kick's ratio" do
    test "is 30 + 10 per level, split in three equal divisions" do
      kick(kicker(), false, 3)

      assert_received {:area, %SkillDamage{skill_id: 421, target_id: @mob, damage: 60, div: 3}}
    end

    test "is 4 per base level in a Tumbling window, even running under Spurt" do
      player = kicker() |> spurt() |> TaekwonCombo.open_from_tumble({:mob, @mob}, now())

      kick(player, true, 3)

      # 4 * 25 = 100, floored to three divisions of 33.
      assert_received {:area, %SkillDamage{skill_id: 421, damage: 99, div: 3}}
    end

    test "is 4 per base level for a running kick, doubled under Spurt" do
      kick(kicker(), true, 3)
      assert_received {:area, %SkillDamage{skill_id: 421, damage: 99}}

      kick(spurt(kicker()), true, 3)
      assert_received {:area, %SkillDamage{skill_id: 421, damage: 198}}
    end

    test "ends the kick window it was used in" do
      player = TaekwonCombo.open_from_tumble(kicker(), {:mob, @mob}, now())

      assert {:ok, %PlayerState{taekwon_combo: nil}} =
               TkJumpkick.movement_step({:strike, {:mob, @mob}, 1, false}, player, %{})
    end
  end

  describe "the leap" do
    test "lands on the target's cell, then kicks from there, spending the SP" do
      player = kicker()

      {:noreply, done} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert {done.game_state.x, done.game_state.y} == {14, 10}
      assert done.game_state.stats.current_state.sp == player.stats.current_state.sp - 50
      assert_received {:area, %SkillDamage{skill_id: 421, target_id: @mob}}
    end

    test "is staged without a path but along an open straight line" do
      player = kicker()

      {:ok, staged} = TkJumpkick.cast(player, {:unit, {:mob, @mob}}, 3, TkJumpkick.definition())

      assert %ForcedMovement{x: 14, y: 10, checkpath: true, then: [{:call, TkJumpkick, step}]} =
               staged.pending_forced_movement

      assert step == {:strike, {:mob, @mob}, 3, false}
    end

    test "a wall on the line is refused as the use begins, with nothing spent" do
      wall(12, 10, GatType.wall())
      player = kicker()

      {:noreply, done} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert {done.game_state.x, done.game_state.y} == {10, 10}
      assert done.game_state.stats.current_state.sp == player.stats.current_state.sp
      refute_received {:area, %SkillDamage{skill_id: 421}}
    end

    test "a cliff on the line keeps the caster in place with no kick, its SP spent" do
      wall(12, 10, GatType.cliff())
      player = kicker()

      {:noreply, done} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert {done.game_state.x, done.game_state.y} == {10, 10}
      assert done.game_state.stats.current_state.sp == player.stats.current_state.sp - 50
      refute_received {:area, %SkillDamage{skill_id: 421}}
    end

    test "a landing warp drops the kick after the cast settled" do
      warp =
        struct!(Warp,
          id: "jumpkick_warp",
          map: @map,
          to_map: @map,
          x: 14,
          y: 10,
          to_x: 30,
          to_y: 30
        )

      stub(Warps, :for_map, fn
        @map -> {:ok, [warp]}
        _map -> :error
      end)

      player = kicker()

      {:noreply, done} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert {done.game_state.x, done.game_state.y} == {14, 10}
      assert_received {:"$gen_cast", {:movement, {:warp, @map, 30, 30}}}
      assert done.game_state.stats.current_state.sp == player.stats.current_state.sp - 50
      refute_received {:area, %SkillDamage{skill_id: 421}}
    end

    test "a target gone from the map's placement is not kicked from a stale registry entry" do
      player = TaekwonCombo.open_from_tumble(kicker(), {:mob, @mob}, now())
      :ok = SpatialIndex.remove_unit(:mob, @mob)

      assert {:ok, ^player} =
               TkJumpkick.movement_step({:strike, {:mob, @mob}, 3, false}, player, %{})

      refute_received {:area, %SkillDamage{skill_id: 421}}
    end
  end

  describe "the guards" do
    test "a self use outside a window, or an ally, is refused before anything is spent" do
      player = kicker()
      ally = kicker(x: 12)

      for target <- [player.character_id, ally.character_id] do
        {:noreply, refused} = SkillHandler.handle_use_skill(session(player), 421, 3, target)

        assert refused.game_state.stats.current_state.sp == player.stats.current_state.sp
        assert {refused.game_state.x, refused.game_state.y} == {10, 10}
      end
    end

    test "Blinding Mist on the target fails three uses in four at cast end, unpaid" do
      :ok = StatusStorage.apply_status(:mob, @mob, :sc_fogwall)
      player = kicker()
      seed_roll(75)

      {:noreply, refused} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert refused.game_state.stats.current_state.sp == player.stats.current_state.sp
      refute_received {:area, %SkillDamage{skill_id: 421}}
    end

    test "a Soul Linker cannot start it" do
      player = kicker(job_id: @soul_linker)

      {:noreply, refused} = SkillHandler.handle_use_skill(session(player), 421, 3, @mob)

      assert refused.game_state.stats.current_state.sp == player.stats.current_state.sp
    end
  end

  describe "Running" do
    test "a running caster stops running without Spurt and kicks as a running kick" do
      player = runner()

      {:ok, staged} = TkJumpkick.cast(player, {:unit, {:mob, @mob}}, 3, TkJumpkick.definition())

      assert %ForcedMovement{then: [{:call, TkJumpkick, {:strike, _ref, 3, true}}]} =
               staged.pending_forced_movement

      assert staged.running == nil
      assert staged.movement_state == :standing
      refute StatusStorage.has_status?(:player, player.character_id, :sc_run)
      refute StatusStorage.has_status?(:player, player.character_id, :sc_spurt)
    end
  end

  describe "Tumbling" do
    test "a self use in the window leaps at and kicks the blocked attacker" do
      player = TaekwonCombo.open_from_tumble(kicker(), {:mob, @mob}, now())

      {:noreply, done} =
        SkillHandler.handle_use_skill(session(player), 421, 3, player.character_id)

      assert {done.game_state.x, done.game_state.y} == {14, 10}
      assert done.game_state.taekwon_combo == nil
      assert_received {:area, %SkillDamage{skill_id: 421, target_id: @mob, damage: 99}}
    end

    test "the client sees Flying Kick aimed at no target only while the window is open" do
      player = kicker(learned: %{1 => 9, 421 => 7})

      assert jump_kick_type(player) == 1

      assert jump_kick_type(TaekwonCombo.open_from_tumble(player, {:mob, @mob}, now())) == 4
    end
  end

  describe "the additional effect" do
    test "ends the listed statuses of a player unless a Soul Linker or under Preserve" do
      stripped = kicker(x: 12)
      linker = kicker(x: 13, job_id: @soul_linker)
      preserved = kicker(x: 14)
      :ok = StatusStorage.apply_status(:player, preserved.character_id, :sc_preserve)

      for target <- [stripped, linker, preserved] do
        :ok = StatusStorage.apply_status(:player, target.character_id, :sc_adrenaline2)
        :ok = TkJumpkick.deferred({:player, target.character_id}, kicker())
      end

      refute StatusStorage.has_status?(:player, stripped.character_id, :sc_adrenaline2)
      assert StatusStorage.has_status?(:player, linker.character_id, :sc_adrenaline2)
      assert StatusStorage.has_status?(:player, preserved.character_id, :sc_adrenaline2)
    end
  end

  test "a monster leaps and kicks within its own cast" do
    caster = build(:mob_state, instance_id: 9_721, x: 10, y: 10, map_name: @map)
    caster = TestMob.publish(caster)
    :ok = UnitRegistry.register_unit(:mob, 9_721, MobState, caster, self())
    :ok = SpatialIndex.add_unit(:mob, 9_721, 10, 10, @map)
    target = kicker(x: 14)

    assert {:ok, landed} =
             TkJumpkick.mob_cast(
               caster,
               {:unit, :player, target.character_id},
               3,
               TkJumpkick.definition(),
               %{}
             )

    assert {landed.x, landed.y} == {14, 10}
    assert_received {:area, %SkillDamage{skill_id: 421, damage: 60}}
  end

  test "a monster's Tumbling kick targets the attacker and uses four times its runtime level" do
    target = kicker(x: 12)
    attacker = kicker(x: 15).character_id
    caster = monster(target)
    row = build(:mob_skill_row, skill: "TK_JUMPKICK", skill_id: 421, level: 3)
    armed = TaekwonCombo.open_from_tumble(caster, {:player, attacker}, now())

    assert {:ok, {:unit, :player, ^attacker} = aimed} = Executor.cast_target(armed, row)

    assert {:ok, landed} =
             Executor.execute(%{armed | casting: %{row: row, unit_target: aimed}}, row)

    assert {landed.x, landed.y} == {15, 10}
    assert_received {:area, %SkillDamage{skill_id: 421, target_id: ^attacker, damage: 240}}
    refute TaekwonCombo.tumble_armed?(landed, now())
  end

  test "expiry during a monster cast keeps the pinned attacker but loses the bonus" do
    target = kicker(x: 12)
    attacker = kicker(x: 15).character_id
    caster = monster(target)
    row = build(:mob_skill_row, skill: "TK_JUMPKICK", skill_id: 421, level: 3, cast_time: 3000)
    armed = TaekwonCombo.open_from_tumble(caster, {:player, attacker}, now())
    assert {:ok, aimed} = Executor.cast_target(armed, row)
    expired = put_in(armed.taekwon_combo.deadline, now())
    assert {:ok, {:unit, :player, id}} = Executor.cast_target(expired, row)
    assert id == target.character_id

    assert {:ok, _landed} =
             Executor.execute(
               %{expired | casting: %{row: row, unit_target: aimed}},
               row,
               :cast_end
             )

    assert_received {:area, %SkillDamage{skill_id: 421, target_id: ^attacker, damage: 60}}
  end

  test "a monster's non-attacking cast leaves the window open but another skill attack ends it" do
    target = kicker(x: 11)
    caster = monster(target)
    armed = TaekwonCombo.open_from_tumble(caster, {:player, target.character_id}, now())
    toggle = build(:mob_skill_row, skill: "TK_DODGE", skill_id: 420, target: :self)
    assert :ok = Executor.execute(armed, toggle)

    bash = build(:mob_skill_row, skill: "SM_BASH", skill_id: 5)
    assert {:ok, changed} = Executor.execute(armed, bash)
    assert changed.taekwon_combo == nil
  end

  test "a monster still checks its row's range and refuses a missing counter target" do
    target = kicker(x: 12)
    attacker = kicker(x: 22).character_id
    caster = monster(target)
    row = build(:mob_skill_row, skill: "TK_JUMPKICK", skill_id: 421)
    armed = TaekwonCombo.open_from_tumble(caster, {:player, attacker}, now())
    assert {:error, :out_of_range} = Executor.cast_target(armed, row)
    attacking = MobState.arm_attack_timer(armed, System.system_time(:millisecond))
    assert {:ok, {:unit, :player, ^attacker}} = Executor.cast_target(attacking, row)

    assert {:error, :out_of_range} =
             Executor.cast_target(%{attacking | target_ref: {:player, attacker}}, row)

    SpatialIndex.remove_player(attacker)
    assert {:error, :no_target} = Executor.cast_target(attacking, row)
  end

  defp monster(target) do
    caster =
      build(:mob_state,
        instance_id: 9_721,
        x: 10,
        y: 10,
        map_name: @map,
        level: 60,
        target_ref: {:player, target.character_id}
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, 9_721, MobState, caster, self())
    :ok = SpatialIndex.add_unit(:mob, 9_721, 10, 10, @map)
    caster
  end

  test "a Rogue copies it from a kick and casts it at its ordinary ratio" do
    :ok = MapFlags.set_runtime(@map, :pvp, true)
    rogue = kicker(x: 14, job_id: @rogue, learned: %{225 => 10})

    {:noreply, _done} =
      SkillHandler.handle_use_skill(session(kicker()), 421, 3, rogue.character_id)

    assert_received {:"$gen_cast", {:unit, {:record_skill_hit, 421, 3}}}
    {:noreply, copied} = HealthHandler.record_skill_hit(421, 3, session(rogue))
    assert copied.game_state.plagiarized == %{skill_id: 421, level: 3}

    {:noreply, done} = SkillHandler.handle_use_skill(copied, 421, 3, @mob)

    assert {done.game_state.x, done.game_state.y} == {14, 10}
    assert_received {:area, %SkillDamage{skill_id: 421, target_id: @mob, damage: 60}}
  end

  defp kick(player, running?, level),
    do: TkJumpkick.movement_step({:strike, {:mob, @mob}, level, running?}, player, %{})

  defp kicker(opts \\ []) do
    player =
      build(:player_state,
        map_name: @map,
        x: Keyword.get(opts, :x, 10),
        y: 10,
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          current_state: %{sp: 100},
          derived_stats: %{aspd: 170},
          progression: %{
            base_level: 25,
            job_level: 20,
            job_id: Keyword.get(opts, :job_id, @taekwon),
            learned_skills: Keyword.get(opts, :learned, %{421 => 7})
          }
        }
      )

    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, @map)
    player
  end

  defp runner do
    player = %{kicker() | movement_state: :moving, walk_path: [{11, 10}, {12, 10}]}
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_run, val1: 7, val4: 1)
    %{generation: generation} = StatusStorage.get_status(:player, player.character_id, :sc_run)
    %{player | running: generation}
  end

  defp spurt(player) do
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_spurt, val1: 7)
    player
  end

  defp mob(id, x, y) do
    mob = build(:mob_state, instance_id: id, x: x, y: y, map_name: @map) |> TestMob.publish()
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
  end

  defp wall(x, y, gat_type) do
    [{@map, map}] = :ets.lookup(EtsTable.table_for(:map_cache), @map)
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.set_cell(map, x, y, gat_type)})
  end

  defp jump_kick_type(player) do
    %{skills: skills} = SkillListView.build(player)
    %SkillInfo{type: type} = Enum.find(skills, &(&1.skill_id == 421))
    type
  end

  defp session(player), do: build(:session_state, game_state: player)

  defp now, do: System.monotonic_time(:millisecond)

  # Seeds the process RNG so the next `:rand.uniform(100)` returns `value`.
  defp seed_roll(value) do
    seed =
      Enum.find(1..100_000, fn i ->
        :rand.seed(:exsss, {i, i, i})
        :rand.uniform(100) == value
      end)

    :rand.seed(:exsss, {seed, seed, seed})
  end
end
