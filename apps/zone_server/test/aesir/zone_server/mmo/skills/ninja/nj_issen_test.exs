defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjIssenTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjIssen
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.WeaponHand
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :disable_delay

  setup do
    id = System.unique_integer([:positive])

    caster =
      Aesir.Factory.build(:character,
        id: id,
        account_id: id,
        last_map: "prontera",
        last_x: 150,
        last_y: 150
      )
      |> PlayerState.new()

    caster = put_in(caster.stats.derived_stats.max_hp, 6000)
    caster = put_in(caster.stats.current_state.hp, 3000)
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    mob = build(:mob_state, instance_id: id + 1, x: 152, y: 150)
    mob = %{mob | calculated: %{mob.calculated | def: 10, def2: 20}}
    UnitRegistry.register_unit(:player, id, PlayerState, caster, self())
    register_mob(mob)

    stub(MobSession, :apply_damage, fn _pid, amount, _source, info ->
      send(self(), {:damage, amount, info})
      :ok
    end)

    %{caster: caster, mob: mob}
  end

  test "players need Nen; only classic refuses at one HP", %{caster: caster} do
    assert {:error, :skill_failed} = NjIssen.begin_attempt(caster, nil, 10, nil)
    :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_nen)
    assert {:ok, ^caster} = NjIssen.begin_attempt(caster, nil, 10, nil)
    low = put_in(caster.stats.current_state.hp, 1)
    result = NjIssen.begin_attempt(low, nil, 10, nil)

    if GameMode.mode() == :renewal,
      do: assert(result == {:ok, low}),
      else: assert(result == {:error, :skill_failed})
  end

  test "Final Strike drains before resetting HP and keeps the SP gain", %{
    caster: caster,
    mob: mob
  } do
    caster = put_in(caster.stats.derived_stats.max_sp, 100)
    caster = put_in(caster.stats.current_state.sp, 10)
    caster = put_in(caster.stats.modifiers.equipment, %{hp_drain_value: 20, sp_drain_value: 7})
    DirectoryHelpers.receive_as(caster.character_id)
    UnitRegistry.update_unit_state(:player, caster.character_id, caster)
    StatusStorage.apply_status(:player, caster.character_id, :sc_nen)

    {expected_hp, {:ok, spent}} =
      case GameMode.mode() do
        :renewal -> {60, strike(caster, mob)}
        :pre_renewal -> {1, NjIssen.cast(caster, {:unit, {:mob, mob.instance_id}}, 10, nil)}
      end

    assert spent.stats.current_state.hp == expected_hp
    assert spent.stats.current_state.sp == 17
    refute_received {:combat, {:apply_heal, _, _}}
  end

  describe "renewal" do
    @describetag game_mode: :renewal

    test "wraps the weapon hit, subtracts status DEF, and splits by remaining images", %{
      caster: caster,
      mob: mob
    } do
      caster =
        put_in(caster.stats.combat_stats.physical_attack, %{
          caster.stats.combat_stats.physical_attack
          | status_atk: 0,
            flat_atk: 1043
        })

      # 1043 * 4010 / 4100, less 20 soft defense, gives exactly 1000 inner ATK.
      strike(caster, mob)
      assert_received {:damage, 7970, %{div: 1, weapon_flag?: true, is_short: false}}

      StatusStorage.apply_status(:player, caster.character_id, :sc_bunsinjyutsu, val2: 5)
      strike(caster, mob)
      assert_received {:damage, 17_570, %{div: 7}}
      assert %{val2: 5} = StatusStorage.get_status(:player, caster.character_id, :sc_bunsinjyutsu)
    end

    test "the skill attack bonus doubles both the inner ATK and the outer misc damage", %{
      caster: caster,
      mob: mob
    } do
      caster =
        put_in(caster.stats.combat_stats.physical_attack, %{
          caster.stats.combat_stats.physical_attack
          | status_atk: 0,
            flat_atk: 1043
        })

      caster = put_in(caster.stats.modifiers.equipment, %{{:skill_atk, 544} => 100})
      strike(caster, mob)
      assert_received {:damage, 25_940, _}
    end

    test "a target race card reduces the misc hit once for a player and both stages for a mob", %{
      caster: caster,
      mob: mob
    } do
      target = %{caster | character_id: caster.character_id + 2}
      target = put_in(target.stats.combat_stats.soft_def, 5)
      target = put_in(target.stats.modifiers.equipment, %{{:subrace, :all} => 20})
      UnitRegistry.register_unit(:player, target.character_id, PlayerState, target, self())
      SpatialIndex.add_unit(:player, target.character_id, 152, 150, target.map_name)
      stub(Targeting, :validate_enemy, fn _, _ -> :ok end)

      stub(PlayerSession, :apply_damage, fn _pid, amount, _source, _info ->
        send(self(), {:received_damage, amount})
        :ok
      end)

      payload = {:strike, {:player, target.character_id}, 10}

      # Both weapon bases are 105; 5 soft DEF leaves 100 before target cards.
      caster =
        put_in(caster.stats.combat_stats.physical_attack, %{
          caster.stats.combat_stats.physical_attack
          | status_atk: 0,
            flat_atk: 105
        })

      NjIssen.movement_step(payload, caster, %{})
      assert_received {:received_damage, 2796}

      mob = %{
        mob
        | hp: 3000,
          calculated: %{mob.calculated | max_hp: 6000, batk: 0, watk_min: 105, watk_max: 105}
      }

      NjIssen.movement_step(payload, mob, %{})
      assert_received {:received_damage, 2716}
    end

    test "a refused slide strikes in place; a blocked hit still sets HP and ends Berserk, Nen and Hiding",
         %{caster: caster, mob: mob} do
      for status <- [:sc_sv_roottwist, :sc_berserk, :sc_nen, :sc_hiding],
          do: StatusStorage.apply_status(:player, caster.character_id, status)

      StatusStorage.apply_status(:mob, mob.instance_id, :sc_pneuma)
      assert {:ok, spent} = NjIssen.cast(caster, {:unit, {:mob, mob.instance_id}}, 10, nil)
      assert spent.pending_forced_movement == nil
      assert_received {:damage, 0, _}
      assert spent.stats.current_state.hp == 60

      for status <- [:sc_berserk, :sc_nen, :sc_hiding],
          do: refute(StatusStorage.has_status?(:player, caster.character_id, status))
    end

    test "issen step target gone: death, departure or another map suppresses damage but still ends Berserk, Nen and Hiding",
         %{caster: caster, mob: mob} do
      for outcome <- [:dead, :departed, :another_map] do
        register_mob(mob)

        for status <- [:sc_berserk, :sc_nen, :sc_hiding],
            do: StatusStorage.apply_status(:player, caster.character_id, status)

        {:ok, staged} = NjIssen.cast(caster, {:unit, {:mob, mob.instance_id}}, 10, nil)

        assert %{x: 154, y: 150, then: [{:call, NjIssen, payload}]} =
                 staged.pending_forced_movement

        assert staged.stats.current_state.hp == 3000

        case outcome do
          :dead ->
            UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | hp: 0, is_dead: true})

          :departed ->
            UnitRegistry.unregister_unit(:mob, mob.instance_id)

          :another_map ->
            register_mob(%{mob | map_name: "izlude"})
        end

        {:ok, spent} = NjIssen.movement_step(payload, %{staged | x: 154}, %{})
        refute_received {:damage, _, _}
        assert spent.stats.current_state.hp == 60

        for status <- [:sc_berserk, :sc_nen, :sc_hiding],
            do: refute(StatusStorage.has_status?(:player, caster.character_id, status))
      end
    end

    test "a target whose struck snapshot is on another map is not hit, and the caster still finishes",
         %{caster: caster, mob: mob} do
      for status <- [:sc_nen, :sc_hiding],
          do: StatusStorage.apply_status(:player, caster.character_id, status)

      UnitRegistry.update_unit_state(:mob, mob.instance_id, %{mob | map_name: "izlude"})
      {:ok, spent} = strike(caster, mob)
      refute_received {:damage, _, _}
      assert spent.stats.current_state.hp == 60

      for status <- [:sc_nen, :sc_hiding],
          do: refute(StatusStorage.has_status?(:player, caster.character_id, status))
    end

    test "a player a warp detached from the map is not hit while its snapshot is still there, and the caster still finishes",
         %{caster: caster} do
      target = %{caster | character_id: caster.character_id + 2}
      UnitRegistry.register_unit(:player, target.character_id, PlayerState, target, self())
      SpatialIndex.add_unit(:player, target.character_id, 152, 150, target.map_name)
      stub(Targeting, :validate_enemy, fn _, _ -> :ok end)

      stub(PlayerSession, :apply_damage, fn _pid, amount, _source, _info ->
        send(self(), {:received_damage, amount})
        :ok
      end)

      payload = {:strike, {:player, target.character_id}, 10}
      NjIssen.movement_step(payload, caster, %{})
      assert_received {:received_damage, damage} when damage > 0

      SpatialIndex.remove_player(target.character_id)

      for status <- [:sc_nen, :sc_hiding],
          do: StatusStorage.apply_status(:player, caster.character_id, status)

      {:ok, spent} = NjIssen.movement_step(payload, caster, %{})
      refute_received {:received_damage, _}
      assert spent.stats.current_state.hp == 60

      for status <- [:sc_nen, :sc_hiding],
          do: refute(StatusStorage.has_status?(:player, caster.character_id, status))
    end

    test "Cicada on the target absorbs the strike for one charge, and the caster still finishes",
         %{caster: caster, mob: mob} do
      for status <- [:sc_nen, :sc_hiding],
          do: StatusStorage.apply_status(:player, caster.character_id, status)

      :ok =
        Interpreter.apply_status(:mob, mob.instance_id, :sc_utsusemi, val1: 5, duration: 60_000)

      {:ok, spent} = strike(caster, mob)
      assert_received {:damage, 0, %{proc_event: %{hit_class: :miss}}}
      assert_received {:"$gen_cast", {:combat, {:cicada_block, %{reservation: reservation}}}}
      :ok = Cicada.spend(:mob, mob.instance_id, reservation)
      assert %{val2: 2} = StatusStorage.get_status(:mob, mob.instance_id, :sc_utsusemi)
      assert spent.stats.current_state.hp == 60

      for status <- [:sc_nen, :sc_hiding],
          do: refute(StatusStorage.has_status?(:player, caster.character_id, status))
    end
  end

  test "a monster's slide drops its pending attack and faces the landing", %{
    caster: caster,
    mob: mob
  } do
    SpatialIndex.add_unit(:player, caster.character_id, 150, 150, "prontera")
    stub(PlayerSession, :apply_damage, fn _pid, _amount, _source, _info -> :ok end)

    mob = %{
      mob
      | hp: 3000,
        dir: 4,
        attack_target: {:player, caster.character_id},
        attack_timer_at: 1_000
    }

    register_mob(mob)

    assert {:ok, %MobState{x: 148, y: 150, dir: 2, attack_target: nil, attack_timer_at: nil}} =
             NjIssen.mob_cast(mob, {:unit, :player, caster.character_id}, 10, nil, nil)
  end

  @tag game_mode: :pre_renewal
  test "classic takes no size penalty and adds the weapon refine after DEF", %{
    caster: caster,
    mob: mob
  } do
    caster = put_in(caster.stats.base_stats.str, 19)
    caster = put_in(caster.stats.equipment.right_hand, 1201)

    caster =
      put_in(caster.stats.right_hand, %WeaponHand{
        item_id: 1201,
        subtype: :dagger,
        element: :neutral,
        base_atk: 17,
        weapon_level: 1,
        refine_atk: 14,
        overrefine_band: 0,
        slot: :right_hand
      })

    UnitRegistry.update_unit_state(:player, caster.character_id, caster)
    register_mob(%{mob | calculated: %{mob.calculated | size: :large}})
    StatusStorage.apply_status(:player, caster.character_id, :sc_nen)

    # 40 * 19 STR + 3000 HP * 8 * 10 / 100 = 3160, unscaled for a large target;
    # 10 hard DEF leaves 2844, 20 VIT DEF 2824, and the +14 refine 2838.
    assert {:ok, _spent} = NjIssen.cast(caster, {:unit, {:mob, mob.instance_id}}, 10, nil)
    assert_received {:damage, 2838, _}
  end

  @tag game_mode: :pre_renewal
  test "classic strikes with STR and current HP before staging the slide", %{
    caster: caster,
    mob: mob
  } do
    caster = put_in(caster.stats.base_stats.str, 19)
    UnitRegistry.update_unit_state(:player, caster.character_id, caster)

    stub(Combat, :execute_skill_attack, fn attacker, _target, opts ->
      assert attacker.stats.current_state.hp == 3000
      assert attacker.pending_forced_movement == nil
      assert opts[:base_damage] == 3160
      :ok
    end)

    assert {:ok, spent} = NjIssen.cast(caster, {:unit, {:mob, mob.instance_id}}, 10, nil)
    assert spent.stats.current_state.hp == 1
    assert %{x: 154, y: 150, then: []} = spent.pending_forced_movement
  end

  defp strike(caster, mob) do
    NjIssen.movement_step({:strike, {:mob, mob.instance_id}, 10}, caster, %{})
  end

  defp register_mob(mob) do
    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    SpatialIndex.update_unit_position(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
  end
end
