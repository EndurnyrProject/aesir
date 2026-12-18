defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.RankerComboTest do
  @moduledoc """
  The TaeKwon rank in kick windows: who may open a window with any kick (the
  full ranker test), who chains a delivered kick (board membership alone), and
  how a chained window refuses a repeated kick.
  """
  # Sync: the TaeKwon board is a named process with a named table that reads
  # the database from its own process through the shared sandbox.
  use Aesir.DataCase, async: false
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.TestWait
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonRanker
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  @taekwon 4046
  @star_gladiator 4047
  @storm 413
  @heel_drop 415
  @counter 419

  test "the ranker test needs the TaeKwon class, base level 90 and a board entry" do
    ranked = character(@taekwon, 90, 5)
    unranked = character(@taekwon, 90, 0)
    start_supervised!(TaekwonBoard)

    assert TaekwonRanker.eligible?(ranked.id, @taekwon, 90)
    refute TaekwonRanker.eligible?(ranked.id, @taekwon, 89)
    refute TaekwonRanker.eligible?(ranked.id, @star_gladiator, 90)
    refute TaekwonRanker.eligible?(unranked.id, @taekwon, 90)
  end

  test "the next kick check sees a refreshed board" do
    row = character(@taekwon, 90, 5)
    start_supervised!(TaekwonBoard)
    now = System.monotonic_time(:millisecond)
    player = armed(row, @storm, now)

    assert {:self, ^player, :allow} =
             TaekwonCombo.resolve_follow_up(player, @heel_drop, :self, nil, now)

    assert {:ok, ^player} = TaekwonCombo.kick_attempt(player, @heel_drop)

    :ok = Store.persist(row.id, 0)
    :ok = TaekwonBoard.invalidate()
    assert_eventually(fn -> not TaekwonBoard.member?(row.id) end)

    assert {:error, :invalid_combo} = TaekwonCombo.kick_attempt(player, @heel_drop)

    assert {:self, refused, :refuse} =
             TaekwonCombo.resolve_follow_up(player, @heel_drop, :self, nil, now)

    assert refused.taekwon_combo == nil
    assert refused.attack_lock_until == now + AttackSpeed.amotion_from_stats(player.stats)
  end

  test "only a ranker opens with another kick; a below-90 member or an unranked player is cancelled" do
    below = character(@taekwon, 89, 5)
    unranked = character(@taekwon, 90, 0)
    start_supervised!(TaekwonBoard)
    now = System.monotonic_time(:millisecond)

    for row <- [below, unranked] do
      player = armed(row, @storm, now)

      assert {:self, ^player, :allow} =
               TaekwonCombo.resolve_follow_up(player, @storm, :self, nil, now)

      assert {:error, :invalid_combo} = TaekwonCombo.kick_attempt(player, @heel_drop)

      assert {:self, refused, :refuse} =
               TaekwonCombo.resolve_follow_up(player, @heel_drop, :self, nil, now)

      assert refused.taekwon_combo == nil
    end
  end

  test "a delivered kick chains for any board member, below 90 included, and closes for anyone else" do
    below = character(@taekwon, 89, 5)
    unranked = character(@taekwon, 90, 0)
    start_supervised!(TaekwonBoard)
    now = System.monotonic_time(:millisecond)

    member = armed(below, @storm, now)
    window = member.taekwon_combo
    chained = TaekwonCombo.advance(member, @storm, now + 100)

    assert %TaekwonCombo{skill_id: @storm, last_kick: @storm, duration: 2_160} =
             chained.taekwon_combo

    assert chained.taekwon_combo.deadline == now + 100 + 2_160
    assert chained.taekwon_combo.generation != window.generation
    assert chained.attack_lock_until == member.attack_lock_until

    other = armed(unranked, @storm, now)
    closed = TaekwonCombo.advance(other, @storm, now + 100)

    assert closed.taekwon_combo == nil
    assert closed.attack_lock_until == now + 100 + AttackSpeed.amotion_from_stats(other.stats)
  end

  test "a chained window allows another kick and closes on a repeat without attack recovery" do
    row = character(@taekwon, 89, 5)
    start_supervised!(TaekwonBoard)
    now = System.monotonic_time(:millisecond)
    chained = row |> armed(@storm, now) |> TaekwonCombo.advance(@storm, now)

    assert {:self, ^chained, :allow} =
             TaekwonCombo.resolve_follow_up(chained, @heel_drop, :self, nil, now)

    assert {:ok, ^chained} = TaekwonCombo.kick_attempt(chained, @heel_drop)
    assert {:error, :invalid_combo} = TaekwonCombo.kick_attempt(chained, @storm)

    assert {:self, closed, :refuse} =
             TaekwonCombo.resolve_follow_up(chained, @storm, :self, nil, now)

    assert closed == %{chained | taekwon_combo: nil}
  end

  test "neither the replaced generation's timeout nor a kick after the deadline extends a window" do
    row = character(@taekwon, 90, 5)
    start_supervised!(TaekwonBoard)
    now = System.monotonic_time(:millisecond)
    player = armed(row, @storm, now)
    old_generation = player.taekwon_combo.generation
    chained = TaekwonCombo.advance(player, @storm, now)

    assert TaekwonCombo.expire(chained, old_generation) == chained
    assert TaekwonCombo.expire(chained, chained.taekwon_combo.generation).taekwon_combo == nil

    late = TaekwonCombo.advance(player, @storm, player.taekwon_combo.deadline)
    assert late == %{player | taekwon_combo: nil}
  end

  describe "through the skill request" do
    setup do
      stub(CharacterPersistence, :update_character, fn _id, _attrs, [async: true] -> :ok end)

      stub(DamageCalculator, :calculate_damage, fn _source, _target, opts ->
        {:ok, %{damage: Keyword.fetch!(opts, :skill_ratio), is_critical: false}}
      end)

      stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
        send(self(), {:cast_packet, packet})
        :ok
      end)

      :ok
    end

    test "a member's chain spends each different kick and refuses a repeat unspent" do
      row = character(@taekwon, 89, 5)
      start_supervised!(TaekwonBoard)
      now = System.monotonic_time(:millisecond)

      caster =
        row
        |> armed(@counter, now, x: 10, y: 10, combat_stats: %CombatStats{hit: 1}, sp: 100)
        |> Map.put(:combat_target_id, 9_720)

      caster = put_in(caster.stats.progression.learned_skills, %{@storm => 1, @counter => 1})
      :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())

      :ets.insert(
        EtsTable.table_for(:map_cache),
        {caster.map_name, MapData.new(caster.map_name, 40, 40)}
      )

      mob =
        build(:mob_state, instance_id: 9_720, x: 11, y: 10, map_name: caster.map_name)
        |> TestMob.publish()

      :ok = UnitRegistry.register_unit(:mob, 9_720, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, 9_720, 11, 10, caster.map_name)
      state = build(:session_state, game_state: caster)

      {:noreply, first} = SkillHandler.handle_use_skill(state, @counter, 1, caster.character_id)
      assert_received {:cast_packet, %SkillDamage{skill_id: @counter}}
      assert first.game_state.stats.current_state.sp == 86
      assert %TaekwonCombo{last_kick: @counter} = first.game_state.taekwon_combo

      {:noreply, second} = SkillHandler.handle_use_skill(first, @storm, 1, caster.character_id)
      assert_received {:cast_packet, %SkillDamage{skill_id: @storm}}
      assert second.game_state.stats.current_state.sp == 72
      assert %TaekwonCombo{last_kick: @storm} = second.game_state.taekwon_combo

      {:noreply, third} = SkillHandler.handle_use_skill(second, @storm, 1, caster.character_id)
      refute_received {:cast_packet, %SkillDamage{skill_id: @storm}}
      assert third.game_state.stats.current_state.sp == 72
      assert third.game_state.taekwon_combo == nil
      assert third.game_state.attack_lock_until == second.game_state.attack_lock_until
    end
  end

  defp character(class, base_level, fame),
    do: Aesir.Factory.insert(:character, class: class, base_level: base_level, fame: fame)

  # A player for the row holding an open stance window that armed `kick` at
  # `now`: AGI 20 and DEX 30 give the window 2300 - 80 - 60 = 2160 ms.
  defp armed(row, kick, now, attrs \\ []) do
    player =
      build(:player_state,
        character_id: row.id,
        x: Keyword.get(attrs, :x, 150),
        y: Keyword.get(attrs, :y, 150),
        stats: %{
          base_stats: %{agi: 20, dex: 30},
          combat_stats: Keyword.get(attrs, :combat_stats, %CombatStats{}),
          current_state: %{sp: Keyword.get(attrs, :sp, 100)},
          derived_stats: %{aspd: 170},
          progression: %{job_id: row.class, base_level: row.base_level, job_level: 50}
        }
      )

    window = %TaekwonCombo{
      skill_id: kick,
      deadline: now + 2_160,
      duration: 2_160,
      generation: make_ref()
    }

    %{player | taekwon_combo: window, attack_lock_until: window.deadline}
  end
end
