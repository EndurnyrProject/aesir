defmodule Aesir.ZoneServer.Mmo.Skills.SoulLinker.SpiritLinkTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @links %{
    445 => [],
    447 => [],
    448 => [],
    449 => [],
    450 => [],
    451 => [],
    452 => [{450, 1}],
    453 => [{449, 1}],
    454 => [{447, 1}],
    455 => [],
    456 => [{457, 1}],
    457 => [],
    458 => [{445, 1}],
    460 => [{455, 1}],
    461 => [{448, 1}],
    494 => [{451, 5}]
  }

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), packet)
      :ok
    end)

    :ok
  end

  test "each link has its mode's cast times and the same SP and duration progression" do
    mode = GameMode.mode()

    for id <- Map.keys(@links),
        {rank, sp, duration} <- [
          {1, 460, 150_000},
          {2, 360, 200_000},
          {3, 260, 250_000},
          {4, 160, 300_000},
          {5, 60, 350_000}
        ] do
      assert {:ok, definition} = Catalog.by_id(id)
      assert Definition.requirement_at_level(definition.sp_cost, rank) == sp
      assert Definition.table_at_level(definition.duration, rank) == duration

      actual =
        {Definition.table_at_level(definition.cast_time, rank),
         Definition.table_at_level(definition.fixed_cast_time, rank),
         Definition.table_at_level(definition.after_cast_delay, rank)}

      expected =
        case {mode, id} do
          {:pre_renewal, _id} -> {1_000, 0, 500}
          {:renewal, 448} -> {800, 200, 0}
          {:renewal, _id} -> {0, 1_000, 0}
        end

      assert actual == expected, "link #{id}, rank #{rank} in #{mode}"
    end
  end

  test "the Soul Linker can learn all sixteen links with the mode's prerequisites" do
    {:ok, job_id} = AvailableJobs.job_name_to_id(:soul_linker)
    tree = SkillTree.tree_for(job_id)
    mode = GameMode.mode()

    for {id, prereqs} <- @links do
      expected = if id == 451 and mode == :renewal, do: [{448, 1}], else: prereqs
      assert %{owner_job_id: ^job_id, max_level: 5, requires: ^expected} = tree[id]
    end
  end

  test "only Spirit of Rebirth lets the caster aim the link at themselves" do
    caster = player(:soul_linker, Map.new(@links, fn {id, _prereqs} -> {id, 1} end))

    for id <- Map.keys(@links) -- [494],
        target <- [:self, {:unit, {:player, caster.character_id}}] do
      assert {:error, :no_target_self} = Interpreter.cast(caster, id, 1, target)
    end

    assert {:failed, paid, :skill_failed} = Interpreter.cast(caster, 494, 1, :self)
    assert paid.stats.current_state.sp == 40
    refute_received %SkillEffect{}
  end

  test "a successful link shows its effect and grants Esma Ready to the caster" do
    caster = player(:soul_linker, %{452 => 5})
    knight = player(:knight)

    assert {:ok, paid} = Interpreter.cast(caster, 452, 5, {:unit, {:player, knight.character_id}})
    assert paid.stats.current_state.sp == 440

    assert %{val1: 5, val2: 452, started_at: start, expires_at: expiry} =
             StatusStorage.get_status(:player, knight.character_id, :sc_spirit)

    assert expiry - start == 350_000

    assert %{val1: 5, started_at: start, expires_at: expiry} =
             StatusStorage.get_status(:player, caster.character_id, :sc_sma)

    assert expiry - start == 3_000
    refute StatusStorage.has_status?(:player, knight.character_id, :sc_sma)

    assert_received %SkillEffect{skill_id: 452, level: 5, result: 1} = effect
    assert effect.src_id == caster.character_id
    assert effect.target_id == knight.character_id
  end

  test "a wrong class or monster spends the SP without showing the link or granting Esma Ready" do
    caster = player(:soul_linker, %{452 => 1})
    wizard = player(:wizard)
    mob = build(:mob_state, instance_id: 7_802, x: caster.x + 1, y: caster.y)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)

    for {type, id} <- [{:player, wizard.character_id}, {:mob, mob.instance_id}] do
      assert {:failed, paid, :skill_failed} = Interpreter.cast(caster, 452, 1, {:unit, id})
      assert paid.stats.current_state.sp == 40
      refute StatusStorage.has_status?(type, id, :sc_spirit)
      refute StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
      refute_received %SkillEffect{}
    end
  end

  test "keeping a stronger link still shows the effect and grants Esma Ready" do
    caster = player(:soul_linker, %{452 => 1})
    knight = player(:knight)
    id = knight.character_id

    :ok =
      StatusInterpreter.apply_status(:player, id, :sc_spirit,
        val1: 5,
        val2: 452,
        duration: 350_000
      )

    stronger = StatusStorage.get_status(:player, id, :sc_spirit)

    assert {:ok, paid} = Interpreter.cast(caster, 452, 1, {:unit, id})
    assert paid.stats.current_state.sp == 40
    assert StatusStorage.get_status(:player, id, :sc_spirit) == stronger
    assert %{val1: 1} = StatusStorage.get_status(:player, caster.character_id, :sc_sma)
    assert_received %SkillEffect{skill_id: 452, level: 1, result: 1}
  end

  test "Esma Ready survives Dispell and buff clearing" do
    caster = player(:soul_linker, %{452 => 1})
    knight = player(:knight)
    assert {:ok, _paid} = Interpreter.cast(caster, 452, 1, {:unit, knight.character_id})

    ref = {:player, caster.character_id}
    assert :ok = Dispel.dispel(ref)
    assert :ok = ClearBuffs.clear(ref, [:buffs])
    assert StatusStorage.has_status?(:player, caster.character_id, :sc_sma)
  end

  test "a monster caster can link a matching player and receive Esma Ready" do
    knight = player(:knight)
    mob = build(:mob_state, instance_id: 7_802, x: knight.x + 1, y: knight.y)
    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    assert {:ok, definition} = Catalog.by_id(452)
    assert {:ok, module} = Catalog.active_module_for(:sl_knight)

    assert {:ok, ^mob} = module.cast(mob, {:unit, knight.character_id}, 1, definition)

    assert %{val2: 452, source_type: :mob} =
             StatusStorage.get_status(:player, knight.character_id, :sc_spirit)

    assert StatusStorage.has_status?(:mob, mob.instance_id, :sc_sma)
  end

  defp player(job, skills \\ %{}) do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)

    player =
      build(:player_state,
        stats: %{
          progression: %{job_id: job_id, base_level: 70, job_level: 30, learned_skills: skills}
        }
      )

    stats = Calculator.calculate_stats(player.stats, player.character_id)
    player = %{player | stats: stats}
    player = put_in(player.stats.current_state.sp, 500)
    player = put_in(player.stats.derived_stats.max_sp, 500)
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
