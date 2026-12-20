defmodule Aesir.ZoneServer.Mmo.Skills.Paladin.NonPlayerSacrificeTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skills.Paladin.PaSacrifice
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  test "a Homunculus spends its own HP on a replaced attack against a monster" do
    mob = build(:mob_state, instance_id: 50_101)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    gid = 50_102

    homunculus =
      build(:homunculus_state,
        world_gid: gid,
        map_name: mob.map_name,
        x: mob.x + 1,
        y: mob.y,
        hp: 1000,
        max_hp: 1000,
        lifecycle: :active
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())

    assert {:ok, ^homunculus} = PaSacrifice.cast(homunculus, :self, 1, PaSacrifice.definition())
    assert :ok = AutoAttack.execute_homunculus_attack(homunculus, {:mob, mob.instance_id})
    assert_received {:"$gen_cast", {:homunculus, {:apply_damage, ^gid, 90, _, nil}}}

    assert_received {:"$gen_cast",
                     {:combat, {:apply_damage, 90, {:homunculus, ^gid}, %{skill_id: 368}}}}

    assert %{val2: 4} = StatusStorage.get_status(:homunculus, gid, :sc_sacrifice)
  end

  test "a monster replaces five swings, each costing 9% of its maximum HP" do
    mob = build(:mob_state, instance_id: 50_101, mob_data: TestMob.definition(hp: 10_000))
    id = mob.instance_id
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)
    row = build(:mob_skill_row, skill_id: 368, level: 3, target: :self)

    target =
      build(:player_state,
        map_name: mob.map_name,
        x: mob.x + 1,
        y: mob.y,
        stats: %{combat_stats: %CombatStats{perfect_dodge: 0, flee: 0}}
      )

    :ok = UnitRegistry.register_player(target, self())

    assert :ok = Executor.execute(mob, row)
    assert %{val2: 5} = StatusStorage.get_status(:mob, id, :sc_sacrifice)

    for _swing <- 1..5 do
      assert :ok = Combat.execute_mob_attack(mob, {:player, target.character_id})
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 900, nil, _metadata}}}

      assert_received {:"$gen_cast",
                       {:unit, {:apply_damage, 1080, {:mob, ^id}, %{skill_id: 368}}}}
    end

    refute StatusStorage.has_status?(:mob, id, :sc_sacrifice)
  end
end
