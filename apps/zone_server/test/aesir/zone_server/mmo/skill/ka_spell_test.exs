defmodule Aesir.ZoneServer.Mmo.Skill.KaSpellTest do
  @moduledoc """
  Whom a Ka- skill accepts, what a refused target costs its caster, and that
  only players are held to the rule. Kaupe stands for the four skills.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.CastExecution
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlKaupe
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @kaupe 464
  @soul_linker_link 461
  @knight_link 452

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    :ok
  end

  test "the caster, its spouse, its child and any Soul Linker are accepted" do
    spouse = player(:knight)
    child = player(:baby_swordman)

    caster =
      player(:soul_linker, partner_id: spouse.character_id, child: child.character_id)

    # Classic has no baby Soul Linker.
    linkers =
      if GameMode.mode() == :renewal,
        do: [player(:soul_linker), player(:baby_soul_linker)],
        else: [player(:soul_linker)]

    for target <- [caster, spouse, child | linkers] do
      id = target.character_id
      assert {:ok, paid} = Interpreter.cast(caster, @kaupe, 2, {:unit, id})
      assert paid.stats.current_state.sp == 470

      assert %{val1: 2, started_at: start, expires_at: expiry} =
               StatusStorage.get_status(:player, id, :sc_kaupe)

      assert expiry - start == 600_000
      assert_received %SkillEffect{skill_id: 464, level: 2, target_id: ^id, result: 1}
    end

    refute StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
  end

  test "any player is accepted while the caster holds the Soul Linker link, and no other link" do
    caster = player(:soul_linker)
    stranger = player(:knight)
    target = {:unit, stranger.character_id}

    link(caster, @knight_link)
    assert {:failed, _paid, :skill_failed} = Interpreter.cast(caster, @kaupe, 1, target)
    refute StatusStorage.has_status?(:player, stranger.character_id, :sc_kaupe)
    :ok = StatusStorage.remove_status(:player, caster.character_id, :sc_stun)

    link(caster, @soul_linker_link)
    assert {:ok, _paid} = Interpreter.cast(caster, @kaupe, 1, target)
    assert StatusStorage.has_status?(:player, stranger.character_id, :sc_kaupe)
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
  end

  test "a refused player or a monster stuns the caster whatever its stun chance defense, with the SP spent and no effect shown" do
    stub(Resistance, :roll_rate, fn _defended_rate -> false end)
    stranger = player(:knight)
    mob = mob(stranger)

    for {type, id} <- [{:player, stranger.character_id}, {:mob, mob.instance_id}] do
      caster = player(:soul_linker, stats: %{base_stats: %{vit: 40, luk: 5}})

      assert {:failed, paid, :skill_failed} =
               Interpreter.cast(caster, @kaupe, 1, {:unit, {type, id}})

      assert paid.stats.current_state.sp == 480
      refute StatusStorage.has_status?(type, id, :sc_kaupe)

      assert %{val1: 1, started_at: start, expires_at: expiry} =
               StatusStorage.get_status(:player, caster.character_id, :sc_stun)

      # 500 ms less 40% for VIT, then less 10 ms per LUK in classic and plus
      # 500 ms in renewal.
      assert expiry - start == if(GameMode.mode() == :renewal, do: 800, else: 250)
      refute_received %SkillEffect{}
    end
  end

  test "the link opens other players, not monsters" do
    caster = player(:soul_linker)
    link(caster, @soul_linker_link)

    assert {:failed, _paid, :skill_failed} =
             Interpreter.cast(caster, @kaupe, 1, {:unit, {:mob, mob(caster).instance_id}})

    assert StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
  end

  test "a skill unit is refused like a monster" do
    caster = player(:soul_linker)
    {:ok, definition} = Catalog.by_id(@kaupe)

    assert {:failed, _paid, :skill_failed} =
             CastExecution.cast_at_skill_unit(SlKaupe, caster, {:unit, 77}, 1, definition)

    assert StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
    refute_received %SkillEffect{}
  end

  test "a monster casts on any unit" do
    stranger = player(:knight)
    caster = mob(stranger)
    {:ok, definition} = Catalog.by_id(@kaupe)

    assert {:ok, ^caster} =
             SlKaupe.cast(caster, {:unit, stranger.character_id}, 3, definition)

    assert {:ok, ^caster} = SlKaupe.cast(caster, :self, 3, definition)

    assert %{source_type: :mob} =
             StatusStorage.get_status(:player, stranger.character_id, :sc_kaupe)

    assert StatusStorage.has_status?(:mob, caster.instance_id, :sc_kaupe)
    refute StatusStorage.has_status?(:mob, caster.instance_id, :sc_stun)
  end

  defp link(caster, skill_id) do
    :ok =
      StatusStorage.apply_status(:player, caster.character_id, :sc_spirit,
        val1: 5,
        val2: skill_id
      )
  end

  defp mob(%{x: x, y: y, map_name: map}) do
    mob = build(:mob_state, instance_id: 7_810, x: x + 1, y: y, map_name: map)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp player(job, attrs \\ []) do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)
    {stats, attrs} = Keyword.pop(attrs, :stats, %{})

    progression = %{
      job_id: job_id,
      base_level: 70,
      job_level: 1,
      learned_skills: %{@kaupe => 3}
    }

    player =
      build(:player_state, [{:stats, Map.put(stats, :progression, progression)} | attrs])

    player = %{
      player
      | stats: Calculator.calculate_stats(player.stats, player.character_id)
    }

    player = put_in(player.stats.current_state.sp, 500)
    player = put_in(player.stats.derived_stats.max_sp, 500)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
