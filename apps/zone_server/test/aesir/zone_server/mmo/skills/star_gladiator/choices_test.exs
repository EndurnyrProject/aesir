defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.ChoicesTest do
  use Aesir.DataCase, async: true

  import Aesir.Factory

  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator, as: SG
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "a failed write does not return a replacement holder" do
    player = %PlayerState{character_id: 2_000_000_000}
    assert {:error, :character_not_found} = SG.save(player, %SG{hate_sun: 0})
  end

  test "only leaving the lineage clears the occupied slots in the class update" do
    choices = %SG{feel_moon: "payon", hate_sun: 0}
    assert {^choices, []} = SG.on_job_change(choices, 4047, 4239)
    assert {^choices, []} = SG.on_job_change(choices, 4047, 4226)
    assert {^choices, []} = SG.on_job_change(choices, 4046, 4047)
    assert {cleared, fields} = SG.on_job_change(choices, 4047, 4049)
    assert cleared == %SG{}
    assert Map.new(fields) == %{sg_feel_moon: nil, sg_hate_sun: nil}
  end

  test "saving a choice writes only that slot and clearing leaves Mission alone" do
    character = insert(:character, taekwon_mission_count: 7)
    empty = SG.load(character)
    assert empty == struct!(SG)
    player = %PlayerState{character_id: character.id}

    chosen = %{
      empty
      | feel_sun: "payon",
        feel_moon: "izlude",
        feel_star: "prontera",
        hate_sun: 0,
        hate_moon: 1002,
        hate_star: 1039
    }

    assert {:ok, saved} = SG.save(player, chosen)
    assert saved.star_gladiator == chosen
    assert SG.load(Repo.reload!(character)) == chosen
    assert {:ok, _} = SG.save(saved, SG.clear(chosen))
    refreshed = Repo.reload!(character)
    assert SG.load(refreshed) == empty
    assert refreshed.taekwon_mission_count == 7
  end
end
