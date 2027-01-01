defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.HelperLunic do
  @moduledoc """
  Lunic explains how to enter and clear the Party Arena stage.

  ## Behavior

  - Describes entry at levels 10–160 in Renewal or 10–99 in pre-Renewal, the
    1,000 zeny fee, and how the queue admits five players in chat-room order.
  - Explains the staging room, ten-minute battle limit, and one-minute window
    to collect points after clearing the stage.
  - Explains when the party leader can record the party name for a new top time.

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
        x: 158,
        y: 93,
        dir: 5,
        sprite: 828,
        name: "Helper Lunic",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("[Lunic]")
      |> mes("Welcome to party arena stage.")
      |> mes("I hope you will listen carefully to my introduction")
      |> mes("since this party arena stage is a little bit different from player mode stages.")
      |> next()
      |> mes("[Lunic]")
      |> mes("^3131FFParty Arena Stage^000000")

    max_level = if Rathena.truthy?(checkre(ctx, 0)), do: "160", else: "99"

    ctx
    |> mes(
      "is accessible to players from ^FF0000level 10^000000 to ^FF0000level #{max_level}^000000."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "Also, arena will be not be started until all of 5 party members enter the room. We accept an entrance fee 1,000 zeny."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes("Let me introduce you about the play rules of arena.")
    |> next()
    |> mes("[Lunic]")
    |> mes("^3131FFGroup a party with your friends and wait in a chat room^000000.")
    |> mes(
      "You must form a party beforehand. If you didn't do, you could still play but you would have a lot of inconvenience."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "Also please remember 5 players automatically warped to the arena room will be in order of ^FF0000entering a chat room^000000 not in order of ^FF0000party^000000. Please remember that."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes("And please form a party with ^3131FF5 players^000000 before you enter a chat room.")
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "When it becomes your turn, you will be warped into a small map where a warp and a help NPC are located."
    )
    |> mes(
      "In case you enter with members of a different party, use the warp to escape the map. Then you will return to the waiting room."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "In case you enter with your party members, please proceed speaking with the help NPC in the small map."
    )
    |> mes("The help NPC is only accessible to talk ^FF0000 1 player ^000000at a time.")
    |> next()
    |> mes("[Lunic]")
    |> mes("The NPC will guide you and your party members to the actual arena room.")
    |> mes(
      "However, if anyone in the party ^3131FFdoes not have enough money to pay the entrance fee, he will be warped outside^000000."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes("Also be aware that you can only stay inside the map for ^FF0000 1 minute^000000.")
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "As immediately as you enter the arena map, a timer which calculates your battle time will be activated."
    )
    |> mes("Please follow what ^3131FFSlipslowrun^000000 guides you. ")
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "You will have ^3131FF10 minutes^000000 to clear the stage however it is not that easy to do. And you're advised to use the time wisely."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "After you clear every room including a boss room, you will be warped again to an ^3131FFending waiting room^000000."
    )
    |> mes(
      "You can only allow to stay in the waiting room for ^3131FF1 minute^000000, please hurry up to receive the arena points and leave."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "If you stay over 1 minute inside the ending waiting room, you will be forced outside and will not receive any arena points. Please remember that."
    )
    |> next()
    |> mes("[Lunic]")
    |> mes("Besides, if a party make a new record on time to clear the map,")
    |> mes("^3131FFthe party master^000000 can record ^3131FFthe party name^000000.")
    |> next()
    |> mes("[Lunic]")
    |> mes(
      "In this case, if a party has more than one master or none, it is impossible to write ^FF0000the top party record^000000."
    )
    |> mes("Therefore, it is strongly suggested to form one party before entering the arena map.")
    |> next()
    |> mes("[Lunic]")
    |> mes("Thank you for listening and")
    |> mes("I hope you will have a good time.")
    |> close()
  end
end
