defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgRaidTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgRaid
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "players require Hiding while mob casters bypass the requirement" do
    player = %PlayerState{character_id: 1_000}

    mob =
      %MobState{
        instance_id: 2_000,
        mob_id: 1,
        mob_data: Aesir.TestMob.definition(),
        spawn_ref: nil,
        x: 0,
        y: 0,
        map_name: "prontera",
        hp: 1,
        sp: 0,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 1, max_sp: 0)

    assert {:error, :requires_hiding} =
             RgRaid.begin_attempt(player, :self, 1, RgRaid.definition())

    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_hiding)

    assert {:ok, ^player} = RgRaid.begin_attempt(player, :self, 1, RgRaid.definition())
    assert {:ok, ^mob} = RgRaid.begin_attempt(mob, :self, 1, RgRaid.definition())
  end

  @tag game_mode: :renewal
  test "breaks Hiding and hits each nearby enemy, applying riders only for the target whose notice arrives" do
    caster = build(:player_state, character_id: 1_000, map_name: "prontera", x: 150, y: 150)
    hit_target = mob(2_000, 151, 150)
    other_target = mob(2_001, 149, 150)

    expect(StatusInterpreter, :remove_status, fn :player, 1_000, :sc_hiding -> :ok end)

    stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 2 ->
      [
        {:player, caster.character_id},
        {:mob, hit_target.instance_id},
        {:mob, other_target.instance_id}
      ]
    end)

    :ok = UnitRegistry.register_unit(:mob, 2_000, MobState, hit_target, self())
    :ok = UnitRegistry.register_unit(:mob, 2_001, MobState, other_target, self())
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 200, 200)})

    expect(Combat, :execute_skill_attack, 2, fn ^caster, {:mob, target_id}, opts ->
      assert target_id in [2_000, 2_001]
      assert opts[:skill_id] == 214
      assert opts[:skill_level] == 3
      assert opts[:skill_ratio] == 500
      assert opts[:skip_range]

      assert opts[:notify_on_survive] ==
               {self(), RgRaid, {{:player, 1_000}, {:mob, target_id}, 3}}

      :ok
    end)

    expect(StatusInterpreter, :apply_status, 3, fn :mob, 2_000, status_id, opts ->
      assert status_id in [:sc_stun, :sc_blind, :sc_raid]
      assert opts[:val1] == 3
      assert opts[:success_rate] == if(status_id == :sc_raid, do: 100, else: 19)
      if status_id == :sc_raid, do: assert(opts[:duration] == 10_000)
      assert opts[:caster_id] == caster.character_id
      assert opts[:source_type] == :player
      :ok
    end)

    assert {:ok, ^caster} = RgRaid.cast(caster, :self, 3, RgRaid.definition())
    assert :ok = RgRaid.deferred({{:player, 1_000}, {:mob, 2_000}, 3}, caster)
  end

  test "strikes targetable ground cells without trying to inflict character statuses" do
    caster = build(:player_state, character_id: 1_000, map_name: "prontera", x: 150, y: 150)

    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 200, 200)})
    :ok = UnitRegistry.register_unit(:player, 1_000, PlayerState, caster, self())

    manager =
      start_supervised!(
        {Manager,
         name: nil, schedule_tick: fn _, _ -> :ok end, unit_available?: fn _, _, _ -> true end}
      )

    Process.put({Manager, :server}, manager)
    assert {:ok, group} = Unit.place(caster, :wz_icewall, 1, {151, 150})
    cell = Enum.find(Storage.get_cells_by_group(group.group_id), &(&1.x == 151 and &1.y == 150))
    cell_id = cell.cell_id

    stub(StatusInterpreter, :remove_status, fn :player, 1_000, :sc_hiding -> :ok end)

    stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, _ ->
      [{:skill_unit, cell_id}]
    end)

    payload = {{:player, 1_000}, {:skill_unit, cell_id}, 3}

    expect(Combat, :execute_skill_attack, fn ^caster, {:skill_unit, ^cell_id}, opts ->
      assert opts[:notify_on_survive] == {self(), RgRaid, payload}
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = RgRaid.cast(caster, :self, 3, RgRaid.definition())
    assert :ok = RgRaid.deferred(payload, caster)
  end

  defp mob(id, x, y) do
    %MobState{
      instance_id: id,
      mob_id: 1,
      mob_data: Aesir.TestMob.definition(),
      spawn_ref: nil,
      x: x,
      y: y,
      map_name: "prontera",
      hp: 100,
      sp: 0,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)
  end

  @tag game_mode: :pre_renewal
  test "classic strikes within one cell at 100 plus 40 per level with a 30 second blind and no mark" do
    caster = build(:player_state, character_id: 1_000, map_name: "prontera", x: 150, y: 150)
    hit_target = mob(2_000, 151, 150)

    assert RgRaid.definition().splash_radius == 1
    assert RgRaid.definition().sp_cost == List.duplicate(20, 5)

    expect(StatusInterpreter, :remove_status, fn :player, 1_000, :sc_hiding -> :ok end)

    stub(SpatialIndex, :get_all_units_in_range, fn "prontera", 150, 150, 1 ->
      [{:mob, hit_target.instance_id}]
    end)

    :ok = UnitRegistry.register_unit(:mob, 2_000, MobState, hit_target, self())
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 200, 200)})

    expect(Combat, :execute_skill_attack, fn ^caster, {:mob, 2_000}, opts ->
      assert opts[:skill_ratio] == 220
      assert opts[:notify_on_survive] == {self(), RgRaid, {{:player, 1_000}, {:mob, 2_000}, 3}}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, 2, fn :mob, 2_000, status_id, opts ->
      assert status_id in [:sc_stun, :sc_blind]
      assert opts[:val1] == 3
      assert opts[:success_rate] == 19
      assert opts[:duration] == if(status_id == :sc_stun, do: 5_000, else: 30_000)
      :ok
    end)

    assert {:ok, ^caster} = RgRaid.cast(caster, :self, 3, RgRaid.definition())
    assert :ok = RgRaid.deferred({{:player, 1_000}, {:mob, 2_000}, 3}, caster)
  end

  @tag game_mode: :renewal
  test "a monster centres the strike on its row's target" do
    map = MapData.new("raid_centre", 40, 40)
    true = :ets.insert(EtsTable.table_for(:map_cache), {"raid_centre", map})
    {:ok, mob_data} = Mobs.by_id(1002)

    caster =
      build(:mob_state,
        instance_id: 3000,
        mob_data: mob_data,
        map_name: "raid_centre",
        x: 10,
        y: 10
      )

    :ok = SpatialIndex.add_unit(:mob, 3000, 10, 10, "raid_centre")
    :ok = SpatialIndex.add_unit(:player, 4001, 14, 10, "raid_centre")

    far = build(:player_state, character_id: 4002, map_name: "raid_centre", x: 16, y: 10)
    :ok = UnitRegistry.register_unit(:player, 4002, PlayerState, far, self())
    :ok = SpatialIndex.add_unit(:player, 4002, 16, 10, "raid_centre")

    test_pid = self()
    stub(StatusInterpreter, :remove_status, fn _, _, _ -> :ok end)

    stub(Combat, :execute_skill_attack, fn ^caster, target_ref, opts ->
      assert opts[:notify_on_survive] == {test_pid, RgRaid, {{:mob, 3000}, target_ref, 1}}
      send(test_pid, {:struck, target_ref})
      :ok
    end)

    assert {:ok, ^caster} = RgRaid.cast(caster, {:unit, 4001}, 1, RgRaid.definition())
    assert_received {:struck, {:player, 4002}}
  end

  @tag game_mode: :renewal
  test "renewal does not strike an enemy behind a wall from the caster" do
    map = MapData.new("raid_wall", 40, 40) |> MapData.set_cell(11, 10, GatType.wall())
    true = :ets.insert(EtsTable.table_for(:map_cache), {"raid_wall", map})
    {:ok, mob_data} = Mobs.by_id(1002)

    for {id, x} <- [{3001, 12}, {3002, 8}] do
      mob =
        build(:mob_state, instance_id: id, mob_data: mob_data, map_name: "raid_wall", x: x, y: 10)

      :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
      :ok = SpatialIndex.add_unit(:mob, id, x, 10, "raid_wall")
    end

    caster =
      build(:player_state,
        character_id: 4001,
        account_id: 4001,
        x: 10,
        y: 10,
        map_name: "raid_wall"
      )

    test_pid = self()
    stub(StatusInterpreter, :remove_status, fn _, _, _ -> :ok end)

    stub(Combat, :execute_skill_attack, fn ^caster, target_ref, opts ->
      assert opts[:notify_on_survive] == {test_pid, RgRaid, {{:player, 4001}, target_ref, 1}}
      send(test_pid, {:struck, target_ref})
      :ok
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = RgRaid.cast(caster, :self, 1, RgRaid.definition())
    assert_received {:struck, {:mob, 3002}}
    refute_received {:struck, {:mob, 3001}}
  end

  describe "mob Raid row" do
    setup do
      map = "raid_row"
      :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 40, 40)})
      bystander = build(:player_state, map_name: map, x: 11, y: 10)

      caster =
        build(:mob_state, instance_id: bystander.character_id + 1, map_name: map, x: 10, y: 10)

      :ok = SpatialIndex.add_unit(:mob, caster.instance_id, caster.x, caster.y, map)

      :ok =
        UnitRegistry.register_unit(
          :player,
          bystander.character_id,
          PlayerState,
          bystander,
          self()
        )

      :ok = SpatialIndex.add_unit(:player, bystander.character_id, bystander.x, bystander.y, map)

      stub(Combat, :execute_skill_attack, fn attacker, target_ref, opts ->
        assert opts[:notify_on_survive] ==
                 {self(), RgRaid, {{:mob, attacker.instance_id}, target_ref, 1}}

        send(self(), {:struck, target_ref})
        :ok
      end)

      %{caster: caster, bystander_id: bystander.character_id}
    end

    test "aborts when its chosen target has warped away", %{caster: caster} do
      target = build(:player_state, map_name: "raid_destination", x: 10, y: 10)
      id = target.character_id
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, id, target.x, target.y, target.map_name)
      caster = %{caster | target_ref: {:player, id}}

      result = Executor.execute(caster, %{skill_id: 214, level: 1, target: :target})

      refute_received {:struck, _}
      assert result == {:error, :different_map}
    end

    test "a self-target row ignores a player sharing the caster's ID", %{
      caster: caster,
      bystander_id: bystander_id
    } do
      id = caster.instance_id
      player = build(:player_state, character_id: id, map_name: caster.map_name, x: 20, y: 10)
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
      :ok = SpatialIndex.add_unit(:player, id, player.x, player.y, player.map_name)

      Executor.execute(caster, %{skill_id: 214, level: 1, target: :self})

      assert_received {:struck, {:player, ^bystander_id}}
      refute_received {:struck, {:player, ^id}}
    end
  end
end
