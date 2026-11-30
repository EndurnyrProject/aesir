defmodule Aesir.ZoneServer.Integration.NinjaSuitonWaterballIntegrationTest do
  @moduledoc """
  Exercises Hidden Water through the real field entry of a walking monster and
  a wizard, then a Water Ball cast by the wizard from inside the field.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Net.MoveRequest
  alias Aesir.Net.SkillCast
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobSession

  @moduletag :capture_log

  @ninja 25
  @wizard 9
  @waterball 86
  @mob_hp 50_000
  @center {150, 150}

  test "a Hidden Water field stops a walking monster with its penalty, and a Water Ball cast inside it consumes the cells it uses" do
    ninja = start_caster(@ninja, %{}, {150, 140})
    wizard = start_caster(@wizard, %{"#{@waterball}" => 2}, {154, 150})

    assert {:ok, %{group_id: suiton_id}} =
             Unit.place(get_player_state(ninja.pid), :nj_suiton, 4, @center)

    walker = start_mob_session(position: {150, 156}, max_hp: @mob_hp, vit: 0, luk: 0)
    MobSession.move_to(walker.pid, 150, 144)

    assert_eventually(fn ->
      match?(%{val2: 3, val3: 50}, StatusStorage.get_status(:mob, walker.unit_id, :sc_suiton))
    end)

    assert_eventually(fn -> get_mob_state(walker.pid).movement_state == :standing end)
    assert {150, y} = position(walker)
    assert y in 148..152

    simulate_incoming_message(wizard.pid, %MoveRequest{dest_x: 152, dest_y: 150})

    assert_eventually(fn ->
      player_position(wizard) == {152, 150} and
        StatusStorage.has_status?(:player, wizard.character.id, :sc_suiton)
    end)

    simulate_incoming_message(wizard.pid, %SkillCast{
      skill_id: @waterball,
      level: 2,
      target_id: walker.unit_id
    })

    consumed = for x <- 151..152, y <- 149..151, do: {x, y}
    field = for x <- 148..152, y <- 148..152, do: {x, y}

    assert_eventually(fn ->
      match?(%{cells: cells} when length(cells) == 19, Storage.get(suiton_id))
    end)

    assert Enum.sort(Storage.get(suiton_id).cells) == Enum.sort(field -- consumed)

    assert_eventually(fn ->
      not StatusStorage.has_status?(:player, wizard.character.id, :sc_suiton)
    end)
  end

  defp start_caster(class, learned_skills, {x, y} = position) do
    character =
      insert(:character,
        class: class,
        base_level: 99,
        dex: 99,
        sp: 200,
        last_map: "prontera",
        last_x: x,
        last_y: y,
        learned_skills: learned_skills
      )

    start_player_session(character: character, map_name: "prontera", position: position)
  end

  defp position(mob) do
    state = get_mob_state(mob.pid)
    {state.x, state.y}
  end

  defp player_position(session) do
    state = get_player_state(session.pid)
    {state.x, state.y}
  end
end
