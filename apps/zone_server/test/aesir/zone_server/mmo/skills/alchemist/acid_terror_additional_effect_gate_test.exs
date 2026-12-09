defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AcidTerrorAdditionalEffectGateTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.EquipBreak
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmAcidterror
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  defp monster do
    spawn = %MobSpawn{
      mob: 1002,
      amount: 1,
      respawn_time: 0,
      spawn_area: %MobSpawn.SpawnArea{x: 0, y: 0}
    }

    MobState.new(2301, TestMob.definition(), spawn, "prontera", 0, 0)
  end

  setup :set_mimic_from_context

  setup do
    {:ok, definition} = Catalog.by_id(230)
    {:ok, definition: definition}
  end

  test "the cast rolls nothing; only a player's hit asks for the blocked-hit notice", %{
    definition: definition
  } do
    reject(&TargetResolver.resolve/1)
    reject(&StatusInterpreter.apply_status/4)
    reject(&EquipBreak.resolve_slot/4)

    for {caster, on_block?} <- [{%PlayerState{stats: %Stats{}}, true}, {monster(), false}] do
      stub(Combat, :execute_acid_terror_attack, fn ^caster, 2302, opts ->
        assert opts[:notify_on_survive] == {self(), AmAcidterror, {2302, 5}}
        assert opts[:notify_on_block] == on_block?
        :ok
      end)

      assert {:ok, ^caster} = AmAcidterror.cast(caster, {:unit, 2302}, 5, definition)
    end
  end

  test "a monster's connected hit can bleed and break a surviving player's armor", %{
    definition: definition
  } do
    caster = monster()
    stub(Combat, :execute_acid_terror_attack, fn ^caster, 2302, _opts -> :ok end)

    stub(TargetResolver, :resolve, fn 2302 ->
      {:ok, self(), %PlayerState{stats: %Stats{}}, :player}
    end)

    expect(StatusInterpreter, :apply_status, fn :player, 2302, :sc_bleeding, opts ->
      assert opts[:caster_id] == 2301
      assert opts[:source_type] == :mob
      assert opts[:success_rate] == 15
      :ok
    end)

    expect(EquipBreak, :resolve_slot, fn _rate, {:player, 2302, _stats}, :armor, [] -> [] end)

    assert {:ok, ^caster} = AmAcidterror.cast(caster, {:unit, 2302}, 5, definition)
    assert :ok = AmAcidterror.deferred({2302, 5}, caster)
  end
end
