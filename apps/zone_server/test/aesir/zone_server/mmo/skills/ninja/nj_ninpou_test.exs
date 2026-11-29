defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjNinpouTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Passives

  test "adds 50 SP per skill regen tick at rank 10 and stacks with Increase SP Recovery" do
    ninja =
      build(:player_stats,
        derived_stats: %{max_sp: 1000},
        progression: %{learned_skills: %{533 => 10}}
      )

    with_sp_recovery =
      build(:player_stats,
        derived_stats: %{max_sp: 1000},
        progression: %{learned_skills: %{533 => 10, 9 => 3}}
      )

    assert Passives.regen(ninja).skill_sp_regen == 50
    assert Passives.regen(with_sp_recovery).skill_sp_regen == 65
  end

  test "truncates each skill's SP term on its own" do
    ninja =
      build(:player_stats,
        derived_stats: %{max_sp: 1249},
        progression: %{learned_skills: %{533 => 10}}
      )

    with_sp_recovery =
      build(:player_stats,
        derived_stats: %{max_sp: 1249},
        progression: %{learned_skills: %{533 => 10, 9 => 3}}
      )

    assert Passives.regen(ninja).skill_sp_regen == 54
    assert Passives.regen(with_sp_recovery).skill_sp_regen == 70
  end
end
