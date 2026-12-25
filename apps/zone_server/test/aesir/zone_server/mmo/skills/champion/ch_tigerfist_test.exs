defmodule Aesir.ZoneServer.Mmo.Skills.Champion.ChTigerfistTest do
  use ExUnit.Case, async: false

  import Mimic
  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn.SpawnArea
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skills.Champion.ChTigerfist
  alias Aesir.ZoneServer.Mmo.Skills.Champion.Formulas
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @target_id 38_001

  setup do
    register_mob(@target_id, agi: 40)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    :ok
  end

  test "the Monk link fixes the SP requirement and charge without changing spheres" do
    caster = caster(:extremity)
    definition = ChTigerfist.definition()
    target = {:unit, @target_id}

    equipment = %{
      :sp_cost_rate => 100,
      {:skill_use_sp, definition.id} => 1,
      {:skill_use_sp_rate, definition.id} => 20
    }

    caster = put_in(caster.stats.modifiers.equipment, equipment)
    stub(UnitRegistry, :get_unit_info, fn :player, _id -> {:ok, %{stats: %{}}} end)

    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spcost_rate,
        val1: 25,
        duration: 10_000
      )

    expected_sp = 10
    spheres = 1

    assert {:ok, %{cost: %{sp: ^expected_sp, sp_requirement: ^expected_sp, spheres: ^spheres}}} =
             PlayerCaster.cost(caster, ChTigerfist, target, definition, 3)

    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spirit,
        val2: SoulLink.skill_id(:monk),
        duration: 10_000
      )

    caster = put_in(caster.stats.current_state.sp, 2)

    assert {:ok, %{cost: %{sp: 2, sp_requirement: 2, spheres: ^spheres}, commitment: %{sp: 2}}} =
             PlayerCaster.cost(caster, ChTigerfist, target, definition, 3)

    assert {:error, :insufficient_sp} =
             PlayerCaster.cost(
               put_in(caster.stats.current_state.sp, 1),
               ChTigerfist,
               target,
               definition,
               3
             )
  end

  test "follows Raging Thrust, whatever unit its window last hit" do
    assert :ok = validate(caster(:extremity))
    assert {:error, :invalid_combo} = validate(caster(:tiger_fist))

    other = %{
      caster(:extremity)
      | combo: Combo.open(Combo.new(), :extremity, future())
    }

    assert :ok = validate(other)
  end

  @tag game_mode: :renewal
  test "renewal refuses Glacier Fist after Chain Crush" do
    assert {:error, :invalid_combo} = validate(caster(:chain_crush))
  end

  @tag game_mode: :pre_renewal
  test "pre-renewal allows Glacier Fist after Chain Crush" do
    assert :ok = validate(caster(:chain_crush))
  end

  test "a landed hit that wins the roll immobilises the target for the AGI-scaled time" do
    caster = caster(:extremity)
    test_pid = self()

    stub(Resistance, :roll_success, fn rate ->
      send(test_pid, {:roll, rate})
      true
    end)

    expect_attack(caster, 5)

    before = System.monotonic_time(:millisecond)
    assert {:ok, _updated} = cast(caster, 5)
    assert :ok = ChTigerfist.deferred({{:mob, @target_id}, 5}, caster)
    assert_received {:roll, 60}

    duration = Formulas.glacier_ankle_duration(5, 40, false, 99)
    entry = StatusStorage.get_status(:mob, @target_id, :sc_ankle)
    assert entry.expires_at >= before + duration
    assert entry.expires_at <= System.monotonic_time(:millisecond) + duration
  end

  test "a status-immune target is held a fifth as long" do
    caster = caster(:extremity)
    stub(Resistance, :roll_success, fn _rate -> true end)
    stub(Combat, :resolve_combatant, fn {:mob, @target_id} -> {:ok, %{status_immune: true}} end)

    before = System.monotonic_time(:millisecond)
    assert :ok = ChTigerfist.deferred({{:mob, @target_id}, 5}, caster)

    duration = Formulas.glacier_ankle_duration(5, 40, true, 99)
    entry = StatusStorage.get_status(:mob, @target_id, :sc_ankle)
    assert entry.expires_at >= before + duration
    assert entry.expires_at <= System.monotonic_time(:millisecond) + duration
  end

  test "the cast does not roll immobilisation before a survival notice" do
    caster = caster(:extremity)
    reject(&Resistance.roll_success/1)
    expect_attack(caster, 5)

    assert {:ok, _updated} = cast(caster, 5)
    refute StatusStorage.get_status(:mob, @target_id, :sc_ankle)
  end

  test "opens the Chain Crush window when two spheres remain after its own" do
    stub(Resistance, :roll_success, fn _ -> false end)

    ready = caster(:extremity, spheres: 2)
    expect_attack(ready, 1)
    assert {:ok, %{combo: %{stage: :tiger_fist}} = ready} = cast(ready, 1)
    assert :ok = ChTigerfist.deferred({{:mob, @target_id}, 1}, ready)

    short = caster(:extremity, spheres: 1)
    expect_attack(short, 1)
    assert {:ok, %{combo: %{stage: :idle}} = short} = cast(short, 1)
    assert :ok = ChTigerfist.deferred({{:mob, @target_id}, 1}, short)
  end

  defp expect_attack(caster, level) do
    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == 371
      assert opts[:skill_ratio] == Formulas.glacier_ratio(opts[:skill_level], 99)
      assert opts[:notify_on_survive] == {self(), ChTigerfist, {{:mob, @target_id}, level}}
      assert opts[:skip_crit]
      :ok
    end)
  end

  defp validate(caster) do
    case ChTigerfist.begin_attempt(caster, {:unit, @target_id}, 1, ChTigerfist.definition()) do
      {:ok, _caster} -> :ok
      error -> error
    end
  end

  defp cast(caster, level),
    do: ChTigerfist.cast(caster, {:unit, @target_id}, level, ChTigerfist.definition())

  defp caster(stage, opts \\ []) do
    character = %Character{
      id: 38_000,
      account_id: 38_000,
      name: "Champion",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      sex: "M",
      str: 40,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 99,
      job_level: 50,
      class: 4016
    }

    state = PlayerState.new(character)
    learned = %{371 => 5, 372 => 10}
    stats = %{state.stats | progression: %{state.stats.progression | learned_skills: learned}}

    spheres =
      Enum.reduce(1..Keyword.get(opts, :spheres, 5)//1, SpiritSpheres.new(), fn _, acc ->
        acc |> SpiritSpheres.summon(future(), 5) |> elem(0)
      end)

    %{
      state
      | stats: stats,
        spirit_spheres: spheres,
        combo: Combo.open(Combo.new(), stage, future())
    }
  end

  defp future, do: System.monotonic_time(:millisecond) + 10_000

  defp register_mob(id, opts) do
    mob_data = %MobDefinition{
      id: 1002,
      aegis_name: "PORING",
      name: "Poring",
      level: 1,
      hp: 50,
      sp: 0,
      stats: %{str: 1, agi: Keyword.fetch!(opts, :agi), vit: 1, int: 1, dex: 1, luk: 1},
      atk: 7,
      matk: 0,
      def: 0,
      mdef: 0,
      attack_range: 1,
      skill_range: 10,
      chase_range: 12,
      walk_speed: 400,
      attack_delay: 1_872,
      attack_motion: 672,
      client_attack_motion: 672,
      damage_motion: 480,
      element: {:water, 1},
      race: :plant,
      size: :medium,
      class: Aesir.ZoneServer.Mmo.MobManagement.MobMode.class([]),
      modes: []
    }

    spawn_ref = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 5_000,
      spawn_area: %SpawnArea{x: 60, y: 50}
    }

    state = MobState.new(id, mob_data, spawn_ref, "prontera", 60, 50)
    UnitRegistry.register_unit(:mob, id, MobState, state, self())
  end
end
