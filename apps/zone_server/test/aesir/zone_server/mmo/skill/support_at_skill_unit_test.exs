defmodule Aesir.ZoneServer.Mmo.Skill.SupportAtSkillUnitTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.ItemCast
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.LordKnight.LkHeadcrush
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @fire_bolt 19
  @heal 28
  @blessing 34
  @resurrection 54
  @kyrie 73
  @turn_undead 77
  @estimation 93
  @steal_coin 211
  @backstab 212
  @potion_pitcher 231
  @cp_weapon 234
  @devotion 255
  @flame_launcher 280
  @assumptio 361
  @pang_voice 1010
  @caprice 8_013

  @red_potion 501
  @blue_gemstone 717
  @red_blood 990
  @scarlet_point 6360
  @coating_bottle 7139

  @caster_id 1
  @party_member_id 2
  @guild_member_id 3
  @party 7
  @guild 9

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> 0 end,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _type, _id, _map -> true end},
        id: make_ref()
      )

    mob = build(:mob_state, instance_id: 300, x: 60, y: 60)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())

    for {id, attrs} <- [
          {@party_member_id, [party_id: @party]},
          {@guild_member_id, [guild_id: @guild]}
        ] do
      player = build(:player_state, [character_id: id, x: 40, y: 40] ++ attrs)
      :ok = UnitRegistry.register_player(player, self())
    end

    %{
      own_wall: place(manager, wall(1, {:player, @caster_id}, {50, 51})),
      party_wall: place(manager, wall(2, {:player, @party_member_id}, {49, 51})),
      guild_wall: place(manager, wall(3, {:player, @guild_member_id}, {51, 51})),
      mob_wall: place(manager, wall(4, {:mob, 300}, {49, 49})),
      trap: place(manager, trap(5, {51, 50})),
      pneuma: place(manager, pneuma(6, {50, 49}))
    }
  end

  test "Heal, Blessing, Kyrie and Assumptio at an Ice Wall or a trap pay and change nothing",
       ctx do
    for {skill_id, sp} <- [{@heal, 13}, {@blessing, 28}, {@kyrie, 20}, {@assumptio, 20}],
        cell <- [ctx.mob_wall, ctx.trap] do
      caster = caster(skill_id)

      assert {:ok, cast} = Interpreter.cast(caster, skill_id, 1, {:unit, cell.cell_id})
      assert sp_spent(caster, cast) == sp, "skill #{skill_id} at cell #{cell.cell_id}"
    end
  end

  test "a Blessing scroll read at a trap succeeds", %{trap: trap} do
    assert {:ok, _caster} =
             ItemCast.complete_item_cast(caster(@blessing), @blessing, 1, {:unit, trap.cell_id})
  end

  test "Chemical Protection at a skill unit fails with its SP spent and its bottle spared", %{
    trap: trap
  } do
    caster = caster(@cp_weapon, items: [@coating_bottle])

    assert {:failed, cast, :invalid_target} =
             Interpreter.cast(caster, @cp_weapon, 1, {:unit, trap.cell_id})

    assert sp_spent(caster, cast) == 30
    assert item_count(cast, @coating_bottle) == 10
  end

  @tag game_mode: :renewal
  test "renewal Flame Launcher at its own Ice Wall shows itself and spends its Scarlet Point", %{
    own_wall: wall
  } do
    caster = caster(@flame_launcher, items: [@scarlet_point])

    assert {:ok, cast} = Interpreter.cast(caster, @flame_launcher, 1, {:unit, wall.cell_id})
    assert item_count(cast, @scarlet_point) == 9
  end

  @tag game_mode: :pre_renewal
  test "classic Flame Launcher at its own Ice Wall fails with its Red Blood spent", %{
    own_wall: wall
  } do
    caster = caster(@flame_launcher, items: [@red_blood])

    assert {:failed, cast, :endow_failed} =
             Interpreter.cast(caster, @flame_launcher, 1, {:unit, wall.cell_id})

    assert item_count(cast, @red_blood) == 9
  end

  test "Potion Pitcher at its own Ice Wall spends the potion", %{own_wall: wall} do
    caster = caster(@potion_pitcher, items: [@red_potion])

    assert {:ok, cast} = Interpreter.cast(caster, @potion_pitcher, 1, {:unit, wall.cell_id})
    assert item_count(cast, @red_potion) == 9
  end

  describe "party-only and guild-only support at a skill unit" do
    test "Devotion pays and fails at its own or a party member's Ice Wall", ctx do
      for wall <- [ctx.own_wall, ctx.party_wall] do
        caster = caster(@devotion)

        assert {:failed, cast, :invalid_target} =
                 Interpreter.cast(caster, @devotion, 1, {:unit, wall.cell_id})

        assert sp_spent(caster, cast) == 25
      end
    end

    test "Devotion is refused unpaid at a guild member's or a monster's Ice Wall and a trap",
         ctx do
      for cell <- [ctx.guild_wall, ctx.mob_wall, ctx.trap] do
        assert {:error, :invalid_target} =
                 Interpreter.cast(caster(@devotion), @devotion, 1, {:unit, cell.cell_id})
      end
    end

    test "Potion Pitcher also reaches a guild member's Ice Wall", %{guild_wall: wall} do
      caster = caster(@potion_pitcher, items: [@red_potion])

      assert {:ok, _cast} = Interpreter.cast(caster, @potion_pitcher, 1, {:unit, wall.cell_id})
    end
  end

  describe "a skill unit that is no combat target (a Pneuma cell)" do
    test "a support skill pays and changes nothing", %{pneuma: cell} do
      for {skill_id, sp} <- [{@heal, 13}, {@blessing, 28}, {@kyrie, 20}, {@assumptio, 20}] do
        caster = caster(skill_id)

        assert {:ok, cast} = Interpreter.cast(caster, skill_id, 1, {:unit, cell.cell_id})
        assert sp_spent(caster, cast) == sp, "skill #{skill_id}"
      end
    end

    test "a party-only support skill is refused unpaid", %{pneuma: cell} do
      assert {:error, :invalid_target} =
               Interpreter.cast(caster(@devotion), @devotion, 1, {:unit, cell.cell_id})
    end

    test "an attack skill starts its cast and fails unpaid as the cast ends", %{pneuma: cell} do
      target = {:unit, cell.cell_id}

      assert {:casting, casting, _info} =
               Interpreter.begin_cast(caster(@fire_bolt), @fire_bolt, 1, target)

      assert {:error, :invalid_target} = Interpreter.complete_cast(casting, @fire_bolt, 1, target)
    end

    test "an instant attack skill fails unpaid", %{pneuma: cell} do
      assert {:error, :invalid_target} =
               Interpreter.cast(caster(@estimation), @estimation, 1, {:unit, cell.cell_id})
    end

    test "Steal Coin fails as on any target that is no monster", %{pneuma: cell} do
      assert {:error, :skill_failed} =
               Interpreter.cast(caster(@steal_coin), @steal_coin, 1, {:unit, cell.cell_id})
    end

    test "Turn Undead fails silently as on any target that is not undead", %{pneuma: cell} do
      assert {:error, {:not_ok, :silent}} =
               Interpreter.cast(caster(@turn_undead), @turn_undead, 1, {:unit, cell.cell_id})
    end

    @tag game_mode: :pre_renewal
    test "classic Backstab from the front of the north-facing unit fails silently", %{
      pneuma: cell
    } do
      assert {:error, :target_restricted} =
               Interpreter.cast(caster(@backstab), @backstab, 1, {:unit, cell.cell_id})
    end

    @tag game_mode: :renewal
    test "renewal Backstab, which checks no facing, fails as any attack skill", %{pneuma: cell} do
      assert {:error, :invalid_target} =
               Interpreter.cast(caster(@backstab), @backstab, 1, {:unit, cell.cell_id})
    end
  end

  test "Resurrection does not begin at a skill unit, which is neither dead nor undead", ctx do
    for cell <- [ctx.own_wall, ctx.trap, ctx.pneuma] do
      caster = caster(@resurrection, items: [@blue_gemstone])

      assert {:error, :target_restricted} =
               Interpreter.begin_cast(caster, @resurrection, 1, {:unit, cell.cell_id})
    end
  end

  test "the boss checks of Pang Voice and Head Crush pass an Ice Wall", %{mob_wall: wall} do
    target = {:unit, wall.cell_id}

    assert {:casting, _casting, _info} =
             Interpreter.begin_cast(caster(@pang_voice), @pang_voice, 1, target, learned?: false)

    assert :ok = LkHeadcrush.validate(build(:mob_state, instance_id: 301), target, 1, nil)
  end

  describe "a homunculus caster" do
    test "Caprice strikes an Ice Wall", %{mob_wall: wall} do
      caster = homunculus()
      test_pid = self()
      stub(Config, :delay_battle_damage?, fn -> false end)

      stub(Manager, :damage_targetable_cell, fn pid, id, damage, source ->
        send(test_pid, {:wall_hit, id, damage, source})
        call_original(Manager, :damage_targetable_cell, [pid, id, damage, source])
      end)

      assert {:instant, cast, _effects} =
               Interpreter.begin_cast(caster, @caprice, 1, {:unit, wall.cell_id})

      assert caster.sp - cast.sp == 22
      assert_received {:wall_hit, cell_id, damage, {:homunculus, 1_500_001}}
      assert cell_id == wall.cell_id
      assert damage > 0
    end

    test "its owner's attack command strikes an Ice Wall", %{mob_wall: wall} do
      test_pid = self()
      stub(Config, :delay_battle_damage?, fn -> false end)

      stub(Manager, :damage_targetable_cell, fn pid, id, damage, source ->
        send(test_pid, {:wall_hit, id, damage, source})
        call_original(Manager, :damage_targetable_cell, [pid, id, damage, source])
      end)

      session = %SessionState{
        game_state: caster(@caprice),
        connection_pid: self(),
        homunculus: homunculus()
      }

      assert {:reply, :ok, _session} =
               CommandHandler.call({:attack, wall.cell_id}, {self(), make_ref()}, session)

      assert_received {:wall_hit, cell_id, damage, {:homunculus, 1_500_001}}
      assert cell_id == wall.cell_id
      assert damage > 0
    end

    test "a walking one aimed at a Pneuma cell stops before its cast fails as it ends", %{
      pneuma: cell
    } do
      timer_ref = :erlang.start_timer(60_000, self(), :unused)
      homunculus = %{homunculus() | action_state: :moving, movement_state: :moving}

      session = %SessionState{
        game_state: caster(@caprice),
        connection_pid: self(),
        homunculus: homunculus,
        homunculus_runtime: %Runtime{
          private_dirty: false,
          movement_timer_ref: timer_ref,
          movement_path: [{51, 50}]
        }
      }

      command = {:cast_skill, @caprice, 1, {:target_id, cell.cell_id}}

      assert {:reply, {:error, :invalid_target}, failed} =
               CommandHandler.call(command, {self(), make_ref()}, session)

      assert failed.homunculus.movement_state == :standing
      assert failed.homunculus.sp == 100
      assert failed.homunculus_runtime.movement_timer_ref == nil
    end

    test "Caprice aimed by its owner at a Pneuma cell fails unpaid as the cast ends", %{
      pneuma: cell
    } do
      session = %SessionState{
        game_state: caster(@caprice),
        connection_pid: self(),
        homunculus: homunculus()
      }

      command = {:cast_skill, @caprice, 1, {:target_id, cell.cell_id}}

      assert {:reply, {:error, :invalid_target}, ^session} =
               CommandHandler.call(command, {self(), make_ref()}, session)
    end
  end

  defp homunculus do
    build(:homunculus_state,
      class_id: 6_004,
      lifecycle: :active,
      learned_skills: %{@caprice => 1},
      world_gid: 1_500_001,
      owner_character_id: @caster_id,
      level: 50,
      hp: 1_000,
      max_hp: 1_000,
      sp: 100,
      max_sp: 100,
      int: 50,
      dex: 50,
      combat_stats: %{
        build(:homunculus_state).combat_stats
        | matk: 100,
          matk_min: 100,
          matk_max: 100,
          atk: 100,
          atk_min: 100,
          atk_max: 100,
          hit: 100
      },
      map_name: "prontera",
      x: 50,
      y: 50,
      action_state: :idle,
      movement_state: :standing
    )
  end

  defp caster(skill_id, opts \\ []) do
    inventory =
      opts
      |> Keyword.get(:items, [])
      |> Enum.with_index(1)
      |> Map.new(fn {item_id, index} ->
        {index, %InventoryItem{id: index, nameid: item_id, amount: 10, identify: 1}}
      end)

    caster =
      build(:player_state,
        character_id: @caster_id,
        x: 50,
        y: 50,
        party_id: @party,
        guild_id: @guild,
        inventory: inventory,
        stats: %{
          combat_stats: %CombatStats{heal_matk_min: 0, heal_matk_max: 0},
          current_state: %{hp: 5_000, sp: 5_000},
          derived_stats: %{max_hp: 5_000, max_sp: 5_000},
          progression: %{
            job_id: 0,
            base_level: 99,
            job_level: 50,
            learned_skills: %{skill_id => 1}
          }
        }
      )

    UnitRegistry.unregister_player(@caster_id)
    :ok = UnitRegistry.register_player(caster, self())
    :ok = SpatialIndex.add_player(@caster_id, 50, 50, caster.map_name)
    caster
  end

  defp sp_spent(before, after_cast),
    do: before.stats.current_state.sp - after_cast.stats.current_state.sp

  defp item_count(%{inventory: inventory}, item_id) do
    inventory
    |> Map.values()
    |> Enum.filter(&(&1.nameid == item_id))
    |> Enum.map(& &1.amount)
    |> Enum.sum()
  end

  defp place(manager, group) do
    :ok = Manager.register(manager, group)
    [cell] = Storage.get_cells_by_group(group.group_id)
    cell
  end

  defp wall(group_id, placer, center) do
    group(placer,
      group_id: group_id,
      skill_id: 87,
      skill_name: :wz_icewall,
      center: center,
      state: %{
        cell_attrs: %{
          center => %{hp: 200, max_hp: 200, flags: [:targetable, :blocks_movement, :icewall]}
        }
      }
    )
  end

  defp pneuma(group_id, center) do
    group({:mob, 300},
      group_id: group_id,
      skill_id: 25,
      skill_name: :al_pneuma,
      center: center,
      state: %{}
    )
  end

  defp trap(group_id, center) do
    group({:mob, 300},
      group_id: group_id,
      skill_id: 116,
      skill_name: :ht_landmine,
      center: center,
      state: %{trap: %TrapState{reclaim_item_id: 1065}}
    )
  end

  defp group({caster_type, caster_id}, attrs) do
    struct!(
      Group,
      %{
        level: 1,
        caster_id: caster_id,
        caster_type: caster_type,
        map_name: "prontera",
        cells: [attrs[:center]],
        next_tick_at: 1_000,
        expires_at: 10_000,
        interval: 1_000,
        visibility: :public
      }
      |> Map.merge(Map.new(attrs))
    )
  end
end
