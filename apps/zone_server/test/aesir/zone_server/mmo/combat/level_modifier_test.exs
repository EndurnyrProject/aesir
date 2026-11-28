defmodule Aesir.ZoneServer.Mmo.Combat.LevelModifierTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Combat.LevelModifier

  test "scales a ratio by base level / 100 only above level 99" do
    assert LevelModifier.skill_ratio(350, 99) == 350
    assert LevelModifier.skill_ratio(350, 50) == 350
    assert LevelModifier.skill_ratio(350, 100) == 350
    assert LevelModifier.skill_ratio(350, 175) == div(350 * 175, 100)
  end

  test "a running ratio adds its term to the running value before scaling" do
    assert {:running, ratio} = LevelModifier.running_ratio(250, 175)
    assert ratio.(100) == div(350 * 175, 100)
    assert ratio.(140) == div(390 * 175, 100)
    assert {:running, ratio} = LevelModifier.running_ratio(250, 99)
    assert ratio.(140) == 390
  end
end
