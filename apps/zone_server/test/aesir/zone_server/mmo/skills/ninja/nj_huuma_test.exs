defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjHuumaTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjHuuma
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @huuma_bird_wing 13_300

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 400, 400)})
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    test_pid = self()

    stub(PlayerSession, :apply_damage, fn pid, damage, _attacker_id, _metadata ->
      send(test_pid, {:damage, pid, damage})
      :ok
    end)

    :ok
  end

  describe "pre-renewal" do
    @describetag game_mode: :pre_renewal

    test "lv5 splits a 90 base between three counted enemies before the 900 percent ratio" do
      primary = enemy(2_001, 15, 10)
      second = enemy(2_002, 16, 10)
      third = enemy(2_003, 15, 11)

      assert :ok = NjHuuma.mob_cast(caster(atk: 90, atk2: 90), primary.ref, 5, definition(), %{})

      for pid <- [primary.pid, second.pid, third.pid], do: assert_received({:damage, ^pid, 270})
    end

    test "each hit shows as a multi-hit, with no throw shown first" do
      capture_skill_packets()
      primary = enemy(2_001, 15, 10)
      enemy(2_002, 16, 10)

      assert :ok = NjHuuma.mob_cast(caster(atk: 90, atk2: 90), primary.ref, 5, definition(), %{})

      assert [%SkillDamage{type: 8, div: 5}, %SkillDamage{type: 8, div: 5}] = shown_packets()
    end

    test "a trap primary with no character around is struck, its count raised to one" do
      owner = player(1_000, 8, 8)
      UnitRegistry.register_unit(:player, 1_000, PlayerState, owner, self())
      start_unit_manager()
      assert {:ok, group} = Unit.place(owner, :ht_landmine, 1, {9, 8})
      [cell] = Storage.get_cells_by_group(group.group_id)
      hp = cell.hp

      thrower = %{player(3, 8, 8) | character_id: 3}
      UnitRegistry.register_unit(:player, 3, PlayerState, thrower, self())

      assert {:ok, ^thrower} =
               NjHuuma.cast(thrower, {:unit, {:skill_unit, cell.cell_id}}, 5, definition())

      assert Storage.get_cell(cell.cell_id).hp < hp
    end
  end

  describe "renewal" do
    @describetag game_mode: :renewal

    test "lv5 strikes every enemy in reach for the full 1200 percent, none behind a wall" do
      stub(Cell, :blocks_projectiles?, fn
        @map, 16, 10 -> true
        _map, _x, _y -> false
      end)

      primary = enemy(2_001, 15, 10)
      walled = enemy(2_002, 17, 10)
      open = enemy(2_003, 15, 12)

      mob =
        caster(
          atk: 0,
          atk2: 0,
          level: 30,
          stats: %{str: 20, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}
        )

      assert :ok = NjHuuma.mob_cast(mob, primary.ref, 5, definition(), %{})

      # 50 * 1200 / 100 = 600, less a level-1 player's soft DEF of 1, floored to five parts.
      for pid <- [primary.pid, open.pid], do: assert_received({:damage, ^pid, 595})
      walled_pid = walled.pid
      refute_received {:damage, ^walled_pid, _damage}
    end

    test "the throw shows on the primary with no number before each hit shows as a multi-hit" do
      capture_skill_packets()
      primary = enemy(2_001, 15, 10)
      enemy(2_002, 16, 10)
      mob = caster(atk: 90, atk2: 90)
      amotion = MobState.to_combatant(mob).amotion

      assert :ok = NjHuuma.mob_cast(mob, primary.ref, 5, definition(), %{})

      assert [throw | hits] = shown_packets()

      assert %SkillDamage{
               skill_id: 525,
               level: 5,
               src_id: 3_000,
               target_id: 2_001,
               src_delay: ^amotion,
               dst_delay: 0,
               damage: -30_000,
               div: 1,
               type: 6
             } = throw

      assert [%SkillDamage{type: 8, div: 5}, %SkillDamage{type: 8, div: 5}] = hits
    end
  end

  test "the cast refuses without a Huuma weapon when it begins and when it ends" do
    enemy_mob = build(:mob_state, instance_id: 2_000, x: 12, y: 10) |> TestMob.publish()
    UnitRegistry.register_unit(:mob, 2_000, MobState, enemy_mob, self())
    :ok = SpatialIndex.add_unit(:mob, 2_000, 12, 10, @map)
    ninja = player(1_000, 10, 10, 25)
    bare = %{ninja | stats: ready(ninja.stats)}
    armed = put_in(bare.stats.equipment.right_hand, @huuma_bird_wing)

    assert {:error, :wrong_weapon} = Interpreter.begin_cast(bare, 525, 5, {:unit, 2_000})
    assert {:error, :wrong_weapon} = Interpreter.complete_cast(bare, 525, 5, {:unit, 2_000})
    assert {:casting, _caster, _info} = Interpreter.begin_cast(armed, 525, 5, {:unit, 2_000})
  end

  defp definition, do: NjHuuma.definition()

  defp capture_skill_packets do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      if is_struct(packet, SkillDamage), do: send(test_pid, {:shown, packet})
      :ok
    end)
  end

  defp shown_packets do
    receive do
      {:shown, packet} -> [packet | shown_packets()]
    after
      0 -> []
    end
  end

  defp caster(definition) do
    build(:mob_state, instance_id: 3_000, mob_data: TestMob.definition(definition), x: 10, y: 10)
    |> TestMob.publish()
  end

  defp enemy(id, x, y) do
    pid = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end}, id: {:target, id})
    UnitRegistry.register_unit(:player, id, PlayerState, player(id, x, y), pid)
    :ok = SpatialIndex.add_unit(:player, id, x, y, @map)
    %{ref: {:unit, :player, id}, pid: pid}
  end

  defp player(id, x, y, class \\ 0) do
    PlayerState.new(%Character{
      id: id,
      account_id: id,
      name: "Target#{id}",
      last_map: @map,
      last_x: x,
      last_y: y,
      class: class,
      sex: "F",
      base_level: 1,
      job_level: 1,
      hp: 10_000,
      sp: 100,
      str: 1,
      agi: 0,
      vit: 0,
      int: 0,
      dex: 1,
      luk: 0
    })
  end

  defp ready(stats) do
    %{
      stats
      | progression: %{stats.progression | learned_skills: %{525 => 5}},
        current_state: %{stats.current_state | sp: 100}
    }
  end

  defp start_unit_manager do
    now = System.monotonic_time(:millisecond)

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> now end,
         schedule_tick: fn _, _ -> :ok end,
         unit_available?: fn _, _, _ -> true end}
      )

    Process.put({Manager, :server}, manager)
  end
end
