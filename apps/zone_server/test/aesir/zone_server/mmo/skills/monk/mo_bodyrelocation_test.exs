defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoBodyrelocationTest do
  use ExUnit.Case, async: false

  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoBodyrelocation
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  test "stages a validated destination without moving before commitment" do
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)
    caster = %PlayerState{map_name: "prontera", x: 10, y: 13}
    {:ok, definition} = Catalog.by_id(264)

    assert {:ok, updated} = MoBodyrelocation.cast(caster, {:ground, 14, 17}, 1, definition)
    assert updated.x == 10
    assert updated.y == 13
    assert %ForcedMovement{map_name: "prontera", x: 14, y: 17} = updated.pending_forced_movement
  end

  test "Fury removes only Snap's sphere cost" do
    stub(StatusStorage, :get_status, fn :player, 4000, :sc_explosionspirits ->
      %StatusEntry{expires_at: System.monotonic_time(:millisecond) + 1_000}
    end)

    {:ok, definition} = Catalog.by_id(264)
    caster = %PlayerState{character_id: 4000, stats: %{current_state: %{sp: 20}}}

    assert %Cost{hp: 0, sp: 14, spheres: 0} =
             MoBodyrelocation.dynamic_cost(caster, {:ground, 14, 17}, 1, definition)
  end

  test "an expired Fury row does not remove Snap's sphere cost" do
    :ok =
      StatusStorage.apply_status(
        :player,
        4000,
        :sc_explosionspirits,
        duration: 1_000
      )

    :ok =
      StatusStorage.update_status(
        :player,
        4000,
        :sc_explosionspirits,
        &%{&1 | expires_at: System.monotonic_time(:millisecond) - 1}
      )

    {:ok, definition} = Catalog.by_id(264)
    caster = %PlayerState{character_id: 4000, stats: %{current_state: %{sp: 20}}}

    assert %Cost{hp: 0, sp: 14, spheres: 1} =
             MoBodyrelocation.dynamic_cost(caster, {:ground, 14, 17}, 1, definition)
  end

  test "Snap through a wall line is refused" do
    stub(Cell, :traversable?, fn
      "prontera", 12, 15 -> false
      "prontera", _x, _y -> true
    end)

    caster = %PlayerState{map_name: "prontera", x: 10, y: 13}
    {:ok, definition} = Catalog.by_id(264)

    assert {:ok, refused} = MoBodyrelocation.cast(caster, {:ground, 14, 17}, 1, definition)
    assert_refused_in_place(refused)
  end

  test "an invalid destination stages nothing and keeps the cast paid" do
    stub(Cell, :traversable?, fn "prontera", 14, 17 -> false end)
    caster = %PlayerState{map_name: "prontera", x: 10, y: 13}
    {:ok, definition} = Catalog.by_id(264)

    assert :ok = MoBodyrelocation.validate(caster, {:ground, 14, 17}, 1, definition)

    assert {:ok, refused} = MoBodyrelocation.cast(caster, {:ground, 14, 17}, 1, definition)
    assert_refused_in_place(refused)
  end

  test "an unreachable Snap still stops the walk and the attack" do
    stub(Cell, :traversable?, fn "prontera", 14, 17 -> false end)

    caster = %PlayerState{
      map_name: "prontera",
      x: 10,
      y: 13,
      movement_state: :moving,
      walk_path: [{11, 13}],
      combat_target_id: 5
    }

    {:ok, definition} = Catalog.by_id(264)

    assert {:ok, stopped} = MoBodyrelocation.cast(caster, {:ground, 14, 17}, 1, definition)
    assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
    assert stopped.combat_target_id == nil
    assert stopped.pending_forced_movement == nil
  end

  test "a monster's unreachable Snap stays in place but stops its walk and its attack" do
    stub(Cell, :traversable?, fn "prontera", 14, 17 -> false end)
    reject(&MovementHandler.relocate/3)

    caster =
      build(:mob_state,
        x: 10,
        y: 13,
        movement_state: :moving,
        walk_path: [{11, 13}],
        attack_target: {:player, 5},
        attack_timer_at: 1_000
      )

    {:ok, definition} = Catalog.by_id(264)

    assert {:ok, %MobState{} = stopped} =
             MoBodyrelocation.mob_cast(caster, {:ground, 14, 17, 0}, 1, definition, %{})

    assert {stopped.x, stopped.y} == {10, 13}
    assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
    assert {stopped.attack_target, stopped.attack_timer_at} == {nil, nil}
  end

  test "a monster's Snap lands within its cast, facing the landing, with its attack stopped" do
    stub(Cell, :traversable?, fn "prontera", _x, _y -> true end)

    mob =
      build(:mob_state,
        map_name: "prontera",
        x: 10,
        y: 13,
        dir: 0,
        movement_state: :moving,
        walk_path: [{11, 13}],
        attack_target: {:player, 5},
        attack_timer_at: 1_000
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 10, 13, "prontera")
    {:ok, definition} = Catalog.by_id(264)

    assert {:ok, %MobState{} = landed} =
             MoBodyrelocation.mob_cast(mob, {:ground, 14, 17, 0}, 1, definition, %{})

    # Northeast, toward the landing.
    assert {landed.x, landed.y, landed.dir} == {14, 17, 7}
    assert {landed.movement_state, landed.walk_path} == {:standing, []}
    assert {landed.attack_target, landed.attack_timer_at} == {nil, nil}
    assert SpatialIndex.get_unit_position(:mob, mob.instance_id) == {:ok, {14, 17, "prontera"}}
    refute_received {:"$gen_cast", _request}
  end

  defp assert_refused_in_place(refused) do
    assert {refused.x, refused.y} == {10, 13}
    assert refused.pending_forced_movement == nil
    assert {refused.movement_state, refused.walk_path} == {:standing, []}
    assert refused.combat_target_id == nil
  end
end
