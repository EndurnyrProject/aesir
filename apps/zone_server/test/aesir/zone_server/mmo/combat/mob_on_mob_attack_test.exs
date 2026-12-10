defmodule Aesir.ZoneServer.Mmo.Combat.MobOnMobAttackTest do
  @moduledoc """
  A monster's normal attack on another monster: who may swing at whom, the
  damage a player's summon deals, and how the struck monster reacts.
  """

  # Sync: the castle test turns on a castle map's siege, which is global state.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.ZoneServer.DelayedHitTestHelper
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.AutoAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @defender_stats %{str: 1, agi: 0, vit: 0, int: 1, dex: 1, luk: 0}

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    :ok
  end

  describe "renewal" do
    @describetag game_mode: :renewal

    test "a Flora's swing on a monster deals the pinned damage for the pair" do
      owner = player("prontera", {100, 100})
      flora = flora(owner, atk: 0, atk2: 0, level: 30, stats: attacker_stats(20))
      target = monster("prontera", {101, 100})

      assert :ok = Combat.execute_mob_attack(flora, {:mob, target.instance_id})
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 50, {:mob, _}, _metadata}}}
    end
  end

  describe "pre-renewal" do
    @describetag game_mode: :pre_renewal

    test "a Flora's swing on a monster deals the pinned damage for the pair" do
      owner = player("prontera", {100, 100})
      flora = flora(owner, atk: 80, atk2: 80, level: 30, stats: attacker_stats(20))
      target = monster("prontera", {101, 100})

      assert :ok = Combat.execute_mob_attack(flora, {:mob, target.instance_id})
      assert_received {:"$gen_cast", {:combat, {:apply_damage, 80, {:mob, _}, _metadata}}}
    end
  end

  test "the struck monster logs the owner as attacker and schedules its attacked event" do
    owner = player("prontera", {100, 100})
    flora = flora(owner, [])
    flora_ref = {:mob, flora.instance_id}
    target = monster("prontera", {101, 100}, damage_motion: 50)

    assert :ok = Combat.execute_mob_attack(flora, {:mob, target.instance_id})
    assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, ^flora_ref, metadata}}}

    {:noreply, struck} = CombatHandler.handle_apply_damage(damage, flora_ref, metadata, target)

    assert %{damage: ^damage} = struck.typed_aggro_list[flora_ref]
    assert Map.has_key?(struck.aggro_list, owner.character_id)
    assert_receive {:ai, {:attacked, ^flora_ref, _norm?}}, 500
  end

  test "a delayed swing keeps the target switch it decided as it started" do
    stub(Config, :delay_battle_damage?, fn -> true end)
    owner = player("prontera", {100, 100})
    flora = flora(owner, attack_motion: 100)
    flora_ref = {:mob, flora.instance_id}
    target = berserk_monster({101, 100}, {:player, owner.character_id + 1})

    assert :ok = Combat.execute_mob_attack(flora, {:mob, target.instance_id})
    assert_receive {:combat, {:land_hits, at}}, 1_000

    moved = %{target | x: 104}
    :ok = UnitRegistry.register_unit(:mob, moved.instance_id, MobState, moved, self())
    :ok = SpatialIndex.update_unit_position(:mob, moved.instance_id, 104, 100, "prontera")

    {:noreply, _flora} = CombatHandler.handle_land_hits(at, flora)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, ^flora_ref, metadata}}}

    {:noreply, _struck} = CombatHandler.handle_apply_damage(damage, flora_ref, metadata, moved)
    assert_receive {:ai, {:attacked, ^flora_ref, true}}, 500
  end

  test "a swing that lands at once never switches a berserk monster's target" do
    owner = player("prontera", {100, 100})
    flora = flora(owner, [])
    flora_ref = {:mob, flora.instance_id}
    target = berserk_monster({101, 100}, {:player, owner.character_id + 1})

    assert :ok = Combat.execute_mob_attack(flora, {:mob, target.instance_id})
    assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, ^flora_ref, metadata}}}

    {:noreply, _struck} = CombatHandler.handle_apply_damage(damage, flora_ref, metadata, target)
    assert_receive {:ai, {:attacked, ^flora_ref, false}}, 500
  end

  test "an ordinary monster's swing on another ordinary monster is refused" do
    attacker = monster("prontera", {100, 100})
    target = monster("prontera", {101, 100})

    assert {:error, :invalid_target} =
             Combat.execute_mob_attack(attacker, {:mob, target.instance_id})

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a swing on a Flora by an ordinary monster is refused" do
    owner = player("prontera", {100, 100})
    flora = flora(owner, [])
    attacker = monster("prontera", {101, 100})

    assert {:error, :invalid_target} =
             Combat.execute_mob_attack(attacker, {:mob, flora.instance_id})

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a swing at a monster that left the map is refused without damage" do
    owner = player("prontera", {100, 100})
    flora = flora(owner, [])
    moved = monster("geffen", {101, 100})
    gone = monster("prontera", {101, 100})
    :ok = UnitRegistry.unregister_unit(:mob, gone.instance_id)

    assert {:error, _moved} = Combat.execute_mob_attack(flora, {:mob, moved.instance_id})
    assert {:error, _gone} = Combat.execute_mob_attack(flora, {:mob, gone.instance_id})

    refute_received {:"$gen_cast", {:combat, {:apply_damage, _, _, _}}}
  end

  test "a monster's swing on a castle Emperium needs no Guild Approval" do
    castle = active_siege_castle()
    {x, y} = castle.emperium

    stub(GuildManager, :get, fn 7 ->
      {:ok, %GuildState{guild_id: 7, name: "Guild 7", master_char_id: 7, learned_skills: %{}}}
    end)

    owner = player(castle.map, {x + 1, y}, guild_id: 7)
    flora = flora(owner, [])
    emperium = monster(castle.map, {x, y}, id: 1288, hp: 10_000)
    emperium_ref = {:mob, emperium.instance_id}

    assert :ok = Combat.execute_mob_attack(flora, emperium_ref)
    assert_received {:"$gen_cast", {:combat, {:apply_damage, damage, _, _metadata}}}
    assert damage > 0

    assert {:error, :approval_required} =
             AutoAttack.execute_attack(owner.stats, owner, emperium_ref)
  end

  defp active_siege_castle do
    :ok = CastleDb.reload()
    :ok = MapFlags.reload()

    castle = CastleDb.all() |> hd()
    :ok = MapFlags.set_runtime(castle.map, :gvg, true)
    on_exit(fn -> MapFlags.set_runtime(castle.map, :gvg, false) end)
    castle
  end

  defp attacker_stats(str), do: %{str: str, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}

  defp player(map_name, {x, y}, attrs \\ []) do
    player =
      build(
        :player_state,
        [
          map_name: map_name,
          x: x,
          y: y,
          stats: %{progression: %{base_level: 1, job_level: 1}}
        ] ++ attrs
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_player(player, self())
    player
  end

  defp flora(owner, definition) do
    mob(
      owner.map_name,
      {owner.x, owner.y},
      TestMob.definition([id: 1579] ++ definition),
      owner_player_id: owner.character_id,
      summon_kind: :flora
    )
  end

  defp monster(map_name, position, definition \\ [], attrs \\ []) do
    definition = Keyword.merge([level: 1, def: 0, stats: @defender_stats], definition)
    mob(map_name, position, TestMob.definition(definition), attrs)
  end

  defp berserk_monster(position, target_ref),
    do:
      monster("prontera", position, [damage_motion: 50, hp: 10_000],
        skill_state: :berserk,
        target_ref: target_ref
      )

  defp mob(map_name, {x, y}, definition, attrs) do
    mob =
      build(
        :mob_state,
        [
          instance_id: System.unique_integer([:positive]),
          mob_data: definition,
          map_name: map_name,
          x: x,
          y: y
        ] ++ attrs
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, x, y, map_name)
    mob
  end
end
