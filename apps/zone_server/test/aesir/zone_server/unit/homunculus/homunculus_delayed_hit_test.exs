defmodule Aesir.ZoneServer.Unit.Homunculus.HomunculusDelayedHitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Homunculus
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.Persistence
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit, as: HomunculusStateCommit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moonlight 8_009
  @sbr44 8_012
  @gid 4_100_001
  @owner_id 7_101
  @target_id 9_601

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
      {:ok, %{damage: 20, is_critical: false}}
    end)

    mob = build(:mob_state, instance_id: @target_id, x: 101, y: 100, map_name: "prontera")
    :ok = UnitRegistry.register_unit(:mob, @target_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @target_id, 101, 100, "prontera")
    :ok
  end

  test "a homunculus skill hit lands at most 1000 ms after the cast" do
    session = session(attack_delay_ms: 1_800)
    cast_at = System.monotonic_time(:millisecond)

    assert {:ok, %{hit?: true}} = strike(session.homunculus)
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
    assert_receive {:combat, {:land_hits, at}}, 2_000
    assert at - cast_at >= 1_000 and at - cast_at < 1_800

    {:noreply, _landed} = CombatActionHandler.land_hits(session, at)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
  end

  test "a homunculus landing never holds its owner's recalculation" do
    session = session()
    assert {:ok, %{hit?: true}} = strike(session.homunculus)
    assert_receive {:combat, {:land_hits, _at}}, 2_000

    assert DelayedHit.pending?({:homunculus, @gid})
    refute DelayedHit.pending?({:player, @owner_id})
  end

  test "a vaporized homunculus still lands from its last position" do
    session = session()
    assert {:ok, %{hit?: true}} = strike(session.homunculus)
    assert_receive {:combat, {:land_hits, at}}, 2_000

    vaporized = HomunculusStateCommit.clear_presence(session, nil)
    assert vaporized.homunculus == nil

    {:noreply, landed} = CombatActionHandler.land_hits(vaporized, at)
    assert landed.homunculus == nil
    assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
  end

  describe "S.B.R.44" do
    setup do
      session = session()

      filir = %{
        session.homunculus
        | class_id: 6011,
          sp: 100,
          max_sp: 100,
          intimacy_hundredths: 40_000,
          learned_skills: %{@sbr44 => 3}
      }

      %{session: HomunculusStateCommit.commit(session, filir)}
    end

    test "spends SP but keeps intimacy when the target warps before impact", %{session: session} do
      reject(&Persistence.load_for_character/1)
      reject(&Persistence.save_semantic/2)
      assert {:ok, cast} = CastingHandler.begin(session, @sbr44, 1, {:unit, {:mob, @target_id}})
      assert cast.homunculus.sp == 99
      assert Map.has_key?(cast.homunculus.cooldowns, @sbr44) == (GameMode.mode() == :renewal)
      assert cast.homunculus.intimacy_hundredths == 40_000
      assert at = DelayedHit.last_due()

      :ok = SpatialIndex.update_unit_position(:mob, @target_id, 101, 100, "geffen")
      {:noreply, landed} = CombatActionHandler.land_hits(cast, at)

      refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
      assert landed.homunculus.intimacy_hundredths == 40_000
    end

    test "a hit that lands for zero keeps intimacy", %{session: session} do
      stub(DamageCalculator, :calculate_damage, fn _, _, _ ->
        {:ok, %{damage: 0, is_critical: false}}
      end)

      reject(&Persistence.load_for_character/1)
      assert {:ok, cast} = CastingHandler.begin(session, @sbr44, 1, {:unit, {:mob, @target_id}})
      assert at = DelayedHit.last_due()
      {:noreply, landed} = CombatActionHandler.land_hits(cast, at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, 0, {:homunculus, @gid}, _}}}
      assert landed.homunculus.intimacy_hundredths == 40_000
    end

    test "resets and persists intimacy on a killing hit, not at cast", %{session: session} do
      {:ok, {MobState, mob, _pid}} = UnitRegistry.get_unit(:mob, @target_id)
      :ok = UnitRegistry.update_unit_state(:mob, @target_id, %{mob | hp: 1})
      expect_reset(session.homunculus)

      assert {:ok, cast} = CastingHandler.begin(session, @sbr44, 1, {:unit, {:mob, @target_id}})
      refute_received :saved
      assert cast.homunculus.intimacy_hundredths == 40_000
      assert at = DelayedHit.last_due()
      {:noreply, landed} = CombatActionHandler.land_hits(cast, at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
      assert_received :saved
      assert landed.homunculus.intimacy_hundredths == 100

      assert {:ok, {HomunculusState, %{intimacy_hundredths: 100}, _}} =
               UnitRegistry.get_unit(:homunculus, @gid)
    end

    test "a hit after Rest resets the same Filir without bringing it back", %{session: session} do
      expect_reset(session.homunculus)
      assert {:ok, cast} = CastingHandler.begin(session, @sbr44, 1, {:unit, {:mob, @target_id}})
      assert at = DelayedHit.last_due()
      rested = HomunculusStateCommit.commit(cast, %{cast.homunculus | lifecycle: :rested})

      {:noreply, landed} = CombatActionHandler.land_hits(rested, at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
      assert_received :saved
      assert %{lifecycle: :rested, world_gid: nil, intimacy_hundredths: 100} = landed.homunculus
      assert {:error, :not_found} = UnitRegistry.get_unit(:homunculus, @gid)
    end

    test "a departed Filir's hit cannot reset a different companion", %{session: session} do
      reject(&Persistence.load_for_character/1)
      assert {:ok, cast} = CastingHandler.begin(session, @sbr44, 1, {:unit, {:mob, @target_id}})
      assert at = DelayedHit.last_due()
      replacement = build(:homunculus_state, owner_character_id: @owner_id)
      changed = HomunculusStateCommit.clear_presence(cast, replacement)

      {:noreply, landed} = CombatActionHandler.land_hits(changed, at)

      assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
      assert landed.homunculus == replacement
    end
  end

  describe "normal attack" do
    setup do
      stub(DamageCalculator, :calculate_damage, fn _, _ ->
        {:ok, %{damage: 20, is_critical: false}}
      end)

      :ok
    end

    test "a homunculus normal attack lands after its amotion, capped at 1000 ms" do
      for {motion, earliest, latest} <- [{500, 500, 1_000}, {1_800, 1_000, 1_800}] do
        session = session(attack_delay_ms: motion)
        swung_at = System.monotonic_time(:millisecond)

        assert :ok = AutoAttack.execute_homunculus_attack(session.homunculus, {:mob, @target_id})
        refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
        assert_receive {:combat, {:land_hits, at}}, 2_000
        assert at - swung_at >= earliest and at - swung_at < latest

        {:noreply, _landed} = CombatActionHandler.land_hits(session, at)

        assert_received {:"$gen_cast",
                         {:combat,
                          {:apply_damage, 20, {:homunculus, @gid}, %{basic_attack?: true}}}}
      end
    end

    test "a homunculus normal attack deals its full damage to a target with less HP" do
      stub(Config, :delay_battle_damage?, fn -> false end)

      weak = %{
        build(:mob_state, instance_id: @target_id, x: 101, y: 100, map_name: "prontera")
        | hp: 10
      }

      :ok = UnitRegistry.update_unit_state(:mob, @target_id, weak)
      session = session()

      assert :ok = AutoAttack.execute_homunculus_attack(session.homunculus, {:mob, @target_id})
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 20, {:homunculus, @gid}, _}}}
    end

    test "a homunculus normal attack never holds its owner's recalculation" do
      session = session()
      assert :ok = AutoAttack.execute_homunculus_attack(session.homunculus, {:mob, @target_id})
      assert_receive {:combat, {:land_hits, _at}}, 2_000

      assert DelayedHit.pending?({:homunculus, @gid})
      refute DelayedHit.pending?({:player, @owner_id})
    end
  end

  defp expect_reset(filir) do
    row = %Homunculus{id: filir.id, intimacy_hundredths: 40_000}
    stub(Persistence, :load_for_character, fn @owner_id -> row end)

    expect(Persistence, :save_semantic, fn ^row, %{intimacy_hundredths: 100} ->
      send(self(), :saved)
      {:ok, %{row | intimacy_hundredths: 100}}
    end)
  end

  defp strike(homunculus) do
    SkillAttack.execute_skill_attack(homunculus, {:mob, @target_id},
      skill_id: @moonlight,
      skill_level: 1,
      skill_ratio: 220,
      skip_range: true,
      report_hit: true
    )
  end

  defp session(opts \\ []) do
    owner =
      build(:player_state,
        character_id: @owner_id,
        x: 99,
        y: 100,
        stats: %{combat_stats: %CombatStats{}, derived_stats: %{aspd: 170}}
      )

    :ok = UnitRegistry.register_unit(:player, @owner_id, PlayerState, owner, self())

    homunculus = %{
      build(:homunculus_state)
      | world_gid: @gid,
        owner_character_id: @owner_id,
        owner_session_pid: self(),
        lifecycle: :active,
        hp: 1_000,
        max_hp: 1_000,
        map_name: "prontera",
        x: 100,
        y: 100,
        attack_delay_ms: Keyword.get(opts, :attack_delay_ms, 500)
    }

    :ok = UnitRegistry.register_unit(:homunculus, @gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, @gid, 100, 100, "prontera")
    build(:session_state, game_state: owner, homunculus: homunculus)
  end
end
