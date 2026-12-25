defmodule Aesir.ZoneServer.Mmo.Skill.EsSpellTest do
  @moduledoc """
  Whom a player may strike with an Es- spell, what a refused target costs, and
  what Kaina takes off the SP. Estin stands for the family.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillDamage
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.EsSpell
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @kaina 466
  @estin 467

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :disable_delay

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    :ok
  end

  test "an enemy player or Homunculus stuns the player for exactly half a second, with the SP spent and no hit" do
    stub(Resistance, :roll_rate, fn _defended_rate -> false end)
    enemy = player()
    :ok = MapFlags.set_runtime(enemy.map_name, :pvp, true)
    homunculus = homunculus(enemy)

    for target <- [{:player, enemy.character_id}, {:homunculus, homunculus.world_gid}] do
      caster = player(stats: %{base_stats: %{vit: 40, luk: 5}})

      assert {:failed, paid, :skill_failed} =
               Interpreter.cast(caster, @estin, 3, {:unit, target})

      # Estin 3 costs 22 SP.
      assert paid.stats.current_state.sp == 478

      assert %{val1: 3, started_at: start, expires_at: expiry} =
               StatusStorage.get_status(:player, caster.character_id, :sc_stun)

      assert expiry - start == 500
      refute_received %SkillDamage{}
    end
  end

  test "a skill unit is no monster" do
    caster = player()

    assert {:failed, ^caster, :skill_failed} =
             EsSpell.gate(caster, {:unit, {:skill_unit, 77}})

    assert StatusStorage.has_status?(:player, caster.character_id, :sc_stun)
  end

  test "a monster is struck, and a monster strikes any unit" do
    caster = player()
    mob = mob(caster)

    assert {:ok, paid} = Interpreter.cast(caster, @estin, 1, {:unit, mob.instance_id})
    assert paid.stats.current_state.sp == 482
    assert_received %SkillDamage{skill_id: @estin, target_id: 7_820}
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_stun)

    assert :ok = EsSpell.gate(mob, {:unit, {:player, caster.character_id}})
    refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_stun)
  end

  test "Kaina cuts 3, 5 or 7 percent of the SP per level from base level 70, 80 and 90" do
    {:ok, definition} = Catalog.by_id(@estin)

    # Estin 7 costs 30 SP: 21% is 6.3, 35% is 10.5 and 49% is 14.7, each cut truncated.
    for {base_level, sp} <- [{69, 30}, {70, 24}, {79, 24}, {80, 20}, {89, 20}, {90, 16}] do
      caster = player(base_level: base_level, skills: %{@estin => 7, @kaina => 7})
      assert %{sp: ^sp, sp_requirement: ^sp} = EsSpell.cost(caster, 7, definition)
    end

    unskilled = player(base_level: 90)
    assert %{sp: 30} = EsSpell.cost(unskilled, 7, definition)
  end

  test "Kaina's cut comes off the SP every other modifier left, and the cast spends the result" do
    caster = player(base_level: 90, skills: %{@estin => 7, @kaina => 7})
    caster = put_in(caster.stats.modifiers.equipment[{:skill_use_sp, @estin}], 10)

    # 30 - 10 = 20, less 9 of 9.8.
    assert {:ok, paid} = Interpreter.cast(caster, @estin, 7, {:unit, mob(caster).instance_id})
    assert paid.stats.current_state.sp == 489
  end

  defp mob(%{x: x, y: y, map_name: map}) do
    mob =
      build(:mob_state,
        instance_id: 7_820,
        mob_data: TestMob.definition(hp: 100_000),
        x: x + 1,
        y: y,
        map_name: map
      )

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp homunculus(%{x: x, y: y, map_name: map, character_id: owner_id}) do
    gid = 7_830

    homunculus =
      build(:homunculus_state,
        owner_character_id: owner_id,
        world_gid: gid,
        lifecycle: :active,
        hp: 100,
        max_hp: 100,
        x: x,
        y: y,
        map_name: map
      )

    :ok = UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, gid, x, y, map)
    homunculus
  end

  defp player(opts \\ []) do
    progression = %{
      job_id: 4049,
      base_level: Keyword.get(opts, :base_level, 90),
      job_level: 1,
      learned_skills: Keyword.get(opts, :skills, %{@estin => 7})
    }

    stats = opts |> Keyword.get(:stats, %{}) |> Map.put(:progression, progression)
    player = build(:player_state, stats: stats)
    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    player = put_in(player.stats.current_state.sp, 500)
    player = put_in(player.stats.derived_stats.max_sp, 500)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
