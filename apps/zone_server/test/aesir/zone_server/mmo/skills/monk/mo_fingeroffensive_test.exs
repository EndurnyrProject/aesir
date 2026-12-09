defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoFingeroffensiveTest do
  use ExUnit.Case, async: true
  import Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoFingeroffensive
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @caster_id 1_000
  @target_id 2_000

  @tag game_mode: :renewal
  test "declares Throw Spirit Sphere's verified Renewal costs, range, and timing" do
    assert {:ok, definition} = Catalog.by_id(267)
    assert definition.target_type == :target_enemy
    assert definition.damage_type == :damage
    assert definition.range == 9
    assert definition.max_level == 5
    assert definition.hit_count == -5
    assert definition.sp_cost == [12, 16, 20, 24, 28]
    assert definition.sphere_cost == List.duplicate(1, 5)
    assert definition.cast_time == List.duplicate(500, 5)
    assert definition.fixed_cast_time == List.duplicate(500, 5)
    assert definition.after_cast_delay == List.duplicate(500, 5)
    assert definition.cooldown == List.duplicate(1_000, 5)
  end

  @tag game_mode: :renewal
  test "an unrooted hit against an unrooted target uses the base Renewal ratio across five hits" do
    caster = caster()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == 267
      assert opts[:skill_level] == 1
      assert opts[:skill_ratio] == 800
      assert opts[:hit_divisions] == -5
      assert opts[:skip_crit]
      assert opts[:skip_range]
      :ok
    end)

    assert {:ok, updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               1,
               MoFingeroffensive.definition()
             )

    refute PlayerState.walk_delayed?(updated, System.monotonic_time(:millisecond))
  end

  @tag game_mode: :renewal
  test "a hit against a target rooted to an unrelated third party still gains the Root bonus" do
    caster = caster()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    place_blade_stop(:mob, @target_id, %{
      peer: {:player, 9_000},
      link_id: make_ref(),
      root_level: 5
    })

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 1_800
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               3,
               MoFingeroffensive.definition()
             )

    refute StatusStorage.has_status?(:player, @caster_id, :sc_bladestop)
    assert StatusStorage.has_status?(:mob, @target_id, :sc_bladestop)
  end

  @tag game_mode: :renewal
  test "a rooted caster at the Throw minimum gains the bonus against the linked target and closes the pair" do
    caster = caster()
    stub_entity_info()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    link_pair(@caster_id, {:mob, @target_id}, 2)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 1_200
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               1,
               MoFingeroffensive.definition()
             )

    refute StatusStorage.has_status?(:player, @caster_id, :sc_bladestop)
    refute StatusStorage.has_status?(:mob, @target_id, :sc_bladestop)
  end

  test "a rooted caster's successful hit closes their own pair even against an unrelated target" do
    caster = caster()
    stub_entity_info()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    link_pair(@caster_id, {:mob, 3_000}, 2)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == mode_value(800, 150)
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               1,
               MoFingeroffensive.definition()
             )

    refute StatusStorage.has_status?(:player, @caster_id, :sc_bladestop)
    refute StatusStorage.has_status?(:mob, 3_000, :sc_bladestop)
  end

  test "a rooted caster below the Throw minimum is rejected with no attack and no cost" do
    caster = caster()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    link_pair(@caster_id, {:mob, @target_id}, 1)

    reject(&Combat.execute_skill_attack/3)

    assert {:error, :insufficient_root_level} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               1,
               MoFingeroffensive.definition()
             )

    assert StatusStorage.has_status?(:player, @caster_id, :sc_bladestop)
  end

  test "a successful hit above level one locks the caster's own walk speed" do
    caster = caster()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    now = System.monotonic_time(:millisecond)

    assert {:ok, updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               3,
               MoFingeroffensive.definition()
             )

    assert PlayerState.walk_delayed?(updated, now)
  end

  test "a failed attack charges nothing and leaves an eligible Root pair open" do
    caster = caster()
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    link_pair(@caster_id, {:mob, @target_id}, 5)

    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts ->
      {:error, :dead_target}
    end)

    assert {:error, :dead_target} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               3,
               MoFingeroffensive.definition()
             )

    assert StatusStorage.has_status?(:player, @caster_id, :sc_bladestop)
  end

  test "a non-unit target fails cleanly" do
    reject(&Combat.execute_skill_attack/3)

    assert {:error, :invalid_target} =
             MoFingeroffensive.cast(caster(), :self, 1, MoFingeroffensive.definition())
  end

  defp caster do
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
  end

  defp with_spheres(caster, count) do
    spheres =
      Enum.reduce(1..count//1, SpiritSpheres.new(), fn _n, spheres ->
        {spheres, _entry} = SpiritSpheres.summon(spheres, 600_000, 5)
        spheres
      end)

    %{caster | spirit_spheres: spheres}
  end

  defp place_blade_stop(unit_type, unit_id, state) do
    :ok = StatusStorage.apply_status(unit_type, unit_id, :sc_bladestop, state: state)
  end

  defp link_pair(monk_id, {caught_type, caught_id} = caught, monk_level) do
    link_id = make_ref()

    place_blade_stop(:player, monk_id, %{peer: caught, link_id: link_id, root_level: monk_level})

    place_blade_stop(caught_type, caught_id, %{
      peer: {:player, monk_id},
      link_id: link_id,
      root_level: 0
    })

    link_id
  end

  defp stub_entity_info do
    stub(UnitRegistry, :get_unit_info, fn _type, id ->
      {:ok, %{unit_id: id, race: :human, element: :neutral, boss_flag: false, stats: %{}}}
    end)
  end

  @tag game_mode: :pre_renewal
  test "classic carries the source's data" do
    {:ok, definition} = Catalog.by_id(267)
    assert definition.sp_cost == List.duplicate(10, 5)
    assert definition.sphere_cost == [1, 2, 3, 4, 5]
    assert definition.cast_time == List.duplicate(1_000, 5)
    assert definition.fixed_cast_time == []
    assert definition.cooldown == []
  end

  @tag game_mode: :pre_renewal
  test "classic hit uses 100 plus 50 per level percent over one hit per level" do
    caster = caster() |> with_spheres(5)
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 250
      assert opts[:hit_divisions] == 3
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(
               caster,
               {:unit, @target_id},
               3,
               MoFingeroffensive.definition()
             )
  end

  @tag game_mode: :pre_renewal
  test "classic throws only the spheres held when fewer than the level, and none when empty" do
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    definition = MoFingeroffensive.definition()

    for {held, divisions} <- [{2, 2}, {0, 0}] do
      caster = caster() |> with_spheres(held)

      expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
        assert opts[:hit_divisions] == divisions
        :ok
      end)

      assert {:ok, _updated} = MoFingeroffensive.cast(caster, {:unit, @target_id}, 5, definition)
    end
  end

  @tag game_mode: :pre_renewal
  test "classic cost spends only the spheres held, keeping the full requirement for an empty hand" do
    definition = MoFingeroffensive.definition()

    assert MoFingeroffensive.dynamic_cost(with_spheres(caster(), 2), {:unit, 1}, 5, definition).spheres ==
             2

    assert MoFingeroffensive.dynamic_cost(with_spheres(caster(), 5), {:unit, 1}, 3, definition).spheres ==
             3

    assert MoFingeroffensive.dynamic_cost(caster(), {:unit, 1}, 4, definition).spheres == 4
  end

  @tag game_mode: :renewal
  test "renewal's sphere bonus counts the spheres recorded at cast begin plus those left" do
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    paid = %{with_spheres(caster(), 2) | spirit_spheres_old: 1}

    expect(Combat, :execute_skill_attack, fn ^paid, @target_id, opts ->
      assert opts[:hit_divisions] == -5
      assert opts[:spirit_spheres] == 3
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(paid, {:unit, @target_id}, 1, MoFingeroffensive.definition())
  end

  @tag game_mode: :pre_renewal
  test "classic throws up to the recorded spheres plus those left, and its bonus adds those left" do
    stub(Combat, :resolve_target_position, fn @target_id -> {:ok, :mob, {10, 10, "prontera"}} end)
    paid = %{with_spheres(caster(), 1) | spirit_spheres_old: 3}

    expect(Combat, :execute_skill_attack, fn ^paid, @target_id, opts ->
      assert opts[:hit_divisions] == 4
      assert opts[:spirit_spheres] == 5
      :ok
    end)

    assert {:ok, _updated} =
             MoFingeroffensive.cast(paid, {:unit, @target_id}, 5, MoFingeroffensive.definition())
  end

  test "the cost records the spheres it spends for the strike" do
    definition = MoFingeroffensive.definition()
    cost = MoFingeroffensive.dynamic_cost(with_spheres(caster(), 2), {:unit, 1}, 5, definition)
    assert cost.spheres_old == cost.spheres
  end

  # unit.cpp:2381-2386 (#ifndef RENEWAL): casttime += casttime * min(lv, spiritball).
  @tag game_mode: :pre_renewal
  test "classic cast time grows once per sphere held, up to the level" do
    target = {:unit, @target_id}
    assert MoFingeroffensive.scale_cast_time(with_spheres(caster(), 2), target, 5, 900) == 2_700
    assert MoFingeroffensive.scale_cast_time(with_spheres(caster(), 5), target, 3, 900) == 3_600
    assert MoFingeroffensive.scale_cast_time(caster(), target, 3, 900) == 900
  end

  @tag game_mode: :renewal
  test "renewal cast time does not grow with the spheres held" do
    assert MoFingeroffensive.scale_cast_time(
             with_spheres(caster(), 5),
             {:unit, @target_id},
             5,
             500
           ) ==
             500
  end

  defp mode_value(renewal, pre_renewal),
    do: %{renewal: renewal, pre_renewal: pre_renewal}[GameMode.mode()]
end
