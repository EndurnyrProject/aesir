defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.WarmthFieldTest do
  use ExUnit.Case, async: false
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgMoonWarm
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgStarWarm
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgSunWarm
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarmthHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    player =
      build(:player_state,
        map_name: "prontera",
        x: 150,
        y: 150,
        stats: %{combat_stats: %CombatStats{}}
      )

    player = %{player | star_gladiator: %StarGladiator{feel_sun: "prontera"}}
    UnitRegistry.register_player(player, self())
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> make_ref() end})
    Process.put({Manager, :server}, manager)
    %{player: player, id: player.character_id, manager: manager}
  end

  test "Miracle bypasses only the map requirement", %{player: player, id: id} do
    assert :ok = check(SgSunWarm, player)
    assert {:error, _} = check(SgMoonWarm, player)
    assert {:error, _} = check(SgStarWarm, player)
    StatusStorage.apply_status(:player, id, :sc_miracle, duration: 60_000)
    assert :ok = check(SgMoonWarm, player)
    assert :ok = check(SgStarWarm, player)
    StatusStorage.apply_status(:player, id, :sc_warm, duration: 60_000)
    assert {:error, _} = check(SgStarWarm, player)
    assert {:error, _} = check(SgSunWarm, player)
  end

  test "the same field follows, selects only adjacent enemies and expires with its status", %{
    player: player,
    id: id,
    manager: manager
  } do
    assert {:ok, _} = SgSunWarm.cast(player, :self, 1, SgSunWarm.definition())
    assert %{val4: gid} = StatusStorage.get_status(:player, id, :sc_warm)
    group = Storage.get(gid)
    assert group.expires_at - group.created_at == 10_000
    Trigger.on_caster_moved({:player, id}, "prontera", 151, 150)
    mob(801, 152)
    mob(802, 149)
    Manager.tick(manager, group.created_at + 100)
    assert Storage.get(gid).center == {151, 150}
    assert_received {:warmth_pass, ^gid, _, [%{ref: {:mob, 801}}]}
    Interpreter.remove_status(:player, id, :sc_warm)
    Manager.tick(manager, group.created_at + 200)
    refute Storage.get(gid)
    assert {:ok, _} = SgStarWarm.cast(player, :self, 3, SgStarWarm.definition())
    SgSunWarm.on_expire(group)
    assert %{val4: next} = StatusStorage.get_status(:player, id, :sc_warm)
    refute next == gid
    replacement = Storage.get(next)
    assert replacement.expires_at - replacement.created_at == 60_000
    Manager.tick(manager, replacement.expires_at)
    refute StatusStorage.has_status?(:player, id, :sc_warm)
  end

  test "a monster caster drains a nearby player without paying SP", %{id: id, manager: manager} do
    caster = mob(803, 151)
    SpatialIndex.add_unit(:player, id, 150, 150, "prontera")
    assert {:ok, _} = SgMoonWarm.cast(caster, :self, 2, SgMoonWarm.definition())
    assert %{val4: gid} = StatusStorage.get_status(:mob, 803, :sc_warm)
    group = Storage.get(gid)
    assert group.expires_at - group.created_at == 20_000
    Manager.tick(manager, group.created_at + 100)
    assert_received {:warmth_pass, ^gid, time, [%{ref: {:player, ^id}}] = targets}
    waiting = WarmthHandler.pass(caster, gid, time, targets)
    assert waiting.warmth
    assert waiting.sp == caster.sp
  end

  defp mob(id, x) do
    mob = build(:mob_state, instance_id: id, map_name: "prontera", x: x, y: 150, hp: 1000)
    UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    SpatialIndex.add_unit(:mob, id, x, 150, "prontera")
    mob
  end

  defp check(module, player),
    do: module.castend_requirement(player, :self, 1, module.definition())
end
