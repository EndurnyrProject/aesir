defmodule Aesir.ZoneServer.Mmo.LinkSkillTreeTest do
  @moduledoc """
  Which skills a soul link unlocks: the tree's spirit skills behind their
  prerequisites, and the other half's song for each song a Bard or Dancer knows
  at 10.
  """
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.SkillTree
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  @blacksmith 10
  @alchemist 18
  @bard 19
  @dancer 20

  @basic 1
  @adrenaline_rush 111
  @advanced_adrenaline_rush 459
  @pharmacy 228
  @twilight [496, 497, 498]
  @whistle 319
  @poem_of_bragi 321
  @humming 327
  @fortunes_kiss 329

  test "a Blacksmith holds Advanced Adrenaline Rush from Adrenaline Rush 5" do
    assert SkillTree.link_tree(progression(@blacksmith, %{@adrenaline_rush => 5}), :blacksmith) ==
             %{@advanced_adrenaline_rush => 1}

    assert SkillTree.link_tree(progression(@blacksmith, %{@adrenaline_rush => 4}), :blacksmith) ==
             %{}
  end

  test "an Alchemist holds the three Twilight skills from Pharmacy 10, but one already known" do
    held = SkillTree.link_tree(progression(@alchemist, %{@pharmacy => 10}), :alchemist)
    assert Map.take(held, @twilight) == %{496 => 1, 497 => 1, 498 => 1}

    below = SkillTree.link_tree(progression(@alchemist, %{@pharmacy => 9}), :alchemist)
    assert Map.take(below, @twilight) == %{}

    known =
      SkillTree.link_tree(progression(@alchemist, %{@pharmacy => 10, 496 => 1}), :alchemist)

    assert Map.take(known, @twilight) == %{497 => 1, 498 => 1}
  end

  test "a Bard or Dancer holds the counterpart of each own song at 10" do
    bard = progression(@bard, %{@whistle => 10, @poem_of_bragi => 9})
    assert SkillTree.link_tree(bard, :bard_dancer) == %{@humming => 10}

    dancer = progression(@dancer, %{@humming => 10, @fortunes_kiss => 9})
    assert SkillTree.link_tree(dancer, :bard_dancer) == %{@whistle => 10}
  end

  test "no link, or points that reach only the first job's tree, give nothing" do
    blacksmith = progression(@blacksmith, %{@adrenaline_rush => 5})

    assert SkillTree.link_tree(blacksmith, nil) == %{}
    assert SkillTree.link_tree(%{blacksmith | job_change_levels: %{}}, :blacksmith) == %{}
  end

  # A character that changed job at job level 1, so the nine Basic Skill points
  # already reach the second job's tree.
  defp progression(job_id, learned) do
    %PlayerProgression{
      job_id: job_id,
      base_level: 99,
      job_level: 50,
      job_change_levels: %{"second" => 1},
      learned_skills: Map.put(learned, @basic, 9)
    }
  end
end
