defmodule Aesir.ZoneServer.Mmo.Skills.Npc.TargetedAilmentsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition()
      )
      |> MobState.set_target(2001)
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 100, 100, mob.map_name)
    player(2001, 101)
    {:ok, mob: mob}
  end

  test "Lick drains 100 SP before even a resisted Stun", %{mob: mob} do
    duration = if GameMode.mode() == :renewal, do: 4500, else: 5000

    expect(Resistance, :defend, fn %{status: :sc_stun, rate: 6000, tick: ^duration}, _ ->
      assert_received {:"$gen_cast", {:unit, {:drain_sp, 100}}}
      :resisted
    end)

    cast(mob, 206, "NPC_LICK", 3)
    refute StatusStorage.has_status?(:player, 2001, :sc_stun)
  end

  test "Hallucination rolls 20% per level and lasts 30 seconds", %{mob: mob} do
    expect(Resistance, :roll_rate, fn 4000 -> true end)
    cast(mob, 207, "NPC_HALLUCINATION", 2)

    assert %{val1: 2, source_type: :mob, source_id: 1001} =
             entry = StatusStorage.get_status(:player, 2001, :sc_hallucination)

    assert entry.expires_at - entry.started_at == 30_000
  end

  test "Stop links both units for 15 seconds and freeing the target frees its caster", %{mob: mob} do
    cast(mob, 342, "NPC_STOP", 1)
    assert %{val2: 1001} = target = StatusStorage.get_status(:player, 2001, :sc_stop)
    assert %{val2: 2001} = caster = StatusStorage.get_status(:mob, 1001, :sc_stop)
    for entry <- [target, caster], do: assert(entry.expires_at - entry.started_at == 15_000)
    Interpreter.remove_on_map_change(:player, 2001)
    refute StatusStorage.has_status?(:mob, 1001, :sc_stop)
  end

  test "a refused Stop leaves the caster free", %{mob: mob} do
    expect(Resistance, :roll_chance, fn 10_000, 15_000, _ -> :resisted end)
    cast(mob, 342, "NPC_STOP", 1)
    refute StatusStorage.has_status?(:player, 2001, :sc_stop)
    refute StatusStorage.has_status?(:mob, 1001, :sc_stop)
  end

  test "an old Stop cannot undo a new pairing", %{mob: mob} do
    player(2002, 102)
    cast(mob, 342, "NPC_STOP", 1)
    cast(MobState.set_target(mob, 2002), 342, "NPC_STOP", 1)
    assert StatusStorage.has_status?(:player, 2001, :sc_stop)
    Interpreter.remove_status(:player, 2001, :sc_stop)
    assert StatusStorage.has_status?(:mob, 1001, :sc_stop)
    Interpreter.remove_status(:mob, 1001, :sc_stop)
    refute StatusStorage.has_status?(:player, 2002, :sc_stop)
  end

  test "Acid Breath poisons a secondary target only on landing", %{mob: mob} do
    player(2002, 110)

    stub(Combat, :execute_line_attack, fn _, _, opts ->
      assert opts[:length] == 14 and opts[:width] == 3
      assert opts[:element] == :poison and opts[:skill_ratio] == 600
      assert opts[:hit_rate_bonus_pct] == 100
      assert opts[:delivery] == :area and opts[:splash_recipient] == false
      send(self(), opts[:notify_on_survive])
      [2002]
    end)

    cast(mob, 657, "NPC_ACIDBREATH", 6)
    refute StatusStorage.has_status?(:player, 2002, :sc_poison)
    assert_received {_, module, payload}
    land(module, {payload, {:player, 2002}}, mob, 2002, 6)
    refute StatusStorage.has_status?(:player, 2001, :sc_poison)
  end

  test "Acid Breath retries the primary when the lane deals no damage", %{mob: mob} do
    stub(Combat, :execute_line_attack, fn _, _, _ -> [] end)

    stub(Combat, :execute_skill_attack, fn _, _, opts ->
      assert opts[:skill_ratio] == 100 and opts[:skip_range]
      send(self(), opts[:notify_on_survive])
      :ok
    end)

    cast(mob, 657, "NPC_ACIDBREATH", 1)
    assert_received {_, module, payload}
    land(module, payload, mob, 2001, 1)
  end

  defp land(module, payload, mob, id, level) do
    duration = if GameMode.mode() == :renewal, do: 18_000, else: 60_000

    expect(Resistance, :defend, fn %{status: :sc_poison, rate: 7000, tick: ^duration}, _ ->
      {:ok, duration}
    end)

    assert :ok = module.deferred(payload, mob)
    assert %{val1: ^level, source_id: 1001} = StatusStorage.get_status(:player, id, :sc_poison)
  end

  defp cast(mob, id, name, level) do
    row = %{skill: name, skill_id: id, level: level, target: :target, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
  end

  defp player(id, x) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Target#{id}",
        class: 0,
        base_level: 1,
        hp: 100,
        sp: 100,
        last_map: "prontera",
        last_x: x,
        last_y: 100
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
  end
end
