defmodule Aesir.ZoneServer.Mmo.Skills.Npc.ArmorChangeTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state, instance_id: 1001, mob_data: TestMob.definition()) |> TestMob.publish()

    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    {:ok, mob: mob}
  end

  test "Stone Skin and Anti Magic replace one another and truncate the signed adjustment", %{
    mob: mob
  } do
    entry = cast(mob, 675, "NPC_STONESKIN", 3)
    assert entry.expires_at - entry.started_at == 30_000
    assert hit(mob, %{dmg_type: :physical}) == 42
    assert hit(mob, %{dmg_type: :magic}) == 164
    assert hit(mob, %{dmg_type: :misc, weapon_flag?: true}) == 42
    assert hit(mob, %{dmg_type: :misc}) == 103

    cast(mob, 676, "NPC_ANTIMAGIC", 3)
    assert hit(mob, %{dmg_type: :physical}) == 164
    assert hit(mob, %{dmg_type: :magic}) == 42

    :ok = Interpreter.remove_status(:mob, mob.instance_id, :sc_armorchange)
    assert hit(mob, %{dmg_type: :physical}) == 103
  end

  test "short Stone Skin repeats the strength cycle before Defender divides the hit", %{mob: mob} do
    entry = cast(mob, 675, "NPC_STONESKIN", 7)
    assert entry.expires_at - entry.started_at == 2_000
    assert hit(mob, %{dmg_type: :physical, is_short: false}) == 62

    assert :ok =
             Interpreter.apply_status(:mob, mob.instance_id, :sc_armor, val1: 1, duration: 15_000)

    assert hit(mob, %{dmg_type: :physical, is_short: false}) == 7
  end

  test "level ten Anti Magic cancels magic and doubles weapon damage for two seconds", %{mob: mob} do
    entry = cast(mob, 676, "NPC_ANTIMAGIC", 10)
    assert entry.expires_at - entry.started_at == 2_000
    assert hit(mob, %{dmg_type: :magic}) == 0
    assert hit(mob, %{dmg_type: :physical}) == 206
  end

  defp cast(mob, id, name, level) do
    row = %{skill: name, skill_id: id, level: level, target: :self, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
    assert entry = StatusStorage.get_status(:mob, mob.instance_id, :sc_armorchange)
    entry
  end

  defp hit(mob, hit), do: Interpreter.absorb_damage(:mob, mob.instance_id, 103, hit)
end
