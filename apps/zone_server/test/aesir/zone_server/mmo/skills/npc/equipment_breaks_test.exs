defmodule Aesir.ZoneServer.Mmo.Skills.Npc.EquipmentBreaksTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 201,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition()
      )
      |> TestMob.publish()
      |> MobState.set_target(301)

    player =
      build(:player_state,
        character_id: 301,
        account_id: 301,
        map_name: "prontera",
        x: 101,
        y: 100,
        stats: %{combat_stats: %CombatStats{}, equipment: %{right_hand: 1_101}}
      )

    :ok = UnitRegistry.register_unit(:mob, 201, MobState, mob, self())
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_unit(:mob, 201, 100, 100, mob.map_name)
    :ok = SpatialIndex.add_player(301, 101, 100, player.map_name)
    %{mob: mob, player: player}
  end

  test "Weapon Breaker grants the selected target 2% per level for 30 seconds", %{mob: mob} do
    cast(mob, 343, "NPC_WEAPONBRAKER", 5, :target)

    assert %{val1: 5, val2: 1000, source_type: :mob, source_id: 201} =
             entry = StatusStorage.get_status(:player, 301, :sc_weaponbreaker)

    assert entry.expires_at - entry.started_at == 30_000
    refute StatusStorage.has_status?(:mob, 201, :sc_weaponbreaker)
    refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
  end

  test "a monster needs no equipment to break weapons, but protection and kills prevent it", %{
    mob: mob,
    player: player
  } do
    cast(mob, 343, "NPC_WEAPONBRAKER", 10, :self)
    attacker = MobState.to_combatant(mob)
    target = %{type: :player, id: 301, state: player, pid: self()}
    flag = BattleFlags.build(:weapon, :short, false)
    event = EquipProcDispatch.event(flag, 1, %{})
    :rand.seed(:exsss, {102, 103, 104})
    EquipProcDispatch.dispatch_breaks(attacker, target, event, flag, nil)
    assert_received {:"$gen_cast", {:inventory, {:break_equip, :weapon}}}

    :rand.seed(:exsss, {102, 103, 104})

    EquipProcDispatch.dispatch_breaks(
      attacker,
      target,
      %{event | attack_effects?: false},
      flag,
      nil
    )

    :ok = StatusStorage.apply_status(:player, 301, :sc_cp_weapon)
    :rand.seed(:exsss, {102, 103, 104})
    EquipProcDispatch.dispatch_breaks(attacker, target, event, flag, nil)
    refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
  end

  test "weapon rates combine before a single protected roll, without granting monster strips", %{
    mob: mob,
    player: player
  } do
    cast(mob, 343, "NPC_WEAPONBRAKER", 5, :self)
    context = %{attacker: {:mob, 201}, source: {:mob, 201}, wearer: nil}
    assert [] == EquipBreak.resolve_hit(context, {:unit, :mob, 202}, rng: fn _ -> 1 end)
    :ok = Interpreter.apply_status(:mob, 201, :sc_meltdown, val1: 3, duration: 60_000)
    protected = put_in(player.stats.modifiers.equipment, %{unbreakable: 50, unbreakable_armor: 1})
    target = {:player, 301, protected.stats}

    assert [{:target, :weapon}] ==
             EquipBreak.resolve_hit(context, target, rng: fn 10_000 -> 650 end)

    assert [] == EquipBreak.resolve_hit(context, target, rng: fn 10_000 -> 651 end)
  end

  test "Armor Break makes one ordinary weapon attack and rolls only after survival", %{mob: mob} do
    stub(Combat, :execute_skill_attack, fn _, _, opts ->
      assert opts[:skill_ratio] == 100
      refute Keyword.has_key?(opts, :element)
      refute opts[:notify_on_block]
      send(self(), opts[:notify_on_survive])
      :ok
    end)

    cast(mob, 344, "NPC_ARMORBRAKE", 10, :target)
    refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
    assert_received {_, module, payload}

    # The first draws are 1,501 and 1,500 respectively, bracketing the level 10 rate.
    :rand.seed(:exsss, {15_785, 2, 3})
    assert :ok = module.deferred(payload, mob)
    refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
    :rand.seed(:exsss, {16_306, 2, 3})
    assert :ok = module.deferred(payload, mob)
    assert_received {:"$gen_cast", {:inventory, {:break_equip, :armor}}}
    refute StatusStorage.has_status?(:player, 301, :sc_brokenarmor)
    :ok = StatusStorage.apply_status(:player, 301, :sc_cp_armor)
    :rand.seed(:exsss, {102, 103, 104})
    assert :ok = module.deferred(payload, mob)
    refute_received {:"$gen_cast", {:inventory, {:break_equip, _}}}
  end

  test "an independent armor break can strip a monster only while its source holds Meltdown" do
    source = {:player, 301}
    target = {:mob, 201}
    assert :ok = EquipProcDispatch.break_armor(source, target, 10_000)
    refute StatusStorage.has_status?(:mob, 201, :sc_striparmor)

    :ok = Interpreter.apply_status(:player, 301, :sc_meltdown, val1: 1, duration: 60_000)
    assert :ok = EquipProcDispatch.break_armor(source, target, 10_000)

    assert %{val2: 40, source_type: :player, source_id: 301} =
             entry = StatusStorage.get_status(:mob, 201, :sc_striparmor)

    assert entry.expires_at - entry.started_at == 75_000
  end

  defp cast(mob, id, name, level, target) do
    row = %{skill: name, skill_id: id, level: level, target: target, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
  end
end
