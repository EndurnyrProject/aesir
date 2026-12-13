defmodule Aesir.ZoneServer.Integration.PlayerActionBlocksIntegrationTest do
  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Net.MoveRequest
  alias Aesir.Net.NpcDialog
  alias Aesir.Net.NpcInteract
  alias Aesir.Net.NpcTalk
  alias Aesir.Net.SelfMove
  alias Aesir.Net.SystemNotice
  alias Aesir.TestProbe
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry

  @probe :player_action_blocks_integration_probe

  defmodule BlockingNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 149, y: 150, sprite: 58, name: "Blocker"}]

    alias Aesir.ZoneServer.Unit.Player.PlayerSession

    @pcblock_npc 0x58D

    @impl true
    def on_talk(ctx) do
      ctx = setpcblock(ctx, @pcblock_npc, 1)
      mask = getpcblock(ctx)

      # Free the dialog slot so only the action block can refuse the second click.
      :ok = PlayerSession.detach_script(ctx.session_pid, self())
      send(:player_action_blocks_integration_probe, {:block_set, self(), mask})

      receive do
        :clear_block -> ctx |> sleep2(1) |> setpcblock(@pcblock_npc, 0)
      end
    end
  end

  defmodule BellNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 152, y: 150, sprite: 58, name: "Bell"}]

    @impl true
    def on_talk(ctx), do: ctx |> mes("Ding.") |> close()
  end

  test "a script's action block refuses walking and NPC clicks until cleared" do
    TestProbe.register!(@probe)
    on_exit(fn -> :persistent_term.erase(NpcRegistry) end)
    NpcRegistry.reload([BlockingNpc, BellNpc])

    player = start_player_session(map_name: "prontera", position: {150, 150})
    on_exit(fn -> end_player_session(player) end)
    flush_packets()

    blocker = gid_at(149)
    bell = gid_at(152)
    walk = %MoveRequest{dest_x: 151, dest_y: 150}
    talk = %NpcTalk{npc_id: bell}

    simulate_incoming_message(player.pid, %NpcTalk{npc_id: blocker})
    assert_receive {:block_set, script, 1421}, 1_000
    assert PlayerSession.get_state(player.pid).interaction_lock == nil

    simulate_incoming_message(player.pid, walk)
    assert %{x: 150, y: 150, movement_state: :standing} = get_player_state(player.pid)
    refute_receive {:packet_sent, _, _}, 100

    simulate_incoming_message(player.pid, talk)
    assert %SystemNotice{id: :SYSTEM_NOTICE_ID_BUSY} = assert_packet_sent(SystemNotice)
    refute_packet_sent(NpcDialog)

    script_ref = Process.monitor(script)
    send(script, :clear_block)
    assert_receive {:DOWN, ^script_ref, :process, ^script, :normal}, 1_000
    assert_eventually(fn -> PlayerSession.get_state(player.pid).interaction_lock == nil end)

    simulate_incoming_message(player.pid, walk)
    assert %SelfMove{dst_x: 151, dst_y: 150} = assert_packet_sent(SelfMove)
    assert_eventually(fn -> match?(%{x: 151, y: 150}, get_player_state(player.pid)) end)

    simulate_incoming_message(player.pid, talk)

    assert %NpcDialog{npc_id: ^bell, text: "Ding.", expect: :CLOSE} =
             assert_packet_sent(NpcDialog)

    simulate_incoming_message(player.pid, %NpcInteract{npc_id: bell, response: {:close, true}})
  end

  defp gid_at(x) do
    {:ok, {_module, placement}} = NpcRegistry.module_at("prontera", x, 150)
    NpcRegistry.entity_id(placement)
  end
end
