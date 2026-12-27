defmodule Aesir.ZoneServer.Mmo.Skills.Npc.EmotionTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition(modes: [:can_move, :can_attack, :aggressive, :angry])
      )
      |> TestMob.publish()
      |> MobState.set_target(2001)
      |> MobState.set_state(:berserk)

    :ok = UnitRegistry.register_unit(:mob, 1001, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, 1001, 100, 100, mob.map_name)

    stub(Emote, :show, fn ref, type ->
      send(self(), {:bubble, ref, type})
      :ok
    end)

    {:ok, mob: mob}
  end

  test "a display-only emotion uses the low byte, keeps the target and restores angry state", %{
    mob: mob
  } do
    changed = cast(%{mob | aggressive: false}, 197, %{val1: 0x3695})
    assert_received {:bubble, {:mob, 1001}, 0x95}
    assert changed.aggressive
    assert changed.target_ref == mob.target_ref
    refute held()
  end

  test "setting a passive mode unlocks combat and selecting the original mode restores it", %{
    mob: mob
  } do
    passive = cast(mob, 197, %{val1: 19, val2: 0x81})
    assert_received {:bubble, {:mob, 1001}, 19}
    assert passive.skill_state == :idle
    assert passive.target_ref == nil
    refute passive.aggressive
    assert passive.calculated.mode == 0x81
    assert %{val1: 3, val2: 0x81, expires_at: nil} = held()
    restored = cast(MobState.set_target(passive, 2001), 197, %{val2: 0x885})
    refute held()
    assert restored.calculated.mode == 0x885
    assert restored.aggressive
    assert restored.target_ref == mob.target_ref
  end

  test "Emotion On adds to a held set and removes aggression for passive masks without unlocking",
       %{mob: mob} do
    walking = MobState.set_state(mob, :walk)
    changed = cast(walking, 197, %{val2: 0x3095})
    assert changed.target_ref == mob.target_ref
    assert changed.skill_state == :walk
    passive = cast(MobState.set_state(changed, :rush), 474, %{val2: 0x81})
    assert passive.target_ref == mob.target_ref
    assert passive.calculated.mode == 0x3091
    assert %{val2: 0x3095, val3: 0x81, val4: 4} = held()
    angry = cast(passive, 474, %{val2: 0x3885})
    assert angry.calculated.mode == 0x3891
    assert angry.aggressive
    refute MobState.mode?(angry, :aggressive)
  end

  test "an unchanged addition retires a previous override, including its removal mask", %{
    mob: mob
  } do
    passive = cast(mob, 474, %{val2: 0x81})
    assert passive.calculated.mode == 0x881
    restored = cast(passive, 474, %{val2: 0x885})
    refute held()
    assert restored.calculated.mode == 0x885
  end

  test "reset precedes fresh deltas and removal alone never starts a mode", %{mob: mob} do
    passive = cast(mob, 197, %{val2: 0x81})
    fresh = cast(passive, 197, %{val3: 2, val4: 0x800, val5: 1})
    assert fresh.calculated.mode == 0x87
    cleared = cast(fresh, 197, %{val4: 4, val5: 1})
    assert cleared.calculated.mode == 0x885
    refute held()
  end

  defp cast(mob, id, fields) do
    name = if id == 197, do: "NPC_EMOTION", else: "NPC_EMOTION_ON"

    row = %{
      skill: name,
      skill_id: id,
      level: 3,
      target: :self,
      condition: Map.put(fields, :type, :always)
    }

    assert {:ok, changed} = Executor.execute(mob, row)
    changed
  end

  defp held, do: StatusStorage.get_status(:mob, 1001, :sc_modechange)
end
