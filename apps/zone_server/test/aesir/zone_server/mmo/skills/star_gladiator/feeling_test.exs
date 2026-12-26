defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.FeelingTest do
  use Aesir.DataCase, async: false

  import Aesir.Factory

  alias Aesir.Net.SkillMenuReply
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator, as: SG
  alias Aesir.ZoneServer.Mmo.Skills.StarGladiator.SgFeel
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillMenuHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  test "each slot can remember the same map, but cannot be overwritten" do
    assert {:ok, sun} = SG.feel(%SG{}, :sun, "payon")
    assert {:ok, moon} = SG.feel(sun, :moon, "payon")
    assert {:ok, all} = SG.feel(moon, :star, "payon")
    assert %SG{feel_sun: "payon", feel_moon: "payon", feel_star: "payon"} = all
    assert {:error, :occupied} = SG.feel(all, :sun, "izlude")
  end

  test "old_reply_cannot_accept_new_map" do
    character = insert(:character, class: 4047)
    player = PlayerState.new(character)
    {first, reply} = offer(%{player | map_name: "payon"})
    {second, current} = offer(%{player | map_name: "izlude"})
    refute current.selected_id == reply.selected_id
    assert {:noreply, cancelled} = SkillMenuHandler.handle_reply(%{reply | cancel: true}, first)

    for state <- [
          cancelled,
          put_in(first.game_state.action_state, :dead),
          put_in(first.game_state.map_name, "izlude"),
          SkillMenuHandler.clear(first),
          SkillMenuHandler.clear_feeling(first),
          second
        ] do
      assert {:noreply, unchanged} = SkillMenuHandler.handle_reply(reply, state)
      assert unchanged.game_state.star_gladiator == %SG{}
    end

    assert {:noreply, %{pending_skill_menu: nil}} =
             SkillMenuHandler.handle_reply(reply, %{first | game_state: nil})

    assert {:noreply, _} = SkillMenuHandler.handle_reply(%{reply | extra_ids: [1]}, first)
    assert SG.load(Repo.reload!(character)) == %SG{}
    refute_received {:send, _, {:star_gladiator_info, _}}
    assert {:noreply, saved} = SkillMenuHandler.handle_reply(current, second)
    assert saved.game_state.star_gladiator.feel_moon == "izlude"

    assert {:ok, repeat} =
             SgFeel.cast(%{saved.game_state | map_name: "payon"}, :self, 2, SgFeel.definition())

    assert repeat.pending_star_gladiator_info == {:existing, :moon, "izlude"}
    refute repeat.pending_menu_offer
    assert PlayerState.new(Repo.reload!(character)).star_gladiator.feel_moon == "izlude"

    assert_received {:send, _,
                     {:star_gladiator_info,
                      %{result: :SAVED, slot: :MOON, designation: {:map_name, "izlude"}}}}
  end

  defp offer(player) do
    {:ok, staged} = SgFeel.cast(player, :self, 2, SgFeel.definition())
    %{entry_ids: [id], kind: :OPTIONS} = offer = staged.pending_menu_offer
    state = %{connection_pid: self(), game_state: player, pending_skill_menu: offer}
    {state, %SkillMenuReply{src_skill_id: 427, selected_id: id}}
  end
end
