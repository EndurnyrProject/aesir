defmodule Aesir.ZoneServer.Mmo.Combat.DamageInputsTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats, as: HomunculusStats
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @grand_cross 254

  test "a player's stat is its total: allocated plus job, equipment and status bonuses" do
    state =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: 7_001,
          account_id: 7_001,
          name: "Total",
          last_map: "prontera",
          class: 0,
          sex: "M",
          vit: 20
        )
      )

    state =
      put_in(state.stats.modifiers, %{
        state.stats.modifiers
        | job_bonuses: %{vit: 3},
          equipment: %{vit: 5},
          status_effects: %{vit: 7}
      })

    :ok = UnitRegistry.register_player(state, self())

    assert DamageInputs.effective_stat(PlayerState.to_combatant(state), :vit) == 35

    assert DamageInputs.effective_luk(PlayerState.to_combatant(state)) ==
             state.stats.base_stats.luk
  end

  test "a player gone from the world never counts a stat below 0" do
    state = PlayerState.new(Aesir.Factory.build(:character, id: 7_004, account_id: 7_004, vit: 3))
    state = put_in(state.stats.modifiers.equipment, %{vit: -5})

    assert DamageInputs.effective_stat(PlayerState.to_combatant(state), :vit) == 0
  end

  test "a monster's stat is its calculated value" do
    definition = TestMob.definition(stats: %{str: 1, agi: 1, vit: 42, int: 17, dex: 1, luk: 1})

    mob =
      build(:mob_state,
        instance_id: 7_002,
        mob_data: definition,
        map_name: "prontera",
        x: 0,
        y: 0
      )

    assert DamageInputs.effective_stat(MobState.to_combatant(mob), :vit) == mob.calculated.vit
    assert DamageInputs.effective_stat(MobState.to_combatant(mob), :int) == mob.calculated.int
  end

  describe "Homunculus LUK" do
    setup do
      homunculus =
        build(:homunculus_state,
          world_gid: 7_005,
          lifecycle: :active,
          hp: 100,
          raw_luk: 20,
          luk: 20,
          map_name: "prontera",
          x: 0,
          y: 0
        )

      gid = homunculus.world_gid
      :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus)
      :ok = StatusInterpreter.apply_status(:homunculus, gid, :sc_gloria, duration: 10_000)
      %{homunculus: homunculus}
    end

    test "Gloria adds 30 once", %{homunculus: homunculus} do
      assert DamageInputs.effective_stat(calculated_combatant(homunculus), :luk) == 50
    end

    test "Curse keeps LUK at zero even with Gloria held", %{homunculus: homunculus} do
      :ok =
        StatusInterpreter.apply_status(:homunculus, homunculus.world_gid, :sc_curse,
          bypass_resistance: true,
          duration: 10_000
        )

      assert DamageInputs.effective_stat(calculated_combatant(homunculus), :luk) == 0
    end
  end

  defp calculated_combatant(homunculus) do
    gid = homunculus.world_gid
    modifiers = ModifierCalculator.get_battle_modifiers(:homunculus, gid)
    statuses = StatusStorage.get_unit_statuses(:homunculus, gid)

    homunculus
    |> HomunculusStats.recompute(modifiers, statuses)
    |> HomunculusState.to_combatant()
  end

  describe "hard DEF while a cast bar runs" do
    test "a player casting Grand Cross reads 33% less hard DEF" do
      state = PlayerState.new(Aesir.Factory.build(:character, id: 7_003, account_id: 7_003))
      state = put_in(state.stats.combat_stats.def, 60)
      casting = %{state | casting: %{skill_id: @grand_cross, skill_level: 10}}

      assert {60, _soft} = DamageInputs.status_defense(PlayerState.to_combatant(state))
      assert {41, _soft} = DamageInputs.status_defense(PlayerState.to_combatant(casting))
    end

    test "a monster's cast counts once its timer is armed" do
      mob =
        build(:mob_state,
          instance_id: 7_004,
          mob_data: TestMob.definition(def: 60),
          map_name: "prontera",
          x: 0,
          y: 0
        )

      pinned = %{
        mob
        | casting: %{row: %{skill_id: @grand_cross}, unit_target: {:unit, :player, 1}}
      }

      timed = %{pinned | casting: Map.put(pinned.casting, :timer_ref, make_ref())}

      assert {60, _soft} = DamageInputs.status_defense(MobState.to_combatant(pinned))
      assert {41, _soft} = DamageInputs.status_defense(MobState.to_combatant(timed))
    end
  end
end
