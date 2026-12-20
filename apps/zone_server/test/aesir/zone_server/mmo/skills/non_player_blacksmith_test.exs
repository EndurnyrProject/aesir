defmodule Aesir.ZoneServer.Mmo.Skills.NonPlayerBlacksmithTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsMaximize
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.MaximizePower
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.NaturalRegen
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  test "a monster casts Adrenaline Rush on itself at its full cast strength" do
    mob = register_mob()
    id = mob.instance_id

    assert :ok = Executor.execute(mob, row(111, 3))

    assert %{val1: 3, val2: 1, val3: 300, source_id: ^id, source_type: :mob} =
             status = StatusStorage.get_status(:mob, id, :sc_adrenaline)

    assert status.expires_at - status.started_at == 90_000
  end

  test "a Homunculus self-casts Adrenaline Rush without wielding a player weapon" do
    homunculus = register_homunculus(self())
    gid = homunculus.world_gid

    assert {:ok, ^homunculus} =
             BsAdrenaline.cast(homunculus, :self, 2, BsAdrenaline.definition())

    assert %{val1: 2, val2: 1, val3: 300, source_id: ^gid, source_type: :homunculus} =
             status = StatusStorage.get_status(:homunculus, gid, :sc_adrenaline)

    assert status.expires_at - status.started_at == 60_000
  end

  test "a monster toggles ten seconds of maximum weapon rolls without gaining critical damage" do
    mob = register_mob()
    id = mob.instance_id
    cast = row(114, 3)
    attacker = MobState.to_combatant(mob)
    # Classic takes Attack2 (100); renewal takes 120% of Attack (96) plus STR + level (11).
    maximum = if GameMode.mode() == :renewal, do: 107, else: 100
    assert :ok = Executor.execute(mob, cast)

    assert %{tick: 0, next_tick_at: nil} =
             status = StatusStorage.get_status(:mob, id, :sc_maximizepower)

    assert status.expires_at - status.started_at == 10_000
    assert DamageInputs.non_player_base_attack(attacker) == {:ok, maximum}

    assert :ok = Executor.execute(mob, cast)
    refute StatusStorage.has_status?(:mob, id, :sc_maximizepower)
    assert {:ok, damage} = DamageInputs.non_player_base_attack(attacker)
    assert damage < maximum
  end

  test "a Homunculus holds Maximize Power until toggled or it cannot pay upkeep" do
    test = self()

    owner =
      start_supervised!(
        {Task,
         fn ->
           receive do
             {:"$gen_cast", {:homunculus, {:drain_sp, _gid, _amount}}} = message ->
               send(test, message)
           end
         end}
      )

    homunculus = register_homunculus(owner)
    gid = homunculus.world_gid

    assert {:ok, ^homunculus} =
             BsMaximize.cast(homunculus, :self, 3, BsMaximize.definition())

    assert %{tick: 3_000, expires_at: nil} =
             status = StatusStorage.get_status(:homunculus, gid, :sc_maximizepower)

    assert {:ok, ^status} = MaximizePower.on_tick({:homunculus, gid}, status, %{target: %{sp: 1}})
    assert_receive {:"$gen_cast", {:homunculus, {:drain_sp, ^gid, 1}}}
    assert :remove = MaximizePower.on_tick({:homunculus, gid}, status, %{target: %{sp: 0}})

    assert {:ok, ^homunculus} =
             BsMaximize.cast(homunculus, :self, 3, BsMaximize.definition())

    refute StatusStorage.has_status?(:homunculus, gid, :sc_maximizepower)
  end

  test "Maximize Power suppresses a Homunculus's natural SP recovery but not HP recovery" do
    homunculus = register_homunculus(self())
    runtime = %Runtime{private_dirty: false, hp_regen_deadline_ms: 0, sp_regen_deadline_ms: 0}
    skill = BsMaximize.definition()

    assert {:ok, ^homunculus} = BsMaximize.cast(homunculus, :self, 1, skill)
    assert {%{hp: 101, sp: 1}, _runtime} = NaturalRegen.tick(homunculus, runtime, 0)

    assert {:ok, ^homunculus} = BsMaximize.cast(homunculus, :self, 1, skill)
    assert {%{hp: 101, sp: 3}, _runtime} = NaturalRegen.tick(homunculus, runtime, 0)
  end

  defp register_mob do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition(atk: 80, atk2: 100)
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    mob
  end

  defp register_homunculus(owner) do
    gid = System.unique_integer([:positive])

    homunculus =
      build(:homunculus_state,
        world_gid: gid,
        hp: 100,
        max_hp: 200,
        sp: 1,
        max_sp: 100,
        lifecycle: :active,
        map_name: "prontera",
        x: 100,
        y: 100
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, owner)
    homunculus
  end

  defp row(skill_id, level), do: %{skill_id: skill_id, level: level, target: :self, emotion: nil}
end
