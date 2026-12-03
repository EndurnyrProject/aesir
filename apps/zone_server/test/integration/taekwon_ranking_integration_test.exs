defmodule Aesir.ZoneServer.Integration.TaekwonRankingIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Net.RankingRequest
  alias Aesir.Net.RankingResponse
  alias Aesir.ZoneServer.Mmo.Fame.TaekwonBoard

  @taekwon 4046
  @star_gladiator 4047
  @baby_taekwon 4225

  test "a TaeKwon reads its board over packets and a ranked job change evicts it" do
    offline = Aesir.Factory.insert(:character, class: @baby_taekwon, fame: 7)
    Aesir.Factory.insert(:character, class: @star_gladiator, fame: 50)

    character =
      Aesir.Factory.insert(:character,
        class: @taekwon,
        base_level: 50,
        job_level: 40,
        hp: 500,
        sp: 300,
        fame: 9
      )

    start_supervised!(TaekwonBoard)
    assert TaekwonBoard.member?(character.id)
    player = start_player_session(character: character, position: {150, 150})
    flush_packets()

    simulate_incoming_message(player.pid, %RankingRequest{category: :RANKING_TAEKWON})

    assert_receive {:packet_sent,
                    %RankingResponse{
                      category: :RANKING_TAEKWON,
                      result: :OK,
                      own_fame: 9,
                      entries: entries
                    }, :gameplay}

    assert Enum.map(entries, &{&1.character_id, &1.fame}) == [{character.id, 9}, {offline.id, 7}]

    send(player.pid, {:progression, {:change_job, @star_gladiator}})

    assert_eventually(fn -> not TaekwonBoard.member?(character.id) end)
    assert TaekwonBoard.member?(offline.id)
  end
end
