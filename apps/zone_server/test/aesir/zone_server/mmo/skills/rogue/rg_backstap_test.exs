defmodule Aesir.ZoneServer.Mmo.Skills.Rogue.RgBackstapTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skills.Rogue.RgBackstap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Facing
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Cell, :traversable?, fn "backstab", _x, _y -> true end)
    :ok
  end

  @caster_id 1_000
  @target_id 2_000
  @dagger_id 1_201
  @katar_id 1_250
  @bow_id 1_701
  @right_hand 2

  defp definition do
    {:ok, definition} = Catalog.by_id(212)
    definition
  end

  defp player(weapon_id, x, y) do
    inventory = [%InventoryItem{nameid: weapon_id, amount: 1, equip: @right_hand, identify: 1}]

    %PlayerState{
      character_id: @caster_id,
      map_name: "backstab",
      x: x,
      y: y,
      stats: %Stats{
        current_state: %CurrentState{hp: 100, sp: 100},
        derived_stats: %DerivedStats{max_hp: 100, max_sp: 100},
        progression: %PlayerProgression{learned_skills: %{}},
        equipment: Stats.equipment_from_inventory(inventory)
      }
    }
  end

  defp mob(id, x, y, dir) do
    %MobState{
      instance_id: id,
      mob_id: 1_002,
      mob_data: Aesir.TestMob.definition(element: {:neutral, 1}, race: :formless, modes: []),
      spawn_ref: nil,
      map_name: "backstab",
      x: x,
      y: y,
      dir: dir,
      hp: 100,
      sp: 100,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 100)
  end

  defp staged_strike(caster, level) do
    {:ok, staged} = RgBackstap.cast(caster, {:unit, @target_id}, level, definition())
    [{:end_status, :sc_hiding}, {:call, RgBackstap, strike}] = staged.pending_forced_movement.then
    strike
  end

  defp received_steps(acc \\ []) do
    receive do
      step when step in [:landed, :revealed, :turned, :struck] -> received_steps([step | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp assert_refused_in_place(refused, position) do
    assert {refused.x, refused.y} == position
    assert refused.pending_forced_movement == nil
    assert {refused.movement_state, refused.walk_path} == {:standing, []}
    assert refused.combat_target_id == nil
  end

  test "ratio is 300 plus 40 per level and bows halve the part above the base 100" do
    assert RgBackstap.backstab_ratio(player(@katar_id, 10, 11), 1) == 340
    assert RgBackstap.backstab_ratio(player(@katar_id, 10, 11), 10) == 700
    assert RgBackstap.backstab_ratio(player(@dagger_id, 10, 11), 1) == 340
    assert RgBackstap.backstab_ratio(player(@bow_id, 10, 11), 1) == 220
    assert RgBackstap.backstab_ratio(player(@bow_id, 10, 11), 10) == 400
  end

  @tag game_mode: :renewal
  test "a player moves first, then ends Hiding and strikes as landing steps" do
    caster = player(@katar_id, 10, 11)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    reject(&Combat.execute_skill_attack/3)
    reject(&StatusInterpreter.remove_status/3)

    assert {:ok, updated} = RgBackstap.cast(caster, {:unit, @target_id}, 3, definition())

    assert %ForcedMovement{
             x: 10,
             y: 9,
             fail_on_warp: true,
             then: [{:end_status, :sc_hiding}, {:call, RgBackstap, _strike}]
           } = updated.pending_forced_movement
  end

  @tag game_mode: :renewal
  test "the landing step strikes from the landed cell and its notice applies the stun chance" do
    caster = player(@katar_id, 10, 11)
    landed = %{caster | y: 9}
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    strike = staged_strike(caster, 3)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:skill_id] == 212
      assert opts[:skill_level] == 3
      assert opts[:skill_ratio] == 420
      refute Keyword.has_key?(opts, :ignore_flee)
      assert opts[:skip_range] == true
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 3}}
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, opts ->
      assert opts[:val1] == 3
      assert opts[:duration] == 4_500
      assert opts[:success_rate] == 11
      assert opts[:caster_id] == @caster_id
      assert opts[:source_type] == :player
      :ok
    end)

    assert {:ok, ^landed} = RgBackstap.movement_step(strike, landed, %{skill_id: 212})
    assert :ok = RgBackstap.deferred({:mob, @target_id, 3}, landed)
  end

  @tag game_mode: :pre_renewal
  test "a front attack is rejected before combat" do
    caster = player(@katar_id, 10, 11)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    reject(&Combat.execute_skill_attack/3)
    reject(&StatusInterpreter.apply_status/4)

    assert {:failed, ^caster, :must_be_behind} =
             RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "mob casters land within the cast, end Hiding, turn the target, then strike" do
    test_pid = self()
    caster = mob(@caster_id, 10, 11, 0)
    landed = %{caster | y: 9, dir: 4}
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    expect(MovementHandler, :relocate, fn ^caster, 10, 9 ->
      send(test_pid, :landed)
      landed
    end)

    expect(StatusInterpreter, :remove_status, fn :mob, @caster_id, :sc_hiding ->
      send(test_pid, :revealed)
      :ok
    end)

    # Struck from the north, the target turns north, away from the landed cell.
    expect(Facing, :request_turn, fn {:mob, @target_id}, 0 ->
      send(test_pid, :turned)
      :ok
    end)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:skill_ratio] == 700
      assert opts[:raw_hit_rate_bonus] == 10
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 10}}
      send(test_pid, :struck)
      :ok
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, opts ->
      assert opts[:success_rate] == 25
      assert opts[:caster_id] == @caster_id
      assert opts[:source_type] == :mob
      :ok
    end)

    assert {:ok, ^landed} = RgBackstap.cast(caster, {:unit, @target_id}, 10, definition())
    assert received_steps() == [:landed, :revealed, :turned, :struck]
    assert :ok = RgBackstap.deferred({:mob, @target_id, 10}, landed)
  end

  @tag game_mode: :renewal
  test "a front attack is allowed: the caster slips behind the target and strikes from there" do
    caster = player(@katar_id, 10, 9)
    landed = %{caster | y: 11}
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)

    assert {:ok, updated} = RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())
    assert %ForcedMovement{map_name: "backstab", x: 10, y: 11} = updated.pending_forced_movement

    [{:end_status, :sc_hiding}, {:call, RgBackstap, strike}] =
      updated.pending_forced_movement.then

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:skill_ratio] == 340
      assert opts[:hit_divisions] == 1
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 1}}
      :ok
    end)

    assert {:ok, ^landed} = RgBackstap.movement_step(strike, landed, %{skill_id: 212})
  end

  @tag game_mode: :renewal
  test "a landing step applies no stun before the notice or if the target is gone" do
    caster = player(@katar_id, 10, 9)
    landed = %{caster | y: 11}
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    strike = staged_strike(caster, 1)
    reject(&StatusInterpreter.apply_status/4)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 1}}
      :ok
    end)

    assert {:ok, ^landed} = RgBackstap.movement_step(strike, landed, %{skill_id: 212})

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 1}}
      {:error, :dead}
    end)

    assert {:ok, ^landed} = RgBackstap.movement_step(strike, landed, %{skill_id: 212})
  end

  @tag game_mode: :renewal
  test "the slip cell follows the 8-way direction from the caster to the target" do
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    reject(&Combat.execute_skill_attack/3)

    # {caster cell, slip cell}: an axis three times the other is straight.
    # Toward the east an exact 3:1 is straight horizontally; toward the west it
    # is straight only vertically. A caster on the target's cell steps east.
    for {{x, y}, slip} <- [
          {{10, 10}, {11, 10}},
          {{5, 9}, {11, 10}},
          {{7, 9}, {11, 10}},
          {{8, 9}, {11, 11}},
          {{13, 11}, {9, 9}},
          {{11, 13}, {10, 9}}
        ] do
      assert {:ok, updated} =
               RgBackstap.cast(player(@katar_id, x, y), {:unit, @target_id}, 1, definition())

      assert {updated.pending_forced_movement.x, updated.pending_forced_movement.y} == slip
    end
  end

  @tag game_mode: :renewal
  test "a wall on the straight line to the slip cell fails the skill" do
    caster = player(@katar_id, 7, 10)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    stub(Cell, :traversable?, fn "backstab", x, y -> {x, y} != {8, 10} end)
    reject(&Combat.execute_skill_attack/3)

    assert {:failed, refused, :invalid_destination} =
             RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())

    assert_refused_in_place(refused, {7, 10})
  end

  @tag game_mode: :renewal
  test "an unreachable slip cell still stops the walk and the attack" do
    caster = %{
      player(@katar_id, 7, 10)
      | movement_state: :moving,
        walk_path: [{8, 10}],
        combat_target_id: @target_id
    }

    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    stub(Cell, :traversable?, fn "backstab", x, y -> {x, y} != {8, 10} end)
    reject(&Combat.execute_skill_attack/3)

    assert {:failed, stopped, :invalid_destination} =
             RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())

    assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
    assert stopped.combat_target_id == nil
  end

  @tag game_mode: :renewal
  test "a monster's unreachable slip cell also stops its walk and its attack" do
    caster = %{
      mob(@caster_id, 7, 10, 0)
      | movement_state: :moving,
        walk_path: [{8, 10}],
        attack_target: {:mob, @target_id},
        attack_timer_at: 1_000
    }

    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    stub(Cell, :traversable?, fn "backstab", x, y -> {x, y} != {8, 10} end)
    reject(&Knockback.relocate/4)
    reject(&Combat.execute_skill_attack/3)

    assert {:failed, stopped, :invalid_destination} =
             RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())

    assert {stopped.x, stopped.y} == {7, 10}
    assert {stopped.movement_state, stopped.walk_path} == {:standing, []}
    assert {stopped.attack_target, stopped.attack_timer_at} == {nil, nil}
  end

  @tag game_mode: :renewal
  test "a slip that cannot land fails the skill without attacking" do
    caster = player(@katar_id, 10, 9)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    stub(Cell, :traversable?, fn "backstab", x, y -> {x, y} != {10, 11} end)
    reject(&Combat.execute_skill_attack/3)

    assert {:failed, refused, :invalid_destination} =
             RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())

    assert_refused_in_place(refused, {10, 9})
  end

  @tag game_mode: :renewal
  test "a dagger repeats the one calculated damage over two hits without touching the ratio" do
    caster = player(@dagger_id, 10, 11)
    landed = %{caster | y: 9}
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    strike = staged_strike(caster, 1)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:hit_divisions] == 2
      assert opts[:skill_ratio] == 340
      assert opts[:notify_on_survive] == {self(), RgBackstap, {:mob, @target_id, 1}}
      :ok
    end)

    assert {:ok, ^landed} = RgBackstap.movement_step(strike, landed, %{skill_id: 212})
  end

  @tag game_mode: :pre_renewal
  test "classic rear attack ignores flee and never stuns" do
    caster = player(@katar_id, 10, 9)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    reject(&StatusInterpreter.apply_status/4)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 420
      assert opts[:ignore_flee] == true
      assert opts[:hit_divisions] == 1
      refute Keyword.has_key?(opts, :notify_on_survive)
      :ok
    end)

    assert {:ok, ^caster} = RgBackstap.cast(caster, {:unit, @target_id}, 3, definition())
  end

  @tag game_mode: :pre_renewal
  test "classic mob casters use the rear attack path without a stun" do
    caster = mob(@caster_id, 10, 9, 0)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    reject(&StatusInterpreter.apply_status/4)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_ratio] == 700
      refute Keyword.has_key?(opts, :notify_on_survive)
      :ok
    end)

    assert {:ok, ^caster} = RgBackstap.cast(caster, {:unit, @target_id}, 10, definition())
  end

  @tag game_mode: :pre_renewal
  test "classic Back Stab turns the target to face the caster, so a second from there fails" do
    test_pid = self()
    caster = player(@katar_id, 10, 9)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    stub(Combat, :execute_skill_attack, fn ^caster, @target_id, _opts -> :ok end)

    expect(Facing, :request_turn, fn {:mob, @target_id}, dir ->
      send(test_pid, {:turned, dir})
      :ok
    end)

    assert {:ok, ^caster} = RgBackstap.cast(caster, {:unit, @target_id}, 1, definition())
    assert_received {:turned, 4}

    turned = %{target | dir: 4}
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), turned, :mob} end)

    assert {:error, :target_restricted} =
             RgBackstap.validate(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :pre_renewal
  test "a classic monster's Back Stab ends its own Hiding before the strike" do
    caster = mob(@caster_id, 10, 9, 0)
    target = mob(@target_id, 10, 10, 0)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
    expect(StatusInterpreter, :remove_status, fn :mob, @caster_id, :sc_hiding -> :ok end)

    expect(Combat, :execute_skill_attack, fn ^caster, @target_id, opts ->
      refute Keyword.has_key?(opts, :raw_hit_rate_bonus)
      :ok
    end)

    assert {:ok, ^caster} = RgBackstap.cast(caster, {:unit, @target_id}, 10, definition())
  end

  test "a caster on the target's own cell is refused before anything is paid" do
    stub(TargetResolver, :resolve, fn @target_id ->
      {:ok, self(), mob(@target_id, 10, 10, 0), :mob}
    end)

    assert {:error, :target_restricted} =
             RgBackstap.validate(player(@katar_id, 10, 10), {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :pre_renewal
  test "classic refuses a caster in front of the target before anything is paid" do
    # The target faces north (+y): the caster south of it stands behind.
    stub(TargetResolver, :resolve, fn @target_id ->
      {:ok, self(), mob(@target_id, 10, 10, 0), :mob}
    end)

    assert {:error, :target_restricted} =
             RgBackstap.validate(player(@katar_id, 10, 11), {:unit, @target_id}, 1, definition())

    assert :ok =
             RgBackstap.validate(player(@katar_id, 10, 9), {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "renewal carries the cooldown" do
    assert definition().sp_cost == List.duplicate(16, 10)
    assert definition().after_cast_delay == List.duplicate(500, 10)
    assert definition().cooldown == List.duplicate(500, 10)
  end

  @tag game_mode: :pre_renewal
  test "classic carries no cooldown" do
    assert definition().sp_cost == List.duplicate(16, 10)
    assert definition().after_cast_delay == List.duplicate(500, 10)
    assert definition().cooldown == []
  end
end
