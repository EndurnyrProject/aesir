defmodule Aesir.ZoneServer.Mmo.StatusEffect.MannerTest do
  use ExUnit.Case, async: true
  alias Aesir.ZoneServer.Mmo.StatusEffect.Manner

  test "the held mask selects independent refusals, leaving rooms open at 15" do
    actions = [:chat, :skill, :command, :item, :room]

    for {mask, denied} <- [
          {0, []},
          {1, [:chat]},
          {2, [:skill]},
          {4, [:command]},
          {8, [:item]},
          {16, [:room]},
          {15, [:chat, :skill, :command, :item]},
          {31, actions}
        ] do
      assert Enum.filter(actions, &Manner.blocks?(mask, &1)) == denied
    end
  end

  test "signed penalties subtract only while the result is negative and representable" do
    for {amount, expected} <- [{5, -35}, {-5, -25}, {0, -30}, {-30, 0}, {-31, 0}] do
      assert {:ok, ^expected} = Manner.adjust(-30, amount)
    end

    assert {:ok, -32_768} = Manner.adjust(0, 32_768)
    assert {:error, :out_of_range} = Manner.adjust(-32_768, 1)
    assert {:ok, 0} = Manner.adjust(3, 2)
    assert {:ok, -2} = Manner.adjust(3, 5)
  end
end
