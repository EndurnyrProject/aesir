defmodule Aesir.ZoneServer.Mmo.Skills.Priest.PrStrecoveryTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrStrecovery
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  test "ends No Recovery on the target" do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    caster = build(:player_state, character_id: 1_000)
    :ok = StatusStorage.apply_status(:player, 1_000, :sc_norecover_state)

    assert {:ok, _caster} = PrStrecovery.cast(caster, :self, 1, PrStrecovery.definition())

    refute StatusStorage.has_status?(:player, 1_000, :sc_norecover_state)
  end

  test "an undead self-caster is blinded a second later instead of cured" do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    caster = build(:player_state, character_id: 1_000)
    caster = put_in(caster.stats.modifiers.status_effects, %{element_override: {:undead, 1}})
    :ok = StatusStorage.apply_status(:player, 1_000, :sc_stun)
    :ok = StatusStorage.apply_status(:player, 1_000, :sc_norecover_state)

    assert {:ok, _caster} = PrStrecovery.cast(caster, :self, 1, PrStrecovery.definition())

    assert StatusStorage.has_status?(:player, 1_000, :sc_stun)
    refute StatusStorage.has_status?(:player, 1_000, :sc_norecover_state)

    assert_receive {:skill,
                    {:deferred, PrStrecovery,
                     %{unit_type: :player, target_id: 1_000, caster_id: 1_000}}},
                   1_100
  end
end
