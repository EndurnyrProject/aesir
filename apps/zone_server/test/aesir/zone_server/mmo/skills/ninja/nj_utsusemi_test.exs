defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjUtsusemiTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjUtsusemi
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  @mob 5_311

  setup do
    mob = build(:mob_state, instance_id: @mob, map_name: "prontera", x: 10, y: 10)
    :ok = UnitRegistry.register_unit(:mob, @mob, MobState, mob, self())
    %{mob: mob}
  end

  test "a recast below the held level keeps the held status and its spent charges", %{mob: mob} do
    assert {:ok, ^mob} = NjUtsusemi.cast(mob, :self, 5, NjUtsusemi.definition())
    StatusStorage.update_status(:mob, @mob, :sc_utsusemi, &%{&1 | val2: 1})
    held = StatusStorage.get_status(:mob, @mob, :sc_utsusemi)

    assert {:ok, ^mob} = NjUtsusemi.cast(mob, :self, 3, NjUtsusemi.definition())
    assert StatusStorage.get_status(:mob, @mob, :sc_utsusemi) == held
  end

  test "a recast at the held level refills the charges and restarts the duration", %{mob: mob} do
    assert {:ok, ^mob} = NjUtsusemi.cast(mob, :self, 3, NjUtsusemi.definition())
    StatusStorage.update_status(:mob, @mob, :sc_utsusemi, &%{&1 | val2: 1, expires_at: 0})

    before = System.monotonic_time(:millisecond)
    assert {:ok, ^mob} = NjUtsusemi.cast(mob, :self, 3, NjUtsusemi.definition())

    assert %StatusEntry{val1: 3, val2: 2, val3: 7, expires_at: expires_at} =
             StatusStorage.get_status(:mob, @mob, :sc_utsusemi)

    assert expires_at >= before + 40_000
  end
end
