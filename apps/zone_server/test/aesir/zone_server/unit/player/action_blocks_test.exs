defmodule Aesir.ZoneServer.Unit.Player.ActionBlocksTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory
  import Bitwise

  alias Aesir.ZoneServer.Unit.Player.ActionBlocks

  test "sets and clears only the actions selected by the mask" do
    selected = [:move, :skill, :use_item, :commands, :npc_click, :equip]
    unselected = [:attack, :chat, :sit_stand, :emotion]
    player = build(:player_state)

    blocked = ActionBlocks.set(player, 0x58D, true)
    remaining = ActionBlocks.set(blocked, bxor(0x58D, 0x001), false)

    assert Enum.all?(selected, &ActionBlocks.blocked?(blocked, &1))
    refute Enum.any?(unselected, &ActionBlocks.blocked?(blocked, &1))
    assert Enum.filter(selected ++ unselected, &ActionBlocks.blocked?(remaining, &1)) == [:move]
  end

  test "includes immunity in the combined mask but stores it separately" do
    enabled = ActionBlocks.set(build(:player_state), 0x7FF, true)
    cleared = ActionBlocks.set(enabled, 0x020, false)

    assert enabled.attack_immune
    assert enabled.action_blocks == (0x7FF &&& Bitwise.bnot(0x020))
    assert ActionBlocks.mask(enabled) == 0x7FF
    refute cleared.attack_immune
    assert cleared.action_blocks == enabled.action_blocks
    assert ActionBlocks.mask(cleared) == 0x7DF
  end

  test "clearing the NPC interaction blocks preserves the other blocks and immunity" do
    player = ActionBlocks.set(build(:player_state), 0x7FF, true)
    remaining = ActionBlocks.set(player, 0x58D, false)

    assert ActionBlocks.mask(remaining) == 0x272
    assert remaining.attack_immune

    assert Enum.all?(
             [:attack, :chat, :sit_stand, :emotion],
             &ActionBlocks.blocked?(remaining, &1)
           )
  end

  test "discards mask bits above the 16-bit session field" do
    player = ActionBlocks.set(build(:player_state), 0x1_0001, true)

    assert ActionBlocks.blocked?(player, :move)
    assert player.action_blocks <= 0xFFFF
  end
end
