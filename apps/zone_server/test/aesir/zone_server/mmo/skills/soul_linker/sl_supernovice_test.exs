defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSupernoviceTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.SoulLinker.SlSupernovice
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    {:ok, definition} = Catalog.by_id(451)
    %{caster: player(:soul_linker, 0), definition: definition}
  end

  test "a successful roll requests one clear after showing the link and before Esma Ready",
       %{caster: caster, definition: definition} do
    target = player(:super_novice, 3)

    expect(Resistance, :roll_success, fn 1 ->
      assert_received %SkillEffect{skill_id: 451, level: 1, result: 1}
      refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
      true
    end)

    assert {:ok, ^caster} =
             SlSupernovice.cast(caster, {:unit, target.character_id}, 1, definition)

    assert_received {:"$gen_cast", {:progression, :clear_death_count}}
    refute_received {:"$gen_cast", {:progression, :clear_death_count}}
    assert StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "an unsuccessful roll leaves the death count alone but still opens Esma Ready",
       %{caster: caster, definition: definition} do
    target = player(:super_novice, 3)
    expect(Resistance, :roll_success, fn 1 -> false end)

    assert {:ok, ^caster} =
             SlSupernovice.cast(caster, {:unit, target.character_id}, 1, definition)

    refute_received {:"$gen_cast", {:progression, :clear_death_count}}
    assert StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "a zero death count skips the roll but still opens Esma Ready",
       %{caster: caster, definition: definition} do
    target = player(:super_novice, 0)
    reject(&Resistance.roll_success/1)

    assert {:ok, ^caster} =
             SlSupernovice.cast(caster, {:unit, target.character_id}, 1, definition)

    refute_received {:"$gen_cast", {:progression, :clear_death_count}}
    assert StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "a refused link neither rolls nor opens Esma Ready",
       %{caster: caster, definition: definition} do
    target = player(:novice, 3)
    reject(&Resistance.roll_success/1)

    assert {:failed, ^caster, :skill_failed} =
             SlSupernovice.cast(caster, {:unit, target.character_id}, 1, definition)

    refute_received {:"$gen_cast", {:progression, :clear_death_count}}
    refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "a monster caster can trigger a clear and receive Esma Ready", %{definition: definition} do
    target = player(:super_novice, 3)
    mob = build(:mob_state, x: target.x + 1, y: target.y, map_name: target.map_name)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    expect(Resistance, :roll_success, fn 1 -> true end)

    assert {:ok, ^mob} =
             SlSupernovice.cast(mob, {:unit, {:player, target.character_id}}, 2, definition)

    assert_received %SkillEffect{skill_id: 451, src_id: source_id, level: 2, result: 1}
    assert source_id == mob.instance_id
    assert_received {:"$gen_cast", {:progression, :clear_death_count}}
    assert %{val1: 2} = StatusStorage.get_status(:mob, mob.instance_id, :sc_sma)
  end

  defp player(job, deaths) do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)

    player =
      build(:player_state,
        vars: %{DieCounter.var() => deaths},
        stats: %{progression: %{job_id: job_id, base_level: 70, job_level: 30}}
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
