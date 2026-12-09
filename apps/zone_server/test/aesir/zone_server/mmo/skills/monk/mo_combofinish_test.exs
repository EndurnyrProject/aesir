defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoCombofinishTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoCombofinish
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @target_id 2_000

  @tag game_mode: :renewal
  test "definition preserves Renewal cost and delay" do
    assert {:ok, definition} = Catalog.by_id(273)
    assert definition.target_type == :target_enemy
    assert definition.range == -2
    assert definition.splash_radius == 2
    assert definition.sp_cost == [3, 4, 5, 6, 7]
    assert definition.after_cast_delay == [1_000, 1_000, 1_000, 1_000, 1_000]
  end

  @tag game_mode: :renewal
  test "a Thrust hit is a single Renewal strike and closes the chain" do
    caster = caster(:thrust)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == 273
      assert opts[:skill_level] == 3
      assert opts[:skill_ratio] == 746
      assert opts[:hit_divisions] == 1
      assert opts[:skip_crit]
      :ok
    end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :idle
  end

  test "Thrust uses total STR only in Renewal" do
    caster = caster(:thrust)

    caster =
      put_in(caster.stats.modifiers, %{
        caster.stats.modifiers
        | job_bonuses: %{str: 3},
          equipment: %{str: 5},
          status_effects: %{str: 7}
      })

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      expected = if GameMode.mode() == :renewal, do: 755, else: 420
      assert opts[:skill_ratio] == expected
      :ok
    end)

    assert {:ok, %{combo: %{stage: :idle}}} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())
  end

  test "a failed strike leaves the Thrust window open" do
    caster = caster(:thrust)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
      {:error, :dead_target}
    end)

    assert {:error, :dead_target} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert caster.combo.stage == :thrust
  end

  test "a Thrust that satisfies the Asura follow-up opens the extremity window" do
    caster = asura_ready_caster()
    old_generation = caster.combo.generation

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :extremity
    assert updated.combo.generation == old_generation + 1
    assert updated.combo.deadline > System.monotonic_time(:millisecond)
  end

  test "a Thrust missing Fury closes the chain instead of opening the Asura window" do
    caster = asura_ready_caster(fury?: false)

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :idle
  end

  test "a Thrust below the sphere threshold closes the chain" do
    caster = asura_ready_caster(spheres: 3)

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :idle
  end

  test "Thrust pays a sphere, so the three spheres left of four are too few for Asura" do
    caster = asura_ready_caster(spheres: 3)

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :idle
    assert Cost.from_definition(caster, MoCombofinish.definition(), 3).spheres == 1
  end

  test "a Champion's Thrust opens the window toward Glacier Fist without Asura" do
    caster = asura_ready_caster(spheres: 2, fury?: false, learned: %{273 => 5, 371 => 5})

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {60, 50, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, updated} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())

    assert updated.combo.stage == :extremity
  end

  defp asura_ready_caster(opts \\ []) do
    base = caster(:thrust)
    learned = Keyword.get(opts, :learned, %{273 => 5, 271 => 5})

    stats = %{
      base.stats
      | progression: %{base.stats.progression | learned_skills: learned}
    }

    spheres =
      Enum.reduce(1..Keyword.get(opts, :spheres, 5), base.spirit_spheres, fn _, acc ->
        {updated, _entry} = SpiritSpheres.summon(acc, future(), 5)
        updated
      end)

    if Keyword.get(opts, :fury?, true) do
      :ok =
        StatusStorage.apply_status(:player, base.character_id, :sc_explosionspirits,
          duration: 180_000
        )
    end

    %{base | stats: stats, spirit_spheres: spheres}
  end

  defp caster(stage) do
    character = %Character{
      id: 1_000,
      account_id: 1_000,
      name: "Monk",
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
      base_level: 70,
      job_level: 40,
      class: 15
    }

    state = PlayerState.new(character)
    %{state | combo: Combo.open(Combo.new(), stage, future())}
  end

  defp future, do: System.monotonic_time(:millisecond) + 10_000

  @tag game_mode: :pre_renewal
  test "classic carries the source's data" do
    {:ok, definition} = Catalog.by_id(273)
    assert definition.sp_cost == [11, 12, 13, 14, 15]
  end

  @tag game_mode: :pre_renewal
  test "classic Thrust hit uses the flat ratio without STR" do
    caster = caster(:thrust)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 420
      assert opts[:hit_divisions] == 1
      :ok
    end)

    assert {:ok, %{combo: %{stage: :idle}}} =
             MoCombofinish.cast(caster, {:unit, @target_id}, 3, MoCombofinish.definition())
  end
end
