defmodule Aesir.ZoneServer.Mmo.Skills.NonPlayerMagicTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Mmo.MobManagement.MobMode
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgStonecurse
  alias Aesir.ZoneServer.Mmo.Skills.Sage.Endow
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaFlamelauncher
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}
  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(LineOfSight, :clear?, fn _, _, _ -> true end)

    stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
      send(self(), packet)
      :ok
    end)

    id = System.unique_integer([:positive])

    player =
      build(:player_state,
        character_id: id + 1,
        x: 101,
        y: 100,
        stats: %{combat_stats: %CombatStats{}}
      )

    :ok = UnitRegistry.register_player(player, self())
    SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)

    mob = build(:mob_state, instance_id: id, target_ref: {:player, player.character_id})
    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    SpatialIndex.add_unit(:mob, id, mob.x, mob.y, mob.map_name)

    {:ok, mob: mob, player: player}
  end

  test "a mob starts Stone Curse with its own source and five-second wait", %{
    mob: mob,
    player: player
  } do
    stub(Resistance, :roll_rate, fn _ -> true end)
    row = build(:mob_skill_row, skill: "MG_STONECURSE", skill_id: 16, level: 4)
    mob_id = mob.instance_id
    player_id = player.character_id

    assert :ok = Executor.execute(mob, row)

    assert %{val1: 4, val2: ^mob_id, source_id: ^mob_id, source_type: :mob} =
             wait = StatusStorage.get_status(:player, player_id, :sc_stonewait)

    assert wait.expires_at - wait.started_at == 5_000
    assert_received %SkillEffect{skill_id: 16, src_id: ^mob_id, target_id: ^player_id, result: 1}
  end

  test "a resisted non-player Stone Curse still shows a successful effect", %{
    mob: mob,
    player: player
  } do
    stub(Resistance, :roll_rate, fn _ -> false end)
    mob_id = mob.instance_id
    player_id = player.character_id

    assert {:ok, ^mob} =
             MgStonecurse.cast(mob, {:unit, player_id}, 6, MgStonecurse.definition())

    refute StatusStorage.has_status?(:player, player_id, :sc_stonewait)
    assert_received %SkillEffect{skill_id: 16, src_id: ^mob_id, target_id: ^player_id, result: 1}
  end

  test "Stone Curse shows nothing on the early status immunity return", %{mob: mob} do
    immune = build(:mob_state, instance_id: mob.instance_id + 2)
    immune = put_in(immune.calculated.mode, MobMode.mask([:status_immune]))
    :ok = UnitRegistry.register_unit(:mob, immune.instance_id, MobState, immune, self())

    MgStonecurse.cast(mob, {:unit, immune.instance_id}, 6, MgStonecurse.definition())

    refute StatusStorage.has_status?(:mob, immune.instance_id, :sc_stonewait)
    refute_received %SkillEffect{skill_id: 16}
  end

  test "a mob's Elemental Change can override a player's defense element", %{
    mob: mob,
    player: player
  } do
    row = build(:mob_skill_row, skill: "SA_ELEMENTFIRE", skill_id: 1018)
    mob_id = mob.instance_id
    player_id = player.character_id

    assert :ok = Executor.execute(mob, row)

    assert %{val2: 3, source_id: ^mob_id, source_type: :mob} =
             StatusStorage.get_status(:player, player_id, :sc_elementalchange)

    assert_received %SkillEffect{
      skill_id: 1018,
      src_id: ^mob_id,
      target_id: ^player_id,
      result: 1
    }
  end

  test "a mob can endow itself without a player weapon or catalyst", %{mob: mob} do
    row = build(:mob_skill_row, skill: "SA_FLAMELAUNCHER", skill_id: 280, target: :self, level: 4)
    mob_id = mob.instance_id

    assert :ok = Executor.execute(mob, row)

    assert %{val1: 4, source_id: ^mob_id, source_type: :mob} =
             endow = StatusStorage.get_status(:mob, mob_id, :sc_fireweapon)

    expected_ms = if GameMode.mode() == :renewal, do: 1_500_000, else: 1_200_000
    assert endow.expires_at - endow.started_at == expected_ms
    assert_received %SkillEffect{skill_id: 280, src_id: ^mob_id, target_id: ^mob_id, result: 1}
  end

  test "a mob's Endow shows failure on a bare-handed player", %{mob: mob, player: player} do
    mob_id = mob.instance_id
    player_id = player.character_id
    reject(&PlayerSession.unequip_slot/2)

    SaFlamelauncher.cast(mob, {:unit, player_id}, 5, SaFlamelauncher.definition())

    refute StatusStorage.has_status?(:player, player_id, :sc_fireweapon)
    assert_received %SkillEffect{skill_id: 280, src_id: ^mob_id, target_id: ^player_id, result: 0}
  end

  @tag game_mode: :pre_renewal
  test "a failed classic mob Endow unequips an armed player's weapon", %{mob: mob, player: player} do
    player = put_in(player.stats.equipment.right_hand, 1201)
    :ok = UnitRegistry.register_player(player, self())
    mob_id = mob.instance_id
    player_id = player.character_id
    pid = self()
    expect(PlayerSession, :unequip_slot, fn ^pid, :right_hand -> :ok end)

    Endow.cast(mob, {:unit, player_id}, 1, SaFlamelauncher.definition(), :sc_fireweapon,
      rng: fn 100 -> 71 end
    )

    refute StatusStorage.has_status?(:player, player_id, :sc_fireweapon)
    assert_received %SkillEffect{skill_id: 280, src_id: ^mob_id, target_id: ^player_id, result: 0}
  end
end
