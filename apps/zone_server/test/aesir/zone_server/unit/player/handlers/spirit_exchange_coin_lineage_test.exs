defmodule Aesir.ZoneServer.Unit.Player.Handlers.SpiritExchangeCoinLineageTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritExchangeHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag game_mode: :renewal
  @night_watch 4306

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    stub(Broadcast, :to_visible_players, fn _state, _update, _opts -> :ok end)
    stub(Targeting, :validate_enemy_relation_allow_dead, fn _source, _target -> :ok end)
    :ok = UnitRegistry.register_player(player_state(1, 15), self())
    :ok
  end

  test "a Night Watch refuses a delivered sphere" do
    state = %{connection_pid: self(), game_state: player_state(2, @night_watch)}
    request = %{source_id: 1, source_pid: self(), target_id: 2}

    assert {:noreply, ^state} = SpiritExchangeHandler.receive_sphere(state, request)
  end

  test "a Night Watch keeps its coins against an absorb" do
    target = with_sphere(player_state(2, @night_watch))
    state = %{connection_pid: self(), game_state: target}
    token = make_ref()
    request = %{source_id: 1, source_pid: self(), target_id: 2, token: token}

    assert {:noreply, ^state} = SpiritExchangeHandler.absorb_spheres(state, request)
    refute_receive {:"$gen_cast", {:skill, {:spirit_absorb_result, ^token, 2, _count}}}
  end

  defp player_state(id, job_id) do
    state =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Player #{id}",
        last_map: "prontera",
        last_x: 50,
        last_y: 50,
        sex: "M",
        base_level: 1,
        job_level: 1,
        class: job_id
      })

    %{state | party_id: 10}
  end

  defp with_sphere(state) do
    {spheres, _entry} = SpiritSpheres.summon(state.spirit_spheres, 60_000, 5)
    %{state | spirit_spheres: spheres}
  end
end
