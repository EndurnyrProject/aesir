defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKirikageTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjKirikage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Movement
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :disable_delay
  setup :verify_on_exit!

  @target_id 2_000
  @shadow_jump 529

  defp definition do
    {:ok, definition} = Catalog.by_id(530)
    definition
  end

  defp player(learned_skills) do
    id = 900_000 + System.unique_integer([:positive])

    skills =
      Map.new(learned_skills, fn {skill_id, level} -> {Integer.to_string(skill_id), level} end)

    Aesir.Factory.build(:character,
      id: id,
      account_id: id,
      last_map: "prontera",
      last_x: 140,
      last_y: 150,
      learned_skills: skills
    )
    |> PlayerState.new()
  end

  defp mob(x, y), do: build(:mob_state, instance_id: 3_000, x: x, y: y)

  defp target_at(x, y) do
    target = mob(x, y)
    stub(TargetResolver, :resolve, fn @target_id -> {:ok, self(), target, :mob} end)
  end

  defp staged_strike(caster, level) do
    target_at(150, 150)
    {:ok, staged} = NjKirikage.cast(caster, {:unit, @target_id}, level, definition())
    [{:end_status, :sc_hiding}, {:call, NjKirikage, strike}] = staged.pending_forced_movement.then
    strike
  end

  describe "range" do
    @tag game_mode: :renewal
    test "a renewal player reaches as far as its learned Shadow Jump" do
      caster = player(%{530 => 1, @shadow_jump => 3})

      assert CastConditions.effective_range(definition(), caster, 1) == 8
    end

    @tag game_mode: :pre_renewal
    test "a classic player reaches as far as its learned Shadow Jump" do
      caster = player(%{530 => 5, @shadow_jump => 3})

      assert CastConditions.effective_range(definition(), caster, 5) == 7
    end

    test "a player who copied it without Shadow Jump has no range" do
      assert CastConditions.effective_range(definition(), player(%{530 => 5}), 5) == 0
    end

    @tag game_mode: :renewal
    test "a monster uses the skill's own range at its level" do
      assert CastConditions.effective_range(definition(), mob(150, 150), 5) == 10
    end
  end

  test "a player's cast starts only from Hiding; a monster's always" do
    caster = player(%{530 => 5})
    on_exit(fn -> StatusStorage.clear_unit_statuses(:player, caster.character_id) end)

    assert {:error, :hiding_required} = NjKirikage.begin_attempt(caster, nil, 5, definition())
    :ok = StatusStorage.apply_status(:player, caster.character_id, :sc_hiding)
    assert {:ok, ^caster} = NjKirikage.begin_attempt(caster, nil, 5, definition())
    assert {:ok, _mob} = NjKirikage.begin_attempt(mob(150, 150), nil, 5, definition())
  end

  test "a player moves next to the target without a path check, then ends Hiding and strikes" do
    caster = player(%{530 => 5})
    target_at(150, 150)
    reject(&Combat.execute_skill_attack/3)
    reject(&StatusInterpreter.remove_status/3)

    assert {:ok, staged} = NjKirikage.cast(caster, {:unit, @target_id}, 3, definition())

    assert %ForcedMovement{
             x: x,
             y: y,
             checkpath: false,
             fail_on_warp: false,
             run_steps_after_warp: true,
             in_place: false,
             then: [{:end_status, :sc_hiding}, {:call, NjKirikage, _strike}]
           } = staged.pending_forced_movement

    assert abs(x - 150) <= 1 and abs(y - 150) <= 1
    refute {x, y} == {150, 150}
  end

  test "on GvG and battleground maps a player stays, then ends Hiding and strikes in place" do
    caster = player(%{530 => 5})
    target_at(150, 150)
    reject(&Combat.execute_skill_attack/3)
    reject(&StatusInterpreter.remove_status/3)

    for {gvg2?, battleground?} <- [{true, false}, {false, true}] do
      stub(MapFlags, :gvg2?, fn "prontera" -> gvg2? end)
      stub(MapFlags, :get, fn "prontera", :battleground -> battleground? end)

      assert {:ok, staged} = NjKirikage.cast(caster, {:unit, @target_id}, 3, definition())

      assert %ForcedMovement{
               in_place: true,
               then: [{:end_status, :sc_hiding}, {:call, NjKirikage, _strike}]
             } = staged.pending_forced_movement
    end
  end

  @tag game_mode: :renewal
  test "renewal strikes from the landed cell as a critical-capable split hit, and a miss keeps the spend" do
    caster = player(%{530 => 5})
    landed = %{caster | x: 149, y: 150}
    strike = staged_strike(caster, 3)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:skill_id] == 530
      assert opts[:skill_level] == 3
      assert opts[:skill_ratio] == 500
      assert opts[:hit_divisions] == -3
      assert opts[:critical] == true
      assert opts[:critical_rate_bonus] == 40
      assert opts[:skip_range] == true
      {:ok, %{hit?: false}}
    end)

    assert {:ok, ^landed} = NjKirikage.movement_step(strike, landed, %{skill_id: 530})
  end

  @tag game_mode: :pre_renewal
  test "classic strikes for 100 percent per level in one hit" do
    caster = player(%{530 => 5})
    landed = %{caster | x: 151, y: 151}
    strike = staged_strike(caster, 5)

    expect(Combat, :execute_skill_attack, fn ^landed, @target_id, opts ->
      assert opts[:skill_ratio] == 500
      assert opts[:hit_divisions] == 1
      assert opts[:critical_rate_bonus] == 50
      :ok
    end)

    assert {:ok, ^landed} = NjKirikage.movement_step(strike, landed, %{skill_id: 530})
  end

  describe "a monster caster" do
    setup :setup_ets_tables

    setup do
      :ets.insert(EtsTable.table_for(:map_cache), {"kirikage", MapData.new("kirikage", 30, 30)})
      id = System.unique_integer([:positive])
      caster = build(:mob_state, map_name: "kirikage", x: 10, y: 15, instance_id: id)
      :ok = UnitRegistry.register_unit(:mob, id, MobState, caster, self())
      :ok = SpatialIndex.add_unit(:mob, id, 10, 15, "kirikage")
      :ok = StatusStorage.apply_status(:mob, id, :sc_hiding, duration: 60_000)
      target = build(:player_state, character_id: @target_id, map_name: "kirikage", x: 15, y: 15)
      observer = start_supervised!({Task, fn -> receive do: (:stop -> :ok) end})
      :ok = UnitRegistry.register_unit(:player, @target_id, PlayerState, target, observer)
      :ok = SpatialIndex.add_unit(:player, @target_id, 15, 15, "kirikage")

      stub(Combat, :execute_skill_attack, fn attacker, @target_id, _opts ->
        send(self(), {:struck, {attacker.x, attacker.y}, hidden?(attacker)})
        :ok
      end)

      {:ok, caster: caster, target: target}
    end

    for placement <- [:other_map, :detached] do
      @tag placement: placement
      test "a timed cast stays hidden without moving or striking when its target is #{placement}",
           %{caster: caster, target: target, placement: placement} do
        row =
          build(:mob_skill_row, skill_id: 530, skill: "NJ_KIRIKAGE", level: 5, cast_time: 60_000)

        caster = %{caster | target_ref: {:player, @target_id}}

        assert {:ok, casting} =
                 CastingHandler.begin_cast(caster, row, System.system_time(:millisecond))

        assert casting.casting.unit_target == {:unit, :player, @target_id}

        :ok = SpatialIndex.remove_unit(:player, @target_id)

        if placement == :other_map do
          warped = %{target | x: 50, y: 50, map_name: "prontera"}
          :ok = UnitRegistry.update_unit_state(:player, @target_id, warped)
          :ok = SpatialIndex.add_unit(:player, @target_id, 50, 50, "prontera")
        end

        assert {:noreply, settled} = MobSession.handle_info({:casting, :complete}, casting)
        assert {settled.x, settled.y} == {10, 15}

        assert {:ok, {10, 15, "kirikage"}} =
                 SpatialIndex.get_unit_position(:mob, caster.instance_id)

        assert {:ok, {MobState, %{x: 10, y: 15}, _}} =
                 UnitRegistry.get_unit(:mob, caster.instance_id)

        assert hidden?(settled)
        refute_received {:struck, _, _}
      end
    end

    test "plans the landing around the target's placed cell rather than its older snapshot", %{
      caster: caster
    } do
      :ok = SpatialIndex.update_unit_position(:player, @target_id, 20, 15, "kirikage")

      assert {:ok, landed} = NjKirikage.cast(caster, {:unit, @target_id}, 3, definition())
      assert abs(landed.x - 20) <= 1 and abs(landed.y - 15) <= 1
    end

    test "moves next to the target hidden, then ends Hiding and strikes from there, in its cast",
         %{caster: caster} do
      stub(Movement, :set_position, fn type, id, state, map_name ->
        send(
          self(),
          {:landed, {state.x, state.y}, StatusStorage.has_status?(type, id, :sc_hiding)}
        )

        call_original(Movement, :set_position, [type, id, state, map_name])
      end)

      assert {:ok, landed} = NjKirikage.cast(caster, {:unit, @target_id}, 3, definition())

      cell = {landed.x, landed.y}
      assert abs(landed.x - 15) <= 1 and abs(landed.y - 15) <= 1
      refute cell == {15, 15}
      assert_received {:landed, ^cell, true}
      assert_received {:struck, ^cell, false}
      refute hidden?(landed)
    end

    test "without an eligible neighbor it lands on the blocked target cell before striking", %{
      caster: caster
    } do
      # All neighbors of x = 3 are inside the excluded map edge.
      :ok = Cell.put("kirikage", 3, 10, :skill_unit, 1, icewall: true, blocks_movement: true)
      target = build(:player_state, character_id: @target_id, map_name: "kirikage", x: 3, y: 10)
      :ok = UnitRegistry.register_unit(:player, @target_id, PlayerState, target, self())
      :ok = SpatialIndex.add_unit(:player, @target_id, 3, 10, "kirikage")
      stub(TargetResolver, :resolve, fn ref -> call_original(TargetResolver, :resolve, [ref]) end)

      expect(Combat, :execute_skill_attack, fn attacker, @target_id, _opts ->
        assert {attacker.x, attacker.y} == {3, 10}

        assert SpatialIndex.get_unit_position(:mob, caster.instance_id) ==
                 {:ok, {3, 10, "kirikage"}}

        refute hidden?(attacker)
        :ok
      end)

      row = build(:mob_skill_row, skill_id: 530, skill: "NJ_KIRIKAGE", level: 5, cast_time: 100)
      casting = %{caster | casting: %{row: row, unit_target: {:unit, :player, @target_id}}}

      assert {:noreply, settled} = MobSession.handle_info({:casting, :complete}, casting)

      assert {settled.x, settled.y} == {3, 10}

      assert {:ok, {MobState, %{x: 3, y: 10}, _pid}} =
               UnitRegistry.get_unit(:mob, caster.instance_id)
    end

    test "a blow that reaches it during its cast moves it only after it struck from the landing",
         %{caster: caster} do
      blow = {:blow, {caster.map_name, caster.deferred_epoch}, {15, 15}, 5, []}
      GenServer.cast(self(), {:movement, blow})

      assert {:ok, landed} = NjKirikage.cast(caster, {:unit, @target_id}, 3, definition())
      drain_mob_mailbox(landed)

      assert_received {:struck, {x, y}, false}
      assert abs(x - 15) <= 1 and abs(y - 15) <= 1
      refute_received {:struck, _cell, _hidden?}
    end
  end

  defp hidden?(%MobState{instance_id: id}), do: StatusStorage.has_status?(:mob, id, :sc_hiding)

  # Routes every message already in the mob session's own mailbox through its
  # callbacks, in order, as the session would.
  defp drain_mob_mailbox(state) do
    receive do
      {:"$gen_cast", request} ->
        {:noreply, state} = MobSession.handle_cast(request, state)
        drain_mob_mailbox(state)

      {:skill, _effect} = info ->
        {:noreply, state} = MobSession.handle_info(info, state)
        drain_mob_mailbox(state)
    after
      0 -> state
    end
  end

  test "a strike lands from a same-map warp destination but not from another map" do
    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    caster = player(%{530 => 5})
    strike = staged_strike(caster, 3)

    other_map = %{caster | map_name: "izlude"}
    assert {:ok, ^other_map} = NjKirikage.movement_step(strike, other_map, %{skill_id: 530})
    refute_received {:"$gen_cast", {:combat, {:apply_damage, _damage, _attacker, _hit}}}

    same_map = %{caster | x: 150, y: 190}
    assert {:ok, ^same_map} = NjKirikage.movement_step(strike, same_map, %{skill_id: 530})

    assert_received {:"$gen_cast",
                     {:combat, {:apply_damage, _damage, _attacker, %{skill_id: 530}}}}
  end
end
