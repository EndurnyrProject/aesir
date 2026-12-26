defmodule Aesir.ZoneServer.Integration.StarGladiatorAngelIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  alias Aesir.Net.ActionRequest
  alias Aesir.Net.DoridoriRequest
  alias Aesir.Net.StarGladiatorInfo
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator

  @tag natural_regen: true
  test "the next skill SP recovery consumes Doridori and the reset survives login" do
    old = Application.fetch_env(:zone_server, :sg_angel_skill_ratio)
    Application.put_env(:zone_server, :sg_angel_skill_ratio, 10_000)

    on_exit(fn ->
      case old do
        :error -> Application.delete_env(:zone_server, :sg_angel_skill_ratio)
        {:ok, value} -> Application.put_env(:zone_server, :sg_angel_skill_ratio, value)
      end
    end)

    character =
      Aesir.Factory.insert(:character,
        class: 4047,
        base_level: 90,
        job_level: 50,
        sp: 10,
        hp: 300,
        learned_skills: %{"1" => 9, "423" => 5},
        sg_feel_sun: "payon",
        sg_feel_moon: "izlude",
        sg_feel_star: "prontera",
        sg_hate_sun: 0,
        sg_hate_moon: 1002,
        sg_hate_star: 1003
      )

    other =
      Aesir.Factory.insert(:character,
        class: 4046,
        base_level: 45,
        job_level: 30,
        sp: 10,
        hp: 300,
        learned_skills: %{"1" => 9, "423" => 5}
      )

    start = fn ->
      start_player_session(
        character: Repo.reload!(character),
        map_name: "prontera",
        position: {150, 150}
      )
    end

    session = start.()
    neighbor = start_player_session(character: other, map_name: "prontera", position: {151, 150})
    on_exit(fn -> end_player_session(neighbor) end)
    assert get_player_state(session.pid).star_gladiator.hate_sun == 0

    for player <- [session, neighbor],
        do: simulate_incoming_message(player.pid, %ActionRequest{action: 2})

    assert eventually(fn -> get_player_state(session.pid).taekwon_rest end)
    simulate_incoming_message(session.pid, %DoridoriRequest{})
    assert eventually(fn -> :sys.get_state(session.pid).regen_timing.doridori end)

    :sys.replace_state(session.pid, fn state ->
      %{state | regen_timing: %{state.regen_timing | skill_sp_acc: 9999}}
    end)

    assert_receive {:packet_sent, %StarGladiatorInfo{result: :RESET}, :gameplay}, 2_000
    assert get_player_state(session.pid).star_gladiator == %StarGladiator{}
    end_player_session(session)
    next = start.()
    on_exit(fn -> end_player_session(next) end)
    choices = get_player_state(next.pid).star_gladiator
    assert choices == %StarGladiator{}
    refute StarGladiator.marked?(choices, :star, "prontera")
    refute StarGladiator.anger_slot(choices, 1002, :normal)
    refute StarGladiator.blessing_slot(choices, 1002, :normal, ~D[2026-01-01])
  end
end
