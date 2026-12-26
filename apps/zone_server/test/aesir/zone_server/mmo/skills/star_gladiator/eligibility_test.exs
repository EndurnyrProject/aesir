defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.EligibilityTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator, as: SG

  test "the same marked map remains warm when Comfort changes at midnight" do
    choices = %SG{feel_sun: "payon", feel_moon: "payon"}
    assert SG.marked?(choices, :sun, "payon")
    refute SG.marked?(choices, :star, "payon")
    assert SG.comfort?(choices, :sun, "payon", ~D[2026-01-02], :normal)
    refute SG.comfort?(choices, :sun, "payon", ~D[2026-01-03], :normal)
    assert SG.comfort?(choices, :moon, "payon", ~D[2026-01-03], :normal)
    refute SG.comfort?(choices, :moon, "izlude", ~D[2026-01-03], :normal)
  end

  test "Anger takes the first match, Blessing the first eligible match even on Star days" do
    choices = %SG{hate_sun: 0, hate_moon: 0, hate_star: 0}
    assert SG.anger_slot(choices, 0, :normal) == :sun
    assert SG.blessing_slot(choices, 0, :normal, ~D[2026-01-05]) == :moon
    assert SG.blessing_slot(choices, 0, :normal, ~D[2026-01-10]) == :sun
    refute SG.anger_slot(choices, 1002, :normal)
    refute SG.blessing_slot(choices, 1002, :normal, ~D[2026-01-05])
    refute SG.blessing_slot(%SG{hate_star: 0}, 0, :normal, ~D[2026-01-01])
  end

  test "Miracle overrides map, day and class without granting a real map mark" do
    choices = %SG{hate_sun: 1002}
    assert SG.comfort?(choices, :sun, "payon", ~D[2026-01-01], :miracle)
    refute SG.marked?(choices, :sun, "payon")
    assert SG.anger_slot(choices, 1002, :miracle) == :star
    assert SG.blessing_slot(choices, 1003, :miracle, ~D[2026-01-01]) == :star
  end
end
