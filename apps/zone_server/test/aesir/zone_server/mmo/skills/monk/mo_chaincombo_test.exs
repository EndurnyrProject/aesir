defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoChaincomboTest do
  use ExUnit.Case, async: true
  import Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoChaincombo
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @caster_id 1_000
  @target_id 2_000

  test "the Monk link fixes the SP requirement and charge without changing spheres" do
    caster = caster(:quadruple, @target_id)
    definition = MoChaincombo.definition()
    target = {:unit, @target_id}

    equipment = %{
      :sp_cost_rate => 100,
      {:skill_use_sp, definition.id} => 1,
      {:skill_use_sp_rate, definition.id} => 20
    }

    caster = put_in(caster.stats.modifiers.equipment, equipment)
    caster = put_in(caster.stats.current_state.sp, 100)
    stub(UnitRegistry, :get_unit_info, fn :player, _id -> {:ok, %{stats: %{}}} end)

    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spcost_rate,
        val1: 25,
        duration: 10_000
      )

    expected_sp = if(Aesir.Commons.GameMode.mode() == :renewal, do: 8, else: 16)
    spheres = 0

    assert {:ok, %{cost: %{sp: ^expected_sp, sp_requirement: ^expected_sp, spheres: ^spheres}}} =
             PlayerCaster.cost(caster, MoChaincombo, target, definition, 3)

    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spirit,
        val2: SoulLink.skill_id(:monk),
        duration: 10_000
      )

    caster = put_in(caster.stats.current_state.sp, 2)

    assert {:ok, %{cost: %{sp: 2, sp_requirement: 2, spheres: ^spheres}, commitment: %{sp: 2}}} =
             PlayerCaster.cost(caster, MoChaincombo, target, definition, 3)

    assert {:error, :insufficient_sp} =
             PlayerCaster.cost(
               put_in(caster.stats.current_state.sp, 1),
               MoChaincombo,
               target,
               definition,
               3
             )
  end

  @tag game_mode: :renewal
  test "definition preserves Renewal cost, range, and base delay" do
    assert {:ok, definition} = Catalog.by_id(272)
    assert definition.target_type == :target_enemy
    assert definition.range == -2
    assert definition.sp_cost == [5, 6, 7, 8, 9]
    assert definition.after_cast_delay == [1_000, 1_000, 1_000, 1_000, 1_000]
  end

  test "starts from a live Quadruple window whatever unit it last hit, or under Root" do
    caster = caster(:quadruple, @target_id)

    assert :ok = begin(caster)

    other_target = %{
      caster
      | combo: Combo.open(caster.combo, :quadruple, future())
    }

    assert :ok = begin(other_target)

    wrong_stage = %{
      caster
      | combo: Combo.open(caster.combo, :thrust, future())
    }

    expired = %{caster | combo: Combo.open(caster.combo, :quadruple, 0)}

    for state <- [wrong_stage, expired] do
      assert {:error, :invalid_combo} = begin(state)
    end

    stub(StatusStorage, :has_status?, fn
      :player, @caster_id, :sc_bladestop -> true
      _type, _id, _status -> false
    end)

    assert :ok = begin(expired)
  end

  @tag game_mode: :renewal
  test "knuckle hit owns one 6-division skill result and opens the Thrust window" do
    caster = caster(:quadruple, @target_id, knuckle?: true)
    old_generation = caster.combo.generation
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == 272
      assert opts[:skill_level] == 3
      assert {:running, ratio} = opts[:skill_ratio]
      assert ratio.(100) == 800
      assert opts[:hit_divisions] == -6
      assert opts[:skip_crit]
      :ok
    end)

    assert {:ok, updated} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())

    assert updated.combo.stage == :thrust
    assert updated.combo.generation == old_generation + 1
    assert updated.combo.deadline > System.monotonic_time(:millisecond)
  end

  @tag game_mode: :renewal
  test "non-knuckle hit keeps the four-division Renewal ratio" do
    caster = caster(:quadruple, @target_id)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert {:running, ratio} = opts[:skill_ratio]
      assert ratio.(100) == 400
      assert opts[:hit_divisions] == -4
      :ok
    end)

    assert {:ok, %{combo: %{stage: :thrust}}} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())
  end

  test "the Thrust window uses the delay value supplied by the interpreter" do
    caster = caster(:quadruple, @target_id)

    definition = %{
      MoChaincombo.definition()
      | after_cast_delay: [1_000, 1_000, 500, 1_000, 1_000]
    }

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    before = System.monotonic_time(:millisecond)
    assert {:ok, updated} = MoChaincombo.cast(caster, {:unit, @target_id}, 3, definition)

    assert updated.combo.deadline >= before + 800
    assert updated.combo.deadline < before + 850
  end

  test "a failed hit does not advance the combo" do
    caster = caster(:quadruple, @target_id)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
      {:error, :dead_target}
    end)

    assert {:error, :dead_target} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())

    assert caster.combo.stage == :quadruple
  end

  test "an expired predecessor refuses the cast before it starts" do
    caster = %{
      caster(:quadruple, @target_id)
      | combo: Combo.open(Combo.new(), :quadruple, 0)
    }

    assert {:error, :invalid_combo} = begin(caster)
  end

  test "the chain requires learned Thrust and one held sphere" do
    caster = caster(:quadruple, @target_id)
    empty = %{caster | spirit_spheres: SpiritSpheres.new()}

    unlearned = %{
      caster.stats
      | progression: %{caster.stats.progression | learned_skills: %{272 => 5}}
    }

    assert :ok = begin(empty)
    assert :ok = begin(%{caster | stats: unlearned})

    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    expect(Combat, :execute_skill_attack, fn ^empty, @target_id, _opts -> :ok end)

    assert {:ok, %{combo: %{stage: :idle}}} =
             MoChaincombo.cast(empty, {:unit, @target_id}, 3, MoChaincombo.definition())
  end

  test "a rooted caster below the Quadruple minimum is rejected with no attack or combo change" do
    caster = caster(:quadruple, @target_id)
    link_pair(@caster_id, {:mob, 3_000}, 3)

    reject(&Combat.execute_skill_attack/3)

    assert {:error, :insufficient_root_level} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())

    assert caster.combo.stage == :quadruple
  end

  test "a rooted caster at the Quadruple minimum still completes the chain" do
    caster = caster(:quadruple, @target_id)
    link_pair(@caster_id, {:mob, 3_000}, 4)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    assert {:ok, %{combo: %{stage: :thrust}}} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())
  end

  test "lands on the unit it is cast at and opens the next window" do
    caster = %{
      caster(:quadruple, @target_id)
      | combo: Combo.open(Combo.new(), :quadruple, future())
    }

    stub(Combat, :resolve_target_position, fn @target_id ->
      {:ok, :player, {10, 10, "prontera"}}
    end)

    expect(Combat, :execute_skill_attack, fn _caster, @target_id, _opts -> :ok end)

    assert {:ok, %{combo: %{stage: :thrust}}} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())
  end

  defp begin(caster) do
    case MoChaincombo.begin_attempt(caster, {:unit, @target_id}, 3, MoChaincombo.definition()) do
      {:ok, _caster} -> :ok
      error -> error
    end
  end

  defp caster(stage, _target_id, opts \\ []) do
    base =
      PlayerState.new(%Character{
        id: @caster_id,
        account_id: @caster_id,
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
      })

    inventory =
      if opts[:knuckle?],
        do: [%InventoryItem{nameid: 1801, amount: 1, equip: 2, identify: 1}],
        else: []

    stats = %{
      base.stats
      | equipment: Stats.equipment_from_inventory(inventory),
        progression: %{base.stats.progression | learned_skills: %{272 => 5, 273 => 5}}
    }

    combo = Combo.open(Combo.new(), stage, future())
    {spirit_spheres, _entry} = SpiritSpheres.summon(base.spirit_spheres, future(), 5)
    %{base | stats: stats, combo: combo, spirit_spheres: spirit_spheres}
  end

  defp future, do: System.monotonic_time(:millisecond) + 10_000

  defp link_pair(monk_id, {caught_type, caught_id} = caught, monk_level) do
    link_id = make_ref()

    StatusStorage.apply_status(:player, monk_id, :sc_bladestop,
      state: %{peer: caught, link_id: link_id, root_level: monk_level}
    )

    StatusStorage.apply_status(caught_type, caught_id, :sc_bladestop,
      state: %{peer: {:player, monk_id}, link_id: link_id, root_level: 0}
    )

    link_id
  end

  @tag game_mode: :pre_renewal
  test "classic carries the source's data" do
    {:ok, definition} = Catalog.by_id(272)
    assert definition.sp_cost == [11, 12, 13, 14, 15]
  end

  @tag game_mode: :pre_renewal
  test "classic knuckle hit uses the flat ratio over four hits and opens the Thrust window" do
    caster = caster(:quadruple, @target_id, knuckle?: true)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 300
      assert opts[:hit_divisions] == -4
      :ok
    end)

    assert {:ok, %{combo: %{stage: :thrust}}} =
             MoChaincombo.cast(caster, {:unit, @target_id}, 3, MoChaincombo.definition())
  end
end
