defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.IncHealRateTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Efst
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.IncHealRate

  describe "metadata" do
    test "id/properties" do
      meta = IncHealRate.metadata()
      assert meta.id == :sc_inchealrate
      assert :buff in meta.properties
    end

    test "icon healplus resolves via Mmo.Efst" do
      assert IncHealRate.metadata().icon == :healplus
      assert is_integer(Efst.id(:healplus))
    end
  end

  test "is registered in Effects.all/0" do
    assert IncHealRate in Effects.all()
  end
end
