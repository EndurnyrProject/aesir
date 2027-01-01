defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.HelperVicious do
  @moduledoc """
  Vicious explains the level 70 solo Arena stage.

  ## Behavior

  - Describes the level 70–89 entry range, 1,000 zeny fee, and waiting queue.
  - Explains the seven-minute battle limit and the one-minute window to collect points.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 53,
        y: 49,
        dir: 5,
        sprite: 730,
        name: "Helper Vicious",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Vicious]")
    |> mes("Hey there.")
    |> mes("My name is Vicious, I am a helper of Lv 70 arena stage.")
    |> mes(
      "(...I have no clue how the hell I put myself into this crappy work...mumble mumble...grumble grumble..)"
    )
    |> next()
    |> mes("[Vicious]")
    |> mes("This ^3131FFLv 70 arena stage^000000")
    |> mes("is accessable to characters from ^FF0000level 70^000000 to ^FF0000level 89^000000.")
    |> next()
    |> mes("[Vicious]")
    |> mes(
      "This level limitation is to prevent high level characters abusing low level arena stages. I hope you will understand."
    )
    |> mes("Also we accept an entrance fee, 1,000 zeny.")
    |> next()
    |> mes("[Vicious]")
    |> mes("Let me introduce you about the play rules of arena.")
    |> next()
    |> mes("[Vicious]")
    |> mes("^3131FFWait in a chat room for your turn coming.^000000")
    |> mes("When it's your turn, you will be automatically warped to an arena map.")
    |> next()
    |> mes("[Vicious]")
    |> mes("As immediately as you enter, a timer to check your play time will be activated.")
    |> mes("Please follow what ^3131FFCadilac^000000 guides you. ")
    |> next()
    |> mes("[Vicious]")
    |> mes("You have a ^3131FF7 minutes^000000 battle time.")
    |> next()
    |> mes("[Vicious]")
    |> mes(
      "After you clear every room including a boss room, you will be warped again to an ^3131FFending waiting room^000000."
    )
    |> mes(
      "You can only allow to stay in the waiting room for ^3131FF1 minute^000000, please hurry up to receive the arena points and leave."
    )
    |> next()
    |> mes("[Vicious]")
    |> mes(
      "If you stay over 1 minute inside the ending waiting room, you will be forced outside and will not receive any arena points. Remember that."
    )
    |> next()
    |> mes("[Vicious]")
    |> mes("Okay, take care now.")
    |> close()
  end
end
