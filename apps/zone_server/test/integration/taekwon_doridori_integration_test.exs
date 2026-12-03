defmodule Aesir.ZoneServer.Integration.TaekwonDoridoriIntegrationTest do
  @moduledoc """
  `/doridori` through live sessions from packet ingress: two TaeKwons sit side
  by side and both hold the rest, the request arms the bonus, and the next skill
  SP recovery spends it and starts Earth Scroll at the Happy Break level.
  """

  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.DoridoriRequest
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @moduletag :capture_log

  @tag natural_regen: true
  test "a resting TaeKwon's doridori starts Earth Scroll at its next skill SP recovery" do
    {first, first_player} = taekwon({150, 150})
    {_second, second_player} = taekwon({151, 150})

    simulate_incoming_message(first_player.pid, %ActionRequest{action: 2})
    assert eventually(fn -> get_player_state(first_player.pid).action_state == :sitting end)
    refute get_player_state(first_player.pid).taekwon_rest

    simulate_incoming_message(second_player.pid, %ActionRequest{action: 2})

    assert eventually(fn ->
             get_player_state(first_player.pid).taekwon_rest and
               get_player_state(second_player.pid).taekwon_rest
           end)

    simulate_incoming_message(first_player.pid, %DoridoriRequest{})
    assert eventually(fn -> :sys.get_state(first_player.pid).regen_timing.doridori end)

    # Bring the skill SP interval to its edge rather than waiting 10 seconds.
    :sys.replace_state(first_player.pid, fn session ->
      %{session | regen_timing: %{session.regen_timing | skill_sp_acc: 9_999}}
    end)

    assert eventually(fn ->
             match?(
               %StatusEntry{val1: 5},
               StatusStorage.get_status(:player, first.id, :sc_earthscroll)
             )
           end)

    refute :sys.get_state(first_player.pid).regen_timing.doridori
  end

  defp taekwon(position) do
    character =
      Aesir.Factory.insert(:character,
        class: 4046,
        base_level: 45,
        job_level: 30,
        hp: 300,
        sp: 10,
        learned_skills: %{"1" => 9, "422" => 3, "423" => 5}
      )

    {character,
     start_player_session(character: character, position: position, map_name: "prontera")}
  end
end
