defmodule Aesir.ZoneServer.Mmo.Combat.SkillImmuneTest do
  @moduledoc """
  A skill-immune monster (battlefield class) refuses every skill hit as the hit
  starts, on each weapon, misc and magic entry, and a non-damaging cast aimed at
  it ends silently at cast end without paying.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.MiscDamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @lex_aeterna 78
  @bash 5

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()
    stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, defender, _opts ->
      send(test_pid, {:calculated, defender.unit_id})
      {:ok, %{damage: 10, is_critical: false}}
    end)

    stub(MiscDamageCalculator, :calculate_misc_damage, fn _attacker, defender, _opts ->
      send(test_pid, {:calculated, defender.unit_id})
      {:ok, %{damage: 10}}
    end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, defender, _opts ->
      send(test_pid, {:calculated, defender.unit_id})
      {:ok, %{damage: 10}}
    end)

    caster =
      build(:player_state,
        map_name: @map,
        x: 147,
        y: 150,
        stats: %{
          combat_stats: %CombatStats{hit: 500},
          progression: %{learned_skills: %{@lex_aeterna => 1, @bash => 1}}
        }
      )

    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
    :ok = SpatialIndex.add_unit(:player, caster.character_id, 147, 150, @map)

    %{caster: caster, immune: stand_mob(150, [:skill_immune]), plain: stand_mob(151)}
  end

  describe "a skill hit" do
    test "is refused on single-target weapon, misc and magic entries before any calculation",
         %{caster: caster, immune: immune} do
      target = {:mob, immune}
      opts = [skill_id: @bash, skill_level: 1, skip_range: true]

      assert {:error, :skill_not_allowed} = SkillAttack.execute_skill_attack(caster, target, opts)

      assert {:error, :skill_not_allowed} =
               SkillAttack.prepare_staged_skill_attack(caster, target, opts)

      assert {:error, :skill_not_allowed} =
               SkillAttack.execute_misc_attack(
                 caster,
                 target,
                 Keyword.put(opts, :base_damage, 50)
               )

      assert {:error, :skill_not_allowed} = MagicAttack.execute_magic_attack(caster, target, opts)

      assert {:error, :skill_not_allowed} =
               MagicAttack.execute_magic_damage(caster, target, 50, opts)

      refute_received {:calculated, _id}
    end

    test "is refused on each splash target while its neighbours are struck",
         %{caster: caster, immune: immune, plain: plain} do
      opts = [skill_id: @bash, skill_level: 1]

      for splash <- [
            fn -> SkillAttack.execute_splash_attack(caster, {150, 150}, 2, opts) end,
            fn ->
              SkillAttack.execute_misc_splash(caster, {150, 150}, 2, [base_damage: 50] ++ opts)
            end,
            fn -> MagicAttack.execute_magic_splash(caster, {150, 150}, 2, opts) end
          ] do
        splash.()
        assert_received {:calculated, ^plain}
        refute_received {:calculated, ^immune}
      end
    end
  end

  describe "cast end" do
    test "a non-damaging cast on a skill-immune monster ends silently without paying",
         %{caster: caster, immune: immune} do
      assert {:error, {:not_ok, :silent}} =
               Interpreter.complete_cast(caster, @lex_aeterna, 1, {:unit, {:mob, immune}})

      refute StatusStorage.has_status?(:mob, immune, :sc_aeterna)
    end

    test "only another unit's non-damaging cast is refused", %{immune: immune, plain: plain} do
      {:ok, lex_aeterna} = Catalog.by_id(@lex_aeterna)
      {:ok, bash} = Catalog.by_id(@bash)

      assert Targeting.castend_immune?({:player, 1}, {:unit, {:mob, immune}}, lex_aeterna)
      refute Targeting.castend_immune?({:mob, immune}, {:unit, {:mob, immune}}, lex_aeterna)
      refute Targeting.castend_immune?({:player, 1}, {:unit, {:mob, plain}}, lex_aeterna)
      refute Targeting.castend_immune?({:player, 1}, {:unit, {:mob, immune}}, bash)
    end
  end

  defp stand_mob(x, modes \\ []) do
    id = System.unique_integer([:positive])
    mob = build(:mob_state, instance_id: id, map_name: @map, x: x, y: 150)
    mob = put_in(mob.calculated.mode, MobMode.mask(modes))
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, 150, @map)
    id
  end
end
