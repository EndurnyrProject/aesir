defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKirikageTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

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
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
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
