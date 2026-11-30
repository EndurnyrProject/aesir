defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.SuitonTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Suiton
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @wizard 9

  defp entry(level, penalized),
    do: build(:status_entry, type: :sc_suiton, val1: level, val2: penalized)

  defp apply_on_player(level, penalized, job_id) do
    {:ok, applied} =
      Suiton.on_apply({:player, 900_000}, entry(level, penalized), %{target: %{job_id: job_id}})

    applied
  end

  test "a penalized holder loses the tabulated AGI and walks at half speed" do
    agi = for level <- 1..10, do: apply_on_player(level, 1, @wizard).val2

    assert agi == [0, 3, 3, 3, 5, 5, 5, 8, 8, 8]
    assert %{val2: 8, val3: 50} = applied = apply_on_player(10, 1, @wizard)
    assert Suiton.modifiers(applied, %{}) == %{agi: -8, movement_speed: 50}
  end

  test "an unpenalized holder keeps the status with no penalty" do
    applied = apply_on_player(10, 0, @wizard)

    assert %{val2: 0, val3: 0} = applied
    assert Suiton.modifiers(applied, %{}) == %{}
  end

  test "the Ninja line is never penalized" do
    for job_id <- [25, 4211, 4222] do
      assert %{val2: 0, val3: 0} = apply_on_player(10, 1, job_id)
    end
  end

  test "a penalized monster is stopped where it stands" do
    mob = build(:mob_state, instance_id: 900_100)
    :ok = UnitRegistry.register_unit(:mob, 900_100, MobState, mob, self())

    assert {:ok, %{val2: 3, val3: 50}} =
             Suiton.on_apply({:mob, 900_100}, entry(4, 1), %{target: %{}})

    assert_receive {:"$gen_cast", {:movement, :force_stop}}
  end

  test "a penalized homunculus is stopped through its owner" do
    homunculus =
      build(:homunculus_state, world_gid: 900_200, map_name: "prontera", x: 151, y: 150)

    :ok = UnitRegistry.register_unit(:homunculus, 900_200, HomunculusState, homunculus, self())

    assert {:ok, %{val3: 50}} =
             Suiton.on_apply({:homunculus, 900_200}, entry(1, 1), %{target: %{}})

    assert_receive {:"$gen_cast", {:homunculus, {:force_stop, 900_200}}}
  end

  test "a unit that resists a forced stop is penalized but not stopped" do
    :ok = MapFlags.set_runtime("suiton_bg", :battleground, true)
    mob = build(:mob_state, instance_id: 900_300, map_name: "suiton_bg")
    :ok = UnitRegistry.register_unit(:mob, 900_300, MobState, mob, self())

    assert {:ok, %{val2: 8, val3: 50}} =
             Suiton.on_apply({:mob, 900_300}, entry(10, 1), %{target: %{}})

    refute_receive {:"$gen_cast", {:movement, :force_stop}}, 50
  end
end
