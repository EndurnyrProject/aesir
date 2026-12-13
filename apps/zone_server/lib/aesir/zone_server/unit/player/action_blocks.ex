defmodule Aesir.ZoneServer.Unit.Player.ActionBlocks do
  @moduledoc """
  Updates and reads the player's session-only, 16-bit action block mask.

  Attack immunity is stored separately so combat and scripts share the same flag.
  """

  import Bitwise

  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @type action ::
          :move
          | :attack
          | :skill
          | :use_item
          | :chat
          | :sit_stand
          | :commands
          | :npc_click
          | :emotion
          | :equip

  @bits %{
    move: 0x001,
    attack: 0x002,
    skill: 0x004,
    use_item: 0x008,
    chat: 0x010,
    sit_stand: 0x040,
    commands: 0x080,
    npc_click: 0x100,
    emotion: 0x200,
    equip: 0x400
  }
  @immune 0x020

  @doc "Returns whether the requested action is blocked."
  @spec blocked?(PlayerState.t(), action()) :: boolean()
  def blocked?(%PlayerState{action_blocks: blocks}, action),
    do: (blocks &&& Map.fetch!(@bits, action)) != 0

  @doc "Sets or clears the selected bits without changing unselected actions."
  @spec set(PlayerState.t(), integer(), boolean()) :: PlayerState.t()
  def set(%PlayerState{action_blocks: blocks} = player, mask, on?) do
    blocks =
      if on?, do: blocks ||| (mask &&& Bitwise.bnot(@immune)), else: blocks &&& Bitwise.bnot(mask)

    immune? = if (mask &&& @immune) != 0, do: on?, else: player.attack_immune
    %{player | action_blocks: blocks &&& 0xFFFF, attack_immune: immune?}
  end

  @doc "Returns the combined action block mask, including attack immunity."
  @spec mask(PlayerState.t()) :: integer()
  def mask(%PlayerState{action_blocks: blocks, attack_immune: immune?}),
    do: if(immune?, do: blocks ||| @immune, else: blocks)
end
