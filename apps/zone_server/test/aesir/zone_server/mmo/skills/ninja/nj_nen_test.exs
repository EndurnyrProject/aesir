defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjNenTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjNen
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @ninja 5_430
  @mob 5_431

  test "pays 5% of max HP with the SP and refuses once HP does not exceed that share" do
    assert {:ok, paid} = SkillInterpreter.cast(ninja(51), 543, 1, :self)
    assert {paid.stats.current_state.hp, paid.stats.current_state.sp} == {1, 80}
    assert %StatusEntry{val1: 1} = StatusStorage.get_status(:player, @ninja, :sc_nen)

    StatusInterpreter.remove_status(:player, @ninja, :sc_nen)

    assert {:error, :insufficient_hp} = SkillInterpreter.cast(ninja(50), 543, 1, :self)
    refute StatusStorage.has_status?(:player, @ninja, :sc_nen)
  end

  test "a lower-level recast over a held higher level pays and changes nothing" do
    caster = ninja(1_000)
    params = [val1: 5, caster_id: @ninja, duration: 90_000]
    :ok = StatusInterpreter.apply_status(:player, @ninja, :sc_nen, params)
    held = StatusStorage.get_status(:player, @ninja, :sc_nen)

    assert {:ok, paid} = SkillInterpreter.cast(caster, 543, 1, :self)
    assert {paid.stats.current_state.hp, paid.stats.current_state.sp} == {950, 80}
    assert StatusStorage.get_status(:player, @ninja, :sc_nen) == held
  end

  test "a mob caster pays nothing and holds Nen at the cast level" do
    mob = build(:mob_state, instance_id: @mob, map_name: "prontera", x: 10, y: 10)
    :ok = UnitRegistry.register_unit(:mob, @mob, MobState, mob, self())

    assert {:ok, ^mob} = NjNen.cast(mob, {:unit, @mob}, 3, NjNen.definition())
    assert %StatusEntry{val1: 3} = StatusStorage.get_status(:mob, @mob, :sc_nen)
  end

  defp ninja(hp) do
    caster =
      %Character{
        id: @ninja,
        account_id: @ninja,
        name: "Nen#{@ninja}",
        last_map: "prontera",
        last_x: 10,
        last_y: 10,
        class: 25,
        base_level: 50,
        job_level: 10,
        sex: "M"
      }
      |> PlayerState.new()
      |> put_in([Access.key!(:stats), Access.key!(:current_state), Access.key!(:hp)], hp)
      |> put_in([Access.key!(:stats), Access.key!(:current_state), Access.key!(:sp)], 100)
      |> put_in([Access.key!(:stats), Access.key!(:derived_stats), Access.key!(:max_hp)], 1_000)
      |> put_in([Access.key!(:stats), Access.key!(:progression), Access.key!(:learned_skills)], %{
        543 => 5
      })

    :ok = UnitRegistry.register_unit(:player, @ninja, PlayerState, caster, self())
    caster
  end
end
