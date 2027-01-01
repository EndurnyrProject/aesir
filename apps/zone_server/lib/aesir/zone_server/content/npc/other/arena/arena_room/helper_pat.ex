defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.HelperPat do
  @moduledoc """
  Pat explains the level 50 solo Arena stage.

  ## Behavior

  - Describes the level 50–69 entry range, 1,000 zeny fee, and waiting queue.
  - Explains the five-minute battle limit and the one-minute window to collect points.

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
      %{map: "arena_room", x: 68, y: 135, dir: 3, sprite: 726, name: "Helper Pat", scope: :shared}
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Pat]")
    |> mes("Welcome, welcome.")
    |> mes("I am a helper of the Lv 50 arena stage.")
    |> next()
    |> mes("[Pat]")
    |> mes("This ^3131FFLv 50 arena stage^000000")
    |> mes("is accessable to characters from ^FF0000level 50^000000 to ^FF0000level 69^000000.")
    |> next()
    |> mes("[Pat]")
    |> mes(
      "This level limitation is to prevent high level characters abusing low level arena stages. I hope you will understand."
    )
    |> mes("Also we accept an entrance fee, 1,000 zeny.")
    |> next()
    |> mes("[Pat]")
    |> mes("Let me introduce you about the play rules of arena.")
    |> next()
    |> mes("[Pat]")
    |> mes("^3131FFWait in a chat room for your turn coming.^000000")
    |> mes("When it's your turn, you will be automatically warped to an arena map.")
    |> next()
    |> mes("[Pat]")
    |> mes("As immediately as you enter, a timer to check your play time will be activated.")
    |> mes("Please follow what ^3131FFHeel and Toe^000000 guides you. ")
    |> next()
    |> mes("[Pat]")
    |> mes("You have a ^3131FF5 minutes^000000 battle time.")
    |> next()
    |> mes("[Pat]")
    |> mes(
      "After you clear every room including a boss room, you will be warped again to an ^3131FFending waiting room^000000."
    )
    |> mes(
      "You can only allow to stay in the waiting room for ^3131FF1 minute^000000, please hurry up to receive the arena points and leave."
    )
    |> next()
    |> mes("[Pat]")
    |> mes(
      "If you stay over 1 minute inside the ending waiting room, you will be forced outside and will not receive any arena points. Please remember that."
    )
    |> next()
    |> mes("[Pat]")
    |> mes("I hope you will have a good time.")
    |> close()
  end
end
