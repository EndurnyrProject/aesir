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
end
