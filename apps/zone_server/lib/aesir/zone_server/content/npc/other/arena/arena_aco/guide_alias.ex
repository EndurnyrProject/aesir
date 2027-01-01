defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.GuideAlias do
  @moduledoc """
  Alias explains the Acolyte Class courses of the Izlude Arena.

  ## Behavior

  - Describes the Acolyte and Priest modes, the waiting room and the 1,000 zeny fee.
  - Explains the eight-minute limit and the one-minute window to collect Arena Points.
  - Notes that only Red Plants and Permeters give items and experience.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "arena_room",
        x: 140,
        y: 136,
        dir: 3,
        sprite: 729,
        name: "Guide Alias",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Alias]")
    |> mes("Hello there, I'm here")
    |> mes("to inform you about")
    |> mes("the Izlude Arena's")
    |> mes("Acolyte Class Mode.")
    |> mes("My name is Alias,")
    |> mes("your Arena Guide.")
    |> next()
    |> mes("[Alias]")
    |> mes("Now, there are two modes")
    |> mes("under Acolyte Class Mode.")
    |> mes("These are ^3131FFAcolyte Mode^000000 and")
    |> mes("^3131FFPriest Mode^000000. For both modes,")
    |> mes("you will need to wait inside the ^3131FFAcolyte Class Waiting Room^000000.")
    |> next()
    |> mes("[Alias]")
    |> mes("Once it's your turn,")
    |> mes("you'll be sent out of the")
    |> mes("waiting room and guided to")
    |> mes("the arena grounds. Oh, and")
    |> mes("the entrance fee is 1,000 zeny.")
    |> next()
    |> mes("[Alias]")
    |> mes("It'll be handy to know")
    |> mes("that the Red Plants and")
    |> mes("Permeters in the Acolyte")
    |> mes("Class Mode will drop items")
    |> mes("and give experience. Other")
    |> mes("monsters, however, won't.")
    |> next()
    |> mes("[Alias]")
    |> mes("Once you've been guided")
    |> mes("to the actual arena grounds,")
    |> mes("listen to ^3131FFTrocco^000000 for the mission objectives that you will have to")
    |> mes("complete within the time limit")
    |> mes("of ^3131FF8 minutes^000000. Don't forget~")
    |> next()
    |> mes("[Alias]")
    |> mes("Upon completing the")
    |> mes("entire stage, you will be")
    |> mes("warped to the ^3131DDFinale Waiting")
    |> mes("Room^000000 where you'll be rewarded")
    |> mes("with Arena Points. But you must get your points within 1 minute.")
    |> next()
    |> mes("[Alias]")
    |> mes("Once you're automatically")
    |> mes("sent outside of the Finale")
    |> mes("Waiting Room, you won't have")
    |> mes("the chance to get your Arena")
    |> mes("Points if you didn't get them")
    |> mes("there, so be careful~")
    |> next()
    |> mes("[Alias]")
    |> mes("Well, I hope you enjoy")
    |> mes("the Acolyte Mode Arena!")
    |> mes("Good luck and good fighting!")
    |> close()
  end
end
