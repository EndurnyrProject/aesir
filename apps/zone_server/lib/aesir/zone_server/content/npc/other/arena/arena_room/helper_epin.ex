defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.HelperEpin do
  @moduledoc """
  Epin explains the level 80 solo Arena stage.

  ## Behavior

  - Describes entry at levels 80–160 in Renewal or 80–99 in pre-Renewal, the
    1,000 zeny fee, and the waiting queue.
  - Explains the eight-minute battle limit and the one-minute window to collect points.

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
        x: 147,
        y: 49,
        dir: 3,
        sprite: 727,
        name: "Helper Epin",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("[Epin]")
      |> mes("Good day,")
      |> mes("I am a helper of Lv 80 arena stage and my name is Epin.")
      |> mes("I like reading and I am 19 years old...huh...? Don't you want to hear about me...?")
      |> next()
      |> emotion(:cry)
      |> mes("[Epin]")
      |> mes("Okay...")
      |> next()
      |> mes("[Epin]")
      |> mes("This ^3131FFLv 80 arena stage^000000")

    max_level = if Rathena.truthy?(checkre(ctx, 0)), do: "160", else: "99"

    ctx
    |> mes(
      "is accessable to characters from ^FF0000level 80^000000 to ^FF0000level #{max_level}^000000."
    )
    |> next()
    |> mes("[Epin]")
    |> mes(
      "This level limitation is to prevent high level characters abusing low level arena stages. I hope you will understand."
    )
    |> mes("Also we accept an entrance fee, 1,000 zeny.")
    |> next()
    |> mes("[Epin]")
    |> mes("Let me introduce you about the play rules of arena.")
    |> next()
    |> mes("[Epin]")
    |> mes("^3131FFWait in a chat room for your turn coming.^000000")
    |> mes("When it's your turn, you will be automatically warped to an arena map.")
    |> next()
    |> mes("[Epin]")
    |> mes("As immediately as you enter, a timer to check your play time will be activated.")
    |> mes("Please follow what ^3131FFActus^000000 guides you. ")
    |> next()
    |> mes("[Epin]")
    |> mes("You have a ^3131FF8 minutes^000000 battle time.")
    |> next()
    |> mes("[Epin]")
    |> mes(
      "After you clear every room including a boss room, you will be warped again to an ^3131FFending waiting room^000000."
    )
    |> mes(
      "You can only allow to stay in the waiting room for ^3131FF1 minute^000000, please hurry up to receive the arena points and leave."
    )
    |> next()
    |> mes("[Epin]")
    |> mes(
      "If you stay over 1 minute inside the ending waiting room, you will be forced outside and will not receive any arena points. Please remember that."
    )
    |> next()
    |> mes("[Epin]")
    |> mes("I hope you will have a good time.")
    |> close()
  end
end
