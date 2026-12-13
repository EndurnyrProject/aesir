defmodule Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandlerPcBlockTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.ChatNotice
  alias Aesir.ZoneServer.Unit.Player.ActionBlocks
  alias Aesir.ZoneServer.Unit.Player.Handlers.ScriptEffectHandler
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  test "publishes the new block mask without changing registered combat flags" do
    state = build(:session_state)
    char_id = state.game_state.character_id
    sentinel = MapSet.new([:pvp])
    :ok = UnitRegistry.register_player(state.game_state, self())
    :ok = UnitRegistry.put_combat_flags(char_id, self(), sentinel)

    assert {:reply, {:ok, player}, %{game_state: player}} =
             ScriptEffectHandler.handle_script_apply({:set_pc_block, 0x58D, true}, state)

    assert ActionBlocks.mask(player) == 0x58D
    assert {:ok, {_module, ^player, _pid}} = UnitRegistry.get_unit(:player, char_id)
    assert UnitRegistry.combat_flags(char_id) == sentinel
    refute_received {:send, _, {_, %ChatNotice{}}}
  end

  test "a script stands a seated player with a posture block without sending a notice" do
    player = build(:player_state, action_state: :sitting, action_blocks: 0x040)
    state = build(:session_state, game_state: player, connection_pid: self())
    :ok = UnitRegistry.register_player(player, self())

    assert {:reply, {:ok, stood}, %{game_state: stood}} =
             ScriptEffectHandler.handle_script_apply({:stand}, state)

    assert stood.action_state == :idle
    assert ActionBlocks.blocked?(stood, :sit_stand)
    refute_received {:send, :world, {:chat_notice, %ChatNotice{}}}
  end

  test "publishes and removes immunity without clearing the combat bans" do
    bans = MapSet.new([:pvm])
    player = build(:player_state, combat_bans: bans)
    state = build(:session_state, game_state: player)
    char_id = player.character_id
    :ok = UnitRegistry.register_player(player, self())

    assert {:reply, {:ok, %{attack_immune: true}}, enabled} =
             ScriptEffectHandler.handle_script_apply({:set_pc_block, 0x7FF, true}, state)

    assert UnitRegistry.combat_flags(char_id) == MapSet.put(bans, :immune)

    assert {:reply, {:ok, %{attack_immune: false}}, _state} =
             ScriptEffectHandler.handle_script_apply({:set_pc_block, 0x7FF, false}, enabled)

    assert UnitRegistry.combat_flags(char_id) == bans
    refute_received {:send, _, {_, %ChatNotice{}}}
  end
end
