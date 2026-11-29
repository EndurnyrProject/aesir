defmodule Aesir.ZoneServer.Mmo.Woe.EmperiumSplashRefusalTest do
  # Sync: castle state and runtime map flags are boot-global.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @emperium_unit_id 20_001
  @approval 10_000
  @huuma_bird_wing 13_300

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    :ok = CastleDb.reload()
    :ok = MapFlags.reload()
    :ok = CastleStore.init()

    castle = CastleDb.all() |> hd()
    :ok = MapFlags.set_runtime(castle.map, :gvg, true)
    :ok = CastleStore.set_siege(castle.id, true)
    :ok = CastleStore.set_emperium(castle.id, @emperium_unit_id)
    on_exit(fn -> MapFlags.clear_runtime(castle.map, :gvg) end)

    :ets.insert(EtsTable.table_for(:map_cache), {castle.map, MapData.new(castle.map, 400, 400)})
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    stub(GuildManager, :get, fn id -> {:ok, guild(id, %{@approval => 1})} end)

    test_pid = self()

    stub(PlayerSession, :apply_damage, fn pid, damage, _attacker_id, _metadata ->
      send(test_pid, {:damage, pid, damage})
      :ok
    end)

    {ex, ey} = castle.emperium

    emperium =
      build(:mob_state, instance_id: @emperium_unit_id, mob_id: 1288, x: ex, y: ey)
      |> Map.put(:map_name, castle.map)
      |> TestMob.publish()

    UnitRegistry.register_unit(:mob, @emperium_unit_id, MobState, emperium, self())
    :ok = SpatialIndex.add_unit(:mob, @emperium_unit_id, ex, ey, castle.map)

    defender = player(5_001, castle.map, ex + 1, ey, 0, 9)
    defender_pid = start_supervised!({Task, fn -> Process.sleep(:infinity) end})
    UnitRegistry.register_unit(:player, 5_001, PlayerState, defender, defender_pid)
    :ok = SpatialIndex.add_unit(:player, 5_001, ex + 1, ey, castle.map)

    %{castle: castle, defender_pid: defender_pid}
  end

  test "a Huuma at the Emperium pays its SP and strikes no defender", ctx do
    {ex, ey} = ctx.castle.emperium
    ninja = attacker(ctx.castle.map, ex - 3, ey, 25, %{525 => 5})
    ninja = put_in(ninja.stats.equipment.right_hand, @huuma_bird_wing)
    sp = if GameMode.mode() == :renewal, do: 35, else: 40

    assert {:failed, caster, :skill_not_allowed, :type1_only} =
             Interpreter.complete_cast(ninja, 525, 5, {:unit, @emperium_unit_id})

    assert caster.stats.current_state.sp == 100 - sp
    defender_pid = ctx.defender_pid
    refute_received {:damage, ^defender_pid, _damage}
  end

  test "a Bowling Bash at the Emperium pays its SP and strikes no defender", ctx do
    {ex, ey} = ctx.castle.emperium
    knight = attacker(ctx.castle.map, ex - 1, ey, 7, %{62 => 1})

    assert {:failed, caster, :skill_not_allowed, :type1_only} =
             Interpreter.complete_cast(knight, 62, 1, {:unit, @emperium_unit_id})

    assert caster.stats.current_state.sp == 100 - 13
    defender_pid = ctx.defender_pid
    refute_received {:damage, ^defender_pid, _damage}
  end

  test "a guildless Bash at the Emperium is refused before it pays", ctx do
    {ex, ey} = ctx.castle.emperium
    knight = attacker(ctx.castle.map, ex - 1, ey, 7, %{5 => 1}, 0)

    assert {:error, :guild_required} =
             Interpreter.complete_cast(knight, 5, 1, {:unit, @emperium_unit_id})
  end

  test "a guildless Fire Bolt at the Emperium behind a wall is refused before it pays", ctx do
    {ex, ey} = ctx.castle.emperium
    mage = attacker(ctx.castle.map, ex - 3, ey, 2, %{19 => 1}, 0)
    stub(Cell, :blocks_projectiles?, fn _map, x, y -> {x, y} == {ex - 1, ey} end)

    assert {:error, :guild_required} =
             Interpreter.complete_cast(mage, 19, 1, {:unit, @emperium_unit_id})
  end

  test "a guildless Huuma at a summoned Emperium off siege ground pays its SP" do
    :error = CastleDb.by_map("prontera")
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})

    emperium =
      build(:mob_state, instance_id: @emperium_unit_id + 1, mob_id: 1288, x: 150, y: 150)
      |> Map.put(:map_name, "prontera")
      |> TestMob.publish()

    UnitRegistry.register_unit(:mob, @emperium_unit_id + 1, MobState, emperium, self())
    :ok = SpatialIndex.add_unit(:mob, @emperium_unit_id + 1, 150, 150, "prontera")

    ninja = attacker("prontera", 147, 150, 25, %{525 => 5}, 0)
    ninja = put_in(ninja.stats.equipment.right_hand, @huuma_bird_wing)
    sp = if GameMode.mode() == :renewal, do: 35, else: 40

    assert {:failed, caster, :skill_not_allowed, :type1_only} =
             Interpreter.complete_cast(ninja, 525, 5, {:unit, @emperium_unit_id + 1})

    assert caster.stats.current_state.sp == 100 - sp
  end

  test "a Fire Ball scroll at the Emperium fails and strikes no defender", ctx do
    {ex, ey} = ctx.castle.emperium
    mage = attacker(ctx.castle.map, ex - 3, ey, 2, %{})

    assert {:error, :skill_not_allowed} =
             Interpreter.complete_item_cast(mage, 17, 1, {:unit, @emperium_unit_id})

    defender_pid = ctx.defender_pid
    refute_received {:damage, ^defender_pid, _damage}
  end

  defp attacker(map, x, y, class, skills, guild_id \\ 7) do
    state = player(1_001, map, x, y, class, guild_id)
    UnitRegistry.register_unit(:player, 1_001, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, 1_001, x, y, map)

    %{
      state
      | stats: %{
          state.stats
          | progression: %{state.stats.progression | learned_skills: skills},
            current_state: %{state.stats.current_state | sp: 100}
        }
    }
  end

  defp player(id, map, x, y, class, guild_id) do
    PlayerState.new(%Character{
      id: id,
      account_id: id,
      name: "Sieger#{id}",
      last_map: map,
      last_x: x,
      last_y: y,
      class: class,
      sex: "F",
      base_level: 50,
      job_level: 1,
      hp: 10_000,
      sp: 100,
      str: 1,
      agi: 0,
      vit: 0,
      int: 0,
      dex: 1,
      luk: 0,
      guild_id: guild_id
    })
  end

  defp guild(guild_id, learned_skills) do
    %GuildState{
      guild_id: guild_id,
      name: "Guild #{guild_id}",
      master_char_id: guild_id,
      learned_skills: learned_skills
    }
  end
end
