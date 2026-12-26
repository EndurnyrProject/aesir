defmodule Aesir.ZoneServer.Integration.StarGladiatorFriendIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.ClusterTestHelper
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyCreateRequest
  alias Aesir.Net.PartyInviteNotify
  alias Aesir.Net.PartyInviteRequest
  alias Aesir.Net.PartyInviteResponse
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoCombofinish
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkCounter
  alias Aesir.ZoneServer.Mmo.StatusStorage

  test "each party peer spends the increase only on the next matching roll" do
    on_exit(&ClusterTestHelper.clear_all/0)
    star = join(4047, %{"418" => 1, "419" => 7, "442" => 3})
    monk = join(15, %{"263" => 5, "273" => 5})
    simulate_incoming_message(star.pid, %PartyCreateRequest{name: "Friends"})
    assert_receive {:packet_sent, %PartyActionResult{action: "create", success: true}, _}, 1000

    simulate_incoming_message(star.pid, %PartyInviteRequest{
      target_char_id: get_player_state(monk.pid).character_id,
      target_name: ""
    })

    assert_receive {:packet_sent, %PartyInviteNotify{party_id: party}, _}, 1000
    simulate_incoming_message(monk.pid, %PartyInviteResponse{party_id: party, accept: true})

    assert_receive {:packet_sent, %PartyActionResult{action: "invite_response", success: true},
                    _},
                   1000

    a = get_player_state(star.pid)
    b = get_player_state(monk.pid)
    mob = start_mob_session(max_hp: 100_000, position: {150, 151})
    target = {:unit, get_mob_state(mob.pid).instance_id}
    StatusStorage.apply_status(:player, a.character_id, :sc_readycounter, val1: 1)
    assert {:ok, _} = TkCounter.cast(a, target, 7, TkCounter.definition())
    seed_roll()
    assert {:skill_attack, _, :quadruple} = Passives.attack_replacement(b)
    seed_roll()
    assert :normal = Passives.attack_replacement(b)
    refute StatusStorage.has_status?(:player, a.character_id, :sc_skillrate_up)
    assert {:ok, _} = MoCombofinish.cast(b, target, 5, MoCombofinish.definition())
    seed_roll()
    assert %{skill_id: 419} = TaekwonCombo.open_from_swing(a, :hit, 0).taekwon_combo
    seed_roll()
    refute TaekwonCombo.open_from_swing(a, :hit, 0).taekwon_combo
  end

  defp join(job, skills) do
    character =
      insert(:character,
        class: job,
        base_level: 70,
        job_level: 50,
        last_map: "prontera",
        learned_skills: Map.put(skills, "1", 9)
      )

    start_player_session(character: character, map_name: "prontera", position: {150, 150})
  end

  defp seed_roll do
    n =
      Enum.find(1..100, fn n ->
        :rand.seed(:exsss, {n, 2, 3})
        :rand.uniform(100) in 31..60
      end)

    :rand.seed(:exsss, {n, 2, 3})
  end
end
