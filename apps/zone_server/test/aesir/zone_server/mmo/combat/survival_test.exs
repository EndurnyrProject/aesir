defmodule Aesir.ZoneServer.Mmo.Combat.SurvivalTest do
  @moduledoc """
  The attacker's view of a killing hit on a player who comes back from it:
  whether the target outlives the hit, before and after its session settled it,
  and which of the attacker's effects then run.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Impact
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.Survival
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFirewall
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @hp 40
  @fire_wall 18

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_stats, fn _id, _fields, _opts -> {:ok, %Character{}} end)

    stub(CharacterPersistence, :update_character, fn _id, _fields, _opts ->
      {:ok, %Character{}}
    end)

    :ok
  end

  test "damage below the HP is outlived; a killing hit only by a player who comes back from it" do
    :ok = MapFlags.set_runtime("survival_gvg", :gvg, true)
    knight = player(:knight)
    held = player(:knight) |> kaizel()
    on_gvg = player(:knight, "survival_gvg") |> kaizel()
    novice = player(:super_novice)
    novice_on_gvg = player(:super_novice, "survival_gvg")
    used = player(:super_novice) |> Map.put(:guardian_angel_used, true) |> publish()

    for target <- [knight, held, on_gvg, used],
        do: assert(outlives?(target, @hp - 1) == {true, true})

    for target <- [held, novice, novice_on_gvg],
        do: assert(outlives?(target, @hp) == {true, true})

    for target <- [knight, on_gvg, used], do: assert(outlives?(target, @hp) == {false, false})
  end

  test "the answer is the same once the target's session settled the hit" do
    for target <- [player(:knight) |> kaizel(), player(:super_novice)] do
      settle(target, 500_000)
      assert outlives?(target, 500_000) == {true, true}
    end

    knight = player(:knight)
    settle(knight, 500_000)
    assert outlives?(knight, 500_000) == {false, false}
  end

  test "the answer never wavers while the session settles the hit" do
    for _round <- 1..20, target <- [player(:knight) |> kaizel(), player(:super_novice)] do
      attacker =
        Task.async(fn ->
          Enum.all?(1..500, fn _ask -> outlives?(target, 500_000) == {true, true} end)
        end)

      settle(target, 500_000)
      assert Task.await(attacker)
    end
  end

  test "a revived player killed again before its invincibility ends does not outlive it" do
    revived = player(:knight) |> kaizel() |> settle(500_000)
    refute Survival.outlives?(revived, 500_000)
  end

  test "effects still reach a player whose session is settling a death it comes back from" do
    stub(Resistance, :roll_rate, fn _rate -> true end)
    held = player(:knight) |> kaizel() |> at_zero_hp()
    knight = player(:knight) |> at_zero_hp()

    assert :ok = Interpreter.apply_status(:player, held.character_id, :sc_blind, params())

    assert {:error, :target_dead} =
             Interpreter.apply_status(:player, knight.character_id, :sc_blind, params())

    assert {:ok, _cell} = push(held)
    assert {:error, :target_dead} = push(knight)
  end

  test "a spell's effect runs on the hit Kaizel answers and outlasts the revive" do
    target = player(:knight) |> kaizel()
    %{character_id: id} = target
    :ok = Interpreter.apply_status(:player, id, :sc_blessing, val1: 10, duration: 60_000)

    assert {:ok, %{hit?: true, survives?: true}} = strike(target)

    assert_received {:"$gen_cast", {:unit, {:apply_damage, damage, source, metadata}}}
    {:noreply, revived} = HealthHandler.apply_damage(damage, source, metadata, session(target))

    assert PlayerState.living?(revived.game_state)
    assert StatusStorage.has_status?(:player, id, :sc_quagmire)
    refute StatusStorage.has_status?(:player, id, :sc_blessing)

    # A field already striking the player strikes on, and this one kills.
    assert {:ok, %{hit?: true, survives?: false}} = strike(revived.game_state)
  end

  test "a delayed hit tells the player's session it is one, a hit dealt at once does not" do
    %{character_id: id} = player(:knight)
    attacker = build(:mob_state, instance_id: 9_802, x: 150, y: 149)

    hit = fn mob, _target ->
      DamageApplication.apply_unit_damage(:player, self(), id, 5, %{}, {:mob, 9_802})
      mob
    end

    impact = %Impact{
      token: make_ref(),
      target: {:player, id},
      target_pid: self(),
      started_at: 0,
      max_distance: 14
    }

    :ok = DelayedHit.track(%Landing{at: 0, caster: {:mob, 9_802}, impact: impact, land: hit})
    DelayedHit.land_due(0, attacker)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 5, _source, %{landing?: true}}}}

    hit.(attacker, nil)
    assert_received {:"$gen_cast", {:unit, {:apply_damage, 5, _source, at_once}}}
    refute Map.has_key?(at_once, :landing?)
  end

  test "a spell's effect does not run on a player it kills" do
    target = player(:knight)

    assert {:ok, %{hit?: true, survives?: false}} = strike(target)
    refute StatusStorage.has_status?(:player, target.character_id, :sc_quagmire)
  end

  test "Fire Wall burns on after the strike its target came back from, counting from the new HP" do
    test_pid = self()
    cell = {150, 150}

    stub(Combat, :resolve_combatant, fn _type, _id ->
      {:ok, %{unit_type: :player, unit_id: 1, element: :neutral, race: :formless}}
    end)

    # 40 HP: the second strike of 25 kills, and the target is back up.
    stub(Combat, :apply_skill_unit_damage, fn _, _, _, _, _, _, _, opts ->
      send(test_pid, {:strike, Keyword.take(opts, [:prior_damage, :hp_before])})
      hp = Keyword.get(opts, :hp_before, 40)
      {:ok, %{hit?: true, damage: 25, survives?: true, moved?: false, hp_before: hp}}
    end)

    group = %Group{
      group_id: 1,
      skill_id: @fire_wall,
      skill_name: :mg_firewall,
      level: 3,
      caster_id: 1,
      caster_type: :player,
      map_name: "prontera",
      center: cell,
      origin: {150, 148},
      cells: [cell],
      interval: 20,
      state: %{cell_budget: %{cell => 3}}
    }

    MgFirewall.on_unit_hit(group, cell, {:player, 2}, 0)

    assert_received {:strike, [prior_damage: 0]}
    assert_received {:strike, second}
    assert Enum.sort(second) == [hp_before: 40, prior_damage: 25]
    assert_received {:strike, [prior_damage: 0]}
  end

  # The rule asked with the target's state, and as a hit's equipment stages ask.
  defp outlives?(target, damage) do
    proc = %{
      target: %{unit_type: :player, unit_id: target.character_id},
      target_hp: @hp,
      attack_flag: 0
    }

    %{attack_effects?: stage?} = EquipProcDispatch.hit_event(%{proc: proc}, damage)
    {Survival.outlives?(target, damage), stage?}
  end

  defp params, do: [val1: 1, duration: 5_000]

  defp strike(target) do
    caster = build(:mob_state, instance_id: 9_801, x: 150, y: 148)
    :ok = UnitRegistry.register_unit(:mob, 9_801, MobState, caster, self())

    MagicAttack.apply_skill_unit_damage(
      MobState.to_combatant(caster),
      :player,
      target.character_id,
      @fire_wall,
      1,
      :fire,
      100,
      fixed_damage: 500_000,
      additional_effect: fn _source, {type, id} ->
        Interpreter.apply_status(type, id, :sc_quagmire, params())
      end,
      report_hit: true
    )
  end

  defp push(%{character_id: id}), do: Knockback.knockback(:player, id, 150, 149, 2, [])

  defp kaizel(player) do
    :ok =
      Interpreter.apply_status(:player, player.character_id, :sc_kaizel,
        val1: 7,
        duration: 1_800_000
      )

    player
  end

  # The target's own session taking the hit; returns the state it published.
  defp settle(player, damage) do
    {:noreply, settled} = HealthHandler.apply_damage(damage, {:mob, 7}, session(player))
    settled.game_state
  end

  defp session(player), do: build(:session_state, game_state: player)

  defp at_zero_hp(player), do: publish(put_in(player.stats.current_state.hp, 0))

  defp publish(player) do
    :ok = UnitRegistry.update_unit_state(:player, player.character_id, player)
    player
  end

  # A level 50 player with 40 HP left, at 99% of its next level.
  defp player(job, map \\ "prontera") do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)
    {:ok, next} = JobManagement.get_base_exp(job, 50)

    progression = %{
      job_id: job_id,
      base_level: 50,
      job_level: 10,
      base_exp: div(next * 99 + 99, 100),
      job_exp: 0,
      skill_point: 0,
      status_point: 0
    }

    player = build(:player_state, map_name: map, stats: %{progression: progression})
    %{character_id: id, x: x, y: y} = player
    stats = Calculator.calculate_stats(player.stats, id)
    player = %{player | stats: put_in(stats.current_state.hp, @hp)}
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, x, y, map)
    player
  end
end
