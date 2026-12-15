defmodule Aesir.ZoneServer.Unit.Player.Handlers.SitHandlerTest do
  use ExUnit.Case, async: false

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ActionRequest
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.PacketHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "sitting broadcasts a sit-down action to the area, actor included" do
    player = register(player(1, :idle))

    assert {:noreply, %{game_state: %{action_state: :sitting}}} =
             SitHandler.handle_sit(%{game_state: player})

    assert_receive {:"$gen_cast", {:send_packet, %DamageDealt{src_id: 1, type: 2}}}
  end

  test "standing broadcasts a stand-up action to the area, actor included" do
    player = register(player(1, :sitting))

    assert {:noreply, %{game_state: %{action_state: :idle}}} =
             SitHandler.handle_stand(%{game_state: player})

    assert_receive {:"$gen_cast", {:send_packet, %DamageDealt{src_id: 1, type: 3}}}
  end

  test "a seated player can request to stand without Basic Skill" do
    seated = %{player(1, :sitting) | pending_map_load: nil}
    seated = put_in(seated.stats.progression.learned_skills, %{})

    state = %SessionState{
      game_state: register(seated),
      connection_pid: self(),
      regen_timing: %Timing{}
    }

    assert {:noreply, %{game_state: %{action_state: :idle}}} =
             PacketHandler.handle_message(%ActionRequest{action: 3}, state)

    assert_receive {:"$gen_cast", {:send_packet, %DamageDealt{src_id: 1, type: 3}}}
    refute_received {:send, _, {_, %SkillCastFailed{}}}
  end

  test "a forced stand ends Tension Relax and restarts the sitting regeneration" do
    player = register(player(1, :sitting))
    :ok = StatusStorage.apply_status(:player, 1, :sc_tensionrelax, val1: 1)
    timing = %Timing{sitting_hp_acc: 900, sitting_sp_acc: 400, skill_hp_acc: 300}

    assert {:noreply, stood} =
             SitHandler.handle_force_stand(%{game_state: player, regen_timing: timing})

    assert stood.game_state.action_state == :idle
    assert stood.regen_timing == %{timing | sitting_hp_acc: 0, sitting_sp_acc: 0}
    refute StatusStorage.has_status?(:player, 1, :sc_tensionrelax)
    assert_receive {:"$gen_cast", {:send_packet, %DamageDealt{src_id: 1, type: 3}}}
  end

  test "a forced stand leaves a player who is not sitting alone" do
    state = %{game_state: register(player(1, :trading)), regen_timing: %Timing{}}

    assert {:noreply, ^state} = SitHandler.handle_force_stand(state)
  end

  test "a refused transition broadcasts nothing" do
    player = register(player(1, :trading))

    assert {:noreply, %{game_state: %{action_state: :trading}}} =
             SitHandler.handle_sit(%{game_state: player})

    refute_receive {:"$gen_cast", {:send_packet, %DamageDealt{}}}
  end

  test "blocked posture requests leave the player in place and send an info notice" do
    requests = [
      {1, :idle, &SitHandler.handle_sit_request/1},
      {2, :sitting, &SitHandler.handle_stand_request/1}
    ]

    for {id, posture, request} <- requests do
      player = register(%{player(id, posture) | action_blocks: 0x040})
      state = %{game_state: player, connection_pid: self(), regen_timing: %Timing{}}

      assert {:noreply, ^state} = request.(state)

      assert_received {:send, :world,
                       {:chat_notice,
                        %ChatNotice{kind: :INFO, text: "This action is currently blocked."}}}

      refute_received {:"$gen_cast", {:send_packet, %DamageDealt{}}}
    end
  end

  test "a sit request ends the attack first, then sits or refuses the blocked player" do
    for {id, blocks, posture} <- [{1, 0, :sitting}, {3, 0x040, :idle}] do
      swing = Process.send_after(self(), :pending_swing, 60_000)

      attacker = %{
        player(id, :attacking)
        | action_blocks: blocks,
          pending_map_load: nil,
          combat_target_id: id + 1,
          combat_action_type: 7,
          continuous_attack_timer: swing
      }

      attacker = put_in(attacker.stats.progression.learned_skills, %{1 => 3})
      state = %SessionState{game_state: register(attacker), connection_pid: self()}

      assert {:noreply, %{game_state: stopped}} =
               PacketHandler.handle_message(%ActionRequest{action: 2}, state)

      assert %{action_state: ^posture, combat_target_id: nil, continuous_attack_timer: nil} =
               stopped

      assert Process.read_timer(swing) == false

      if blocks == 0,
        do: refute_received({:send, :world, {:chat_notice, %ChatNotice{}}}),
        else:
          assert_received(
            {:send, :world,
             {:chat_notice, %ChatNotice{text: "This action is currently blocked."}}}
          )
    end
  end

  test "a status that prevents sitting takes precedence over the posture block" do
    player = register(%{player(1, :idle) | action_blocks: 0x040})
    :ok = StatusStorage.apply_status(:player, 1, :sc_dancing, val1: 1)
    state = %{game_state: player, connection_pid: self()}

    assert {:noreply, ^state} = SitHandler.handle_sit_request(state)
    refute_received {:send, :world, {:chat_notice, %ChatNotice{}}}
  end

  test "a dead player's posture requests only refresh the death despawn" do
    observer = register(player(2, :idle))

    dead = %{
      player(1, :dead)
      | pending_map_load: nil,
        visible_players: MapSet.new([observer.character_id])
    }

    dead = put_in(dead.stats.progression.learned_skills, %{1 => 3})
    reason = DespawnReason.died()

    for blocks <- [0x040, 0], action <- [3, 2] do
      state = %SessionState{game_state: %{dead | action_blocks: blocks}, connection_pid: self()}

      assert {:noreply, ^state} =
               PacketHandler.handle_message(%ActionRequest{action: action}, state)

      refute_received {:"$gen_cast", {:send_packet, %DamageDealt{}}}
      assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: 1, reason: ^reason}}}
      refute_received {:send, :world, {:chat_notice, %ChatNotice{}}}
    end
  end

  defp player(id, action_state),
    do: %{PlayerState.new(character(id)) | action_state: action_state}

  defp register(player) do
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end

  defp character(id) do
    %Character{
      id: id,
      account_id: id,
      name: "Sitter #{id}",
      last_map: "prontera",
      last_x: 100,
      last_y: 100,
      class: 0,
      base_level: 1,
      job_level: 10,
      sex: "M",
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1
    }
  end
end
