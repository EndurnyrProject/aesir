defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjSuitonTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjSuiton
  alias Aesir.ZoneServer.Mmo.Skills.Sage.ElementField
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "prontera"
  @center {150, 150}
  @ice_stone 7522

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    manager =
      start_supervised!(
        {Manager,
         name: nil,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _type, _id, _map -> true end}
      )

    Process.put({Manager, :server}, manager)
    stub(Cell, :traversable?, fn _map, _x, _y -> true end)
    stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)
    allow(Cell, self(), manager)
    {:ok, manager: manager}
  end

  describe "penalized?/2" do
    test "on a versus map the caster and its party are penalized" do
      caster = player(1, @center, party_id: 7)
      member = player(2, {151, 150}, party_id: 7)

      for {map, flag} <- [{"suiton_pvp", :pvp}, {"suiton_gvg_dungeon", :gvg_dungeon}] do
        :ok = MapFlags.set_runtime(map, flag, true)
        group = field(caster, map_name: map)

        assert NjSuiton.penalized?(group, member)
        assert NjSuiton.penalized?(group, caster)
      end
    end

    test "off versus ground a player's field penalizes only the caster's enemies" do
      caster = player(1, @center, party_id: 7)
      member = player(2, {151, 150}, party_id: 7)
      stranger = player(3, {152, 150})
      enemy = mob(10, {153, 150})
      group = field(caster)

      assert NjSuiton.penalized?(group, enemy)
      refute NjSuiton.penalized?(group, member)
      refute NjSuiton.penalized?(group, stranger)
      refute NjSuiton.penalized?(group, caster)
    end

    test "a monster's field penalizes players and not other monsters" do
      caster = mob(10, @center)
      target = player(1, {151, 150})
      other = mob(11, {152, 150})
      group = field(caster)

      assert NjSuiton.penalized?(group, target)
      refute NjSuiton.penalized?(group, other)
      refute NjSuiton.penalized?(group, caster)
    end
  end

  describe "the placed field" do
    test "a unit stepping onto a level 10 cell is penalized and stopped", %{manager: manager} do
      caster = player(1, {140, 140})
      enemy = mob(10, {160, 160})
      assert {:ok, _group} = place(caster, 10)

      :ok = step(manager, enemy, {160, 160}, {154, 154})

      assert %{val1: 10, val2: 8, val3: 50} = StatusStorage.get_status(:mob, 10, :sc_suiton)
      assert_receive {:"$gen_cast", {:movement, :force_stop}}
    end

    test "the caster and its party standing on it take no penalty off versus ground" do
      player(1, @center, party_id: 7)
      player(2, {151, 150}, party_id: 7)

      assert {:ok, _group} = place({:player, 1}, 1)

      assert %{val2: 0, val3: 0} = StatusStorage.get_status(:player, 1, :sc_suiton)
      assert %{val2: 0, val3: 0} = StatusStorage.get_status(:player, 2, :sc_suiton)
      refute_receive {:"$gen_cast", {:movement, :force_stop}}, 50
    end

    test "a field whose caster is gone grants nothing, for a player or a monster caster", %{
      manager: manager
    } do
      for {caster_type, mover} <- [{:player, mob(10, {160, 160})}, {:mob, player(2, {160, 160})}] do
        {mover_type, mover_id} = mover
        caster = {caster_type, 50 + mover_id}
        group = live_field(caster)
        :ok = Manager.register(manager, group)

        :ok = step(manager, mover, {160, 160}, {150, 150})
        refute StatusStorage.has_status?(mover_type, mover_id, :sc_suiton)

        register_caster(caster)
        :ok = step(manager, mover, {150, 150}, {151, 151})
        assert %{val2: 0, val3: 50} = StatusStorage.get_status(mover_type, mover_id, :sc_suiton)

        :ok = step(manager, mover, {151, 151}, {160, 160})
        :ok = Manager.destroy(manager, group.group_id)
      end
    end

    test "leaving ends the status, and standing on the field never grants it again", %{
      manager: manager
    } do
      caster = player(1, {140, 140})
      enemy = mob(10, @center)
      assert {:ok, group} = place(caster, 1)
      assert StatusStorage.has_status?(:mob, 10, :sc_suiton)

      StatusInterpreter.remove_status(:mob, 10, :sc_suiton)
      :ok = Manager.tick(manager, group.created_at + 5_000)
      refute StatusStorage.has_status?(:mob, 10, :sc_suiton)

      :ok = step(manager, enemy, @center, {151, 151})
      assert StatusStorage.has_status?(:mob, 10, :sc_suiton)

      :ok = step(manager, enemy, {151, 151}, {152, 152})
      refute StatusStorage.has_status?(:mob, 10, :sc_suiton)
    end

    test "a holder warped or teleported off the field loses it" do
      caster = player(1, {140, 140})
      warped = player(2, @center)
      teleported = mob(10, {151, 150})
      assert {:ok, _group} = place(caster, 1)
      assert StatusStorage.has_status?(:player, 2, :sc_suiton)
      assert StatusStorage.has_status?(:mob, 10, :sc_suiton)

      :ok = Trigger.on_removed(warped)
      :ok = Trigger.on_removed(teleported)

      refute StatusStorage.has_status?(:player, 2, :sc_suiton)
      refute StatusStorage.has_status?(:mob, 10, :sc_suiton)
    end

    test "caster death keeps the water field until departure", %{manager: manager} do
      {:player, caster_id} = caster = player(1, {140, 140})
      mob(10, @center)
      assert {:ok, group} = place(caster, 1)

      assert :ok = Lifecycle.publish_death(:player, caster_id, @map)
      assert :ok = Manager.tick(manager, group.created_at + 100)
      assert Storage.get(group.group_id)
      assert StatusStorage.has_status?(:mob, 10, :sc_suiton)

      assert :ok = Lifecycle.publish_departure(:player, caster_id, @map, :disconnect)
      assert :ok = Manager.tick(manager, group.created_at + 200)
      refute Storage.get(group.group_id)
      refute StatusStorage.has_status?(:mob, 10, :sc_suiton)
    end

    test "replacing the caster's Deluge keeps its own duration", %{manager: manager} do
      caster = player(1, {140, 140})
      now = Manager.default_clock()

      deluge =
        live_field(caster,
          skill_id: 286,
          skill_name: :sa_deluge,
          cells: [{100, 100}],
          center: {100, 100},
          expires_at: now + 300_000,
          lifecycle_policy: ElementField.policy(true)
        )

      :ok = Manager.register(manager, deluge)
      assert {:ok, suiton} = place(caster, 1)

      refute Storage.get(deluge.group_id)
      assert %Group{created_at: created_at, expires_at: expires_at} = Storage.get(suiton.group_id)
      assert expires_at - created_at == 15_000
    end
  end

  test "a cast whose every cell is refused still spends its SP and Ice Stone" do
    stub(Cell, :traversable?, fn _map, _x, _y -> false end)

    caster =
      %PlayerState{
        character_id: 1_000,
        map_name: @map,
        x: 145,
        y: 145,
        inventory: %{0 => %InventoryItem{nameid: @ice_stone, amount: 1, equip: 0}},
        pending_inventory_persist: [],
        stats: %{
          combat_stats: %CombatStats{},
          current_state: %{sp: 100},
          progression: %{learned_skills: %{538 => 1}}
        }
      }
      |> PlayerStateFixture.build()

    assert {:ok, updated} = Interpreter.complete_cast(caster, 538, 1, {:ground, 150, 150})

    assert updated.stats.current_state.sp == 85
    assert updated.inventory == %{}
    assert Storage.get_groups_by_caster(:player, 1_000) == []
  end

  defp player(id, {x, y}, attrs \\ []) do
    state =
      %Character{
        id: id,
        account_id: id,
        name: "Suiton#{id}",
        class: 9,
        sex: "M",
        last_map: @map,
        last_x: x,
        last_y: y,
        base_level: 99,
        hp: 100,
        sp: 100
      }
      |> PlayerState.new()
      |> struct!(attrs)

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, id, x, y, @map)
    {:player, id}
  end

  defp mob(id, {x, y}) do
    state = build(:mob_state, instance_id: id, map_name: @map, x: x, y: y)
    :ok = UnitRegistry.register_unit(:mob, id, MobState, state, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
    {:mob, id}
  end

  defp register_caster({:player, id}), do: player(id, {120, 120})
  defp register_caster({:mob, id}), do: mob(id, {120, 120})

  defp field({caster_type, caster_id}, attrs \\ []) do
    build(
      :skill_unit_group,
      Keyword.merge(
        [
          skill_id: 538,
          skill_name: :nj_suiton,
          level: 1,
          caster_type: caster_type,
          caster_id: caster_id,
          map_name: @map,
          center: @center
        ],
        attrs
      )
    )
  end

  defp live_field(caster, attrs \\ []) do
    now = Manager.default_clock()

    field(
      caster,
      Keyword.merge(
        [
          cells: for(x <- 149..151, y <- 149..151, do: {x, y}),
          created_at: now,
          cast_ended_at: now,
          expires_at: now + 15_000,
          interval: 1_000,
          visibility: :public,
          lifecycle_policy: %{ElementField.policy() | family_clear: :always}
        ],
        attrs
      )
    )
  end

  defp place({type, id} = caster, level) do
    {:ok, {_module, state, _pid}} = UnitRegistry.get_unit(type, id)
    Unit.place_group(field(caster, level: level), {state.x, state.y})
  end

  defp step(manager, {type, id} = mover, {old_x, old_y}, {x, y}) do
    :ok = SpatialIndex.update_unit_position(type, id, x, y, @map)
    Manager.step(manager, mover, {@map, old_x, old_y}, {@map, x, y})
  end
end
