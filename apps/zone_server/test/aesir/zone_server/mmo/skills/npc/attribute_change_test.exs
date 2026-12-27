defmodule Aesir.ZoneServer.Mmo.Skills.Npc.AttributeChangeTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Stats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state, instance_id: 1001, mob_data: TestMob.definition()) |> TestMob.publish()

    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    {:ok, mob: mob}
  end

  test "each fixed change replaces defense for thirty minutes without changing attacks", %{
    mob: mob
  } do
    weapon = MobState.to_combatant(mob).weapon.element

    for {id, name, element} <- [
          {162, "NPC_CHANGEWATER", :water},
          {163, "NPC_CHANGEGROUND", :earth},
          {164, "NPC_CHANGEFIRE", :fire},
          {165, "NPC_CHANGEWIND", :wind},
          {166, "NPC_CHANGEPOISON", :poison},
          {167, "NPC_CHANGEHOLY", :holy},
          {168, "NPC_CHANGEDARKNESS", :shadow},
          {169, "NPC_CHANGETELEKINESIS", :ghost}
        ] do
      entry = cast(mob, id, name)
      assert entry.expires_at - entry.started_at == 1_800_000
      assert entry.val1 in 1..4
      entries = StatusStorage.get_unit_statuses(:mob, mob.instance_id)

      changed =
        MobState.to_combatant(%{mob | calculated: Stats.recalculate(mob, entries, ["Def_Ele"])})

      assert changed.element == {element, entry.val1}
      assert changed.weapon.element == weapon
      :ok = Interpreter.remove_status(:mob, mob.instance_id, :sc_elementalchange)
    end
  end

  test "Attribute Change rolls both the property and its level", %{mob: mob} do
    :rand.seed(:exsss, {17, 21, 33})

    rolls =
      for _ <- 1..12 do
        entry = cast(mob, 161, "NPC_ATTRICHANGE")
        assert entry.val2 in 0..9
        assert entry.val1 in 1..4
        :ok = Interpreter.remove_status(:mob, mob.instance_id, :sc_elementalchange)
        {entry.val2, entry.val1}
      end

    assert length(Enum.uniq_by(rolls, &elem(&1, 0))) > 1
    assert length(Enum.uniq_by(rolls, &elem(&1, 1))) > 1
  end

  test "a level-one recast leaves a stronger defense and its deadline intact", %{mob: mob} do
    :ok =
      Interpreter.apply_status(:mob, mob.instance_id, :sc_elementalchange,
        val1: 3,
        val2: 1,
        duration: 60_000
      )

    held = StatusStorage.get_status(:mob, mob.instance_id, :sc_elementalchange)
    assert cast(mob, 164, "NPC_CHANGEFIRE") == held
  end

  defp cast(mob, id, name) do
    row = %{skill: name, skill_id: id, level: 1, target: :self, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
    assert entry = StatusStorage.get_status(:mob, mob.instance_id, :sc_elementalchange)
    entry
  end
end
