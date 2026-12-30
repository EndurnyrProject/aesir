defmodule Aesir.ZoneServer.Mmo.Skills.Swordsman.SmMagnumTest do
  use ExUnit.Case, async: true
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  setup :set_mimic_from_context
  setup :disable_delay
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skills.Archer.AcShower
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmMagnum
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry, as: StatusRegistry
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Modifiers
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!

  @tag game_mode: :renewal
  test "cast/4 resolves caster-centered mob-native blow before raising the fire aura" do
    {:ok, definition} = Catalog.by_id(7)

    caster = %PlayerState{
      character_id: 42,
      map_name: "magnum",
      x: 10,
      y: 20,
      stats: %Stats{
        modifiers: %Modifiers{equipment: %{{:add_skill_blow, definition.id} => 3}}
      }
    }

    level = 3
    duration = Enum.at(definition.duration, level - 1)

    expect(Combat, :execute_splash_attack, fn ^caster, {10, 20}, 2, opts ->
      assert caster.stats.modifiers.equipment[{:add_skill_blow, definition.id}] == 3
      assert opts[:skill_id] == definition.id
      assert opts[:skill_level] == level
      assert is_function(opts[:skill_ratio], 1)
      assert opts[:element] == :fire
      assert opts[:skip_crit] == true
      assert opts[:base_distance] == 2
      assert opts[:origin] == {10, 20}
      refute Keyword.has_key?(opts, :native_target_types)
      send(self(), :combined_blow_requested)
      [101, 102]
    end)

    reject(&Combat.knockback/5)

    expect(StatusInterpreter, :apply_status, fn :player, 42, :sc_sub_weaponproperty, params ->
      assert params[:val2] == 20
      assert_received :combined_blow_requested
      assert params[:val1] == 3
      assert params[:caster_id] == 42
      assert params[:duration] == duration
      :ok
    end)

    assert {:ok, ^caster} = SmMagnum.cast(caster, :self, level, definition)
  end

  test "renewal trades the long aftercast delay for a two second cooldown" do
    renewal = SmMagnum.definition(:renewal)

    assert renewal.after_cast_delay == List.duplicate(500, 10)
    assert renewal.cooldown == List.duplicate(2_000, 10)
  end

  test "classic declares its source HP requirement at every level" do
    assert SmMagnum.definition(:renewal).hp_cost == []
    assert SmMagnum.definition(:pre_renewal).hp_cost == [20, 20, 19, 19, 18, 18, 17, 17, 16, 16]
  end

  test "classic locks the caster with a long aftercast delay and no cooldown" do
    classic = SmMagnum.definition(:pre_renewal)

    assert classic.after_cast_delay == List.duplicate(2_000, 10)
    assert classic.cooldown == List.duplicate(0, 10)
  end

  @tag game_mode: :renewal
  test "renewal casts regardless of how little health the caster has left" do
    assert SmMagnum.castend_requirement(caster_with_hp(1), :self, 1, definition()) == :ok
    assert SmMagnum.castend_requirement(caster_with_hp(1), :self, 10, definition()) == :ok
  end

  @tag game_mode: :pre_renewal
  test "classic pays SP but does not consume the required HP" do
    caster = caster_with_hp(21)
    cost = SmMagnum.dynamic_cost(caster, :self, 1, definition())

    assert cost.hp == 0
    assert cost.sp == 30
    assert {:ok, commitment} = Cost.prepare(caster, cost)

    committed = Cost.apply_commitment(caster, commitment)
    assert committed.stats.current_state.hp == 21
    assert committed.stats.current_state.sp == 70
  end

  @tag game_mode: :pre_renewal
  test "classic refuses the cast unless the caster is above the level's health reserve" do
    assert SmMagnum.castend_requirement(caster_with_hp(21), :self, 1, definition()) == :ok

    assert SmMagnum.castend_requirement(caster_with_hp(20), :self, 1, definition()) ==
             {:error, :hp_insufficient}

    assert SmMagnum.castend_requirement(caster_with_hp(17), :self, 10, definition()) == :ok

    assert SmMagnum.castend_requirement(caster_with_hp(16), :self, 10, definition()) ==
             {:error, :hp_insufficient}
  end

  defp definition do
    {:ok, definition} = Catalog.by_id(7)
    definition
  end

  defp caster_with_hp(hp) do
    %PlayerState{
      character_id: 1,
      stats: %Stats{current_state: %{hp: hp, sp: 100}}
    }
  end

  test "charges the inner ring more than the outer ring, in both modes" do
    caster = %PlayerState{character_id: 42, map_name: "magnum", x: 10, y: 20}

    for level <- [1, 5, 10] do
      expect(Combat, :execute_splash_attack, fn ^caster, {10, 20}, 2, opts ->
        ratio = opts[:skill_ratio]

        assert ratio.(0) == 100 + 20 * level
        assert ratio.(1) == 100 + 20 * level
        assert ratio.(2) == 100 + 10 * level

        assert opts[:hit_rate_bonus_pct] == 10 * level
        []
      end)

      stub(StatusInterpreter, :apply_status, fn :player, 42, _status, _params -> :ok end)

      assert {:ok, ^caster} = SmMagnum.cast(caster, :self, level, definition())
    end
  end

  test "a monster's level 25 blast reaches four cells at the uncapped inner ratio" do
    {:ok, mob_data} = Mobs.by_id(1002)
    mob = build(:mob_state, instance_id: 77, mob_data: mob_data, x: 10, y: 20)

    expect(Combat, :execute_splash_attack, fn ^mob, {10, 20}, 4, opts ->
      assert opts[:skill_ratio] == 600
      assert opts[:hit_rate_bonus_pct] == 250
      []
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, 77, _status, params ->
      assert params[:duration] == 10_000
      :ok
    end)

    assert {:ok, ^mob} = SmMagnum.cast(mob, {:unit, 77}, 25, definition())
  end

  @tag game_mode: :renewal
  test "renewal raises the aura in its own slot, so an endow survives the cast" do
    caster = %PlayerState{character_id: 42, map_name: "magnum", x: 10, y: 20}
    stub(Combat, :execute_splash_attack, fn _c, _center, _radius, _opts -> [] end)

    expect(StatusInterpreter, :apply_status, fn :player, 42, :sc_sub_weaponproperty, params ->
      assert params[:val1] == 3
      assert params[:val2] == 20
      assert params[:duration] == 10_000
      :ok
    end)

    assert {:ok, ^caster} = SmMagnum.cast(caster, :self, 1, definition())

    # The aura's own status carries no endow in its replace-on-cast list, and no
    # endow names it, so an endow that was already up is untouched by the cast.
    aura = StatusRegistry.get_definition(:sc_sub_weaponproperty)

    assert aura.end_on_start == []
    refute :sc_sub_weaponproperty in StatusRegistry.get_definition(:sc_aspersio).end_on_start
  end

  @tag game_mode: :pre_renewal
  test "classic raises its own aura, which leaves an endow alone" do
    caster = %PlayerState{character_id: 42, map_name: "magnum", x: 10, y: 20}
    stub(Combat, :execute_splash_attack, fn _c, _center, _radius, _opts -> [] end)

    expect(StatusInterpreter, :apply_status, fn :player, 42, :sc_watk_element, params ->
      assert params[:val1] == 3
      assert params[:val2] == 20
      assert params[:duration] == 10_000
      :ok
    end)

    assert {:ok, ^caster} = SmMagnum.cast(caster, :self, 1, definition())

    # The aura replaces only an earlier aura, and no endow names it.
    assert StatusRegistry.get_definition(:sc_watk_element).end_on_start == [:sc_watk_element]
    refute :sc_watk_element in StatusRegistry.get_definition(:sc_aspersio).end_on_start
  end

  describe "magnum_wall_test" do
    setup :setup_ets_tables

    setup do
      map = MapData.new("magnum_wall", 40, 40) |> MapData.set_cell(11, 10, GatType.wall())
      true = :ets.insert(EtsTable.table_for(:map_cache), {"magnum_wall", map})
      {:ok, mob_data} = Mobs.by_id(1002)

      for {id, x} <- [{3001, 12}, {3002, 9}] do
        mob =
          build(:mob_state,
            instance_id: id,
            mob_data: mob_data,
            map_name: "magnum_wall",
            x: x,
            y: 10
          )

        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
        :ok = SpatialIndex.add_unit(:mob, id, x, 10, "magnum_wall")
      end

      caster =
        PlayerState.new(%Character{
          id: 4001,
          account_id: 4001,
          name: "Breaker",
          last_map: "magnum_wall",
          last_x: 10,
          last_y: 10,
          class: 1,
          sex: "M",
          base_level: 20,
          job_level: 20,
          hp: 100,
          sp: 100,
          str: 20,
          dex: 20,
          vit: 10,
          agi: 10,
          int: 10,
          luk: 0
        })

      test_pid = self()
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
      stub(StatusInterpreter, :apply_status, fn _, _, _, _ -> :ok end)

      stub(Combat, :execute_splash_attack, fn caster, center, radius, opts ->
        struck = call_original(Combat, :execute_splash_attack, [caster, center, radius, opts])
        send(test_pid, {:struck, Enum.sort(struck)})
        struck
      end)

      %{caster: caster}
    end

    test "Magnum Break does not strike an enemy behind a wall from the caster", %{caster: caster} do
      assert {:ok, _caster} = SmMagnum.cast(caster, :self, 1, definition())
      assert_received {:struck, [3002]}
    end

    test "a monster's blast knocks back a player it hits", %{caster: caster} do
      {:ok, mob_data} = Mobs.by_id(1002)

      mob =
        build(:mob_state,
          instance_id: 3003,
          mob_data: mob_data,
          map_name: "magnum_wall",
          x: 10,
          y: 10
        )

      player = %{caster | character_id: 4002, y: 12}
      :ok = UnitRegistry.register_unit(:player, 4002, PlayerState, player, self())
      :ok = SpatialIndex.add_unit(:player, 4002, 10, 12, "magnum_wall")

      assert {:ok, ^mob} = SmMagnum.cast(mob, {:unit, 3003}, 1, definition())
      assert_received {:struck, [4002]}
      assert_received {:"$gen_cast", {:movement, {:knockback, 10, 12, "magnum_wall", 10, 14}}}
    end

    test "Arrow Shower does not strike an enemy behind a wall from the blast centre", %{
      caster: caster
    } do
      assert {:ok, _caster} = AcShower.cast(caster, {:ground, 10, 10}, 10, AcShower.definition())
      assert_received {:struck, [3002]}
    end
  end
end
