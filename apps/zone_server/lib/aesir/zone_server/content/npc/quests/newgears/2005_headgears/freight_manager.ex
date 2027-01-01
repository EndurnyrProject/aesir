defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.FreightManager do
  @moduledoc """
  Kirishu, the hungry freight manager at the Einbroch Airport and a friend of the baker Kasis.

  ## Behavior

  - Thanks players who carry or wear a Crunch Toast for helping Kasis.
  - Asks players heading to Juno to check on Kasis.
  - Tells visitors about the airport and Einbroch, and poses for a picture on request.

  ## Credits

  - Original from rAthena, authors and Contributors
    - MasterOfMuppets
    - ultramage
    - L0ne_W0lf
    - Xantara
    - Muad_Dib
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "airport",
        x: 148,
        y: 41,
        dir: 3,
        sprite: 852,
        name: "Freight Manager",
        scope: :shared,
        unique_name: "Freight Manager#toast"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("[Kirishu]")
      |> mes("Oh man...")
      |> mes("It's almost lunchtime,")
      |> mes("but he hasn't come by")
      |> mes("yet. Where could h--Oh!")
      |> mes("Hello, welcome to Einbroch~")
      |> next()

    if is_equipped(ctx, 5107) == 1 or count_item(ctx, 5107) > 0,
      do: thank_for_helping_kasis(ctx),
      else: offer_assistance(ctx)
  end

  defp thank_for_helping_kasis(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("Wait a sec, that")
    |> mes("Crunch Toast! You must")
    |> mes("be the guy who helped out")
    |> mes("my buddy, Kasis. I owe you")
    |> mes("my gratitude since without your help, I wouldn't eat lunch!")
    |> next()
    |> mes("[Kirishu]")
    |> mes("It sounds like Kasis")
    |> mes("has been having business")
    |> mes("troubles lately, but I'm sure")
    |> mes("he'll weather it out. I just don't know what's taking him so long")
    |> mes("to get here. I'm sooo hungry!")
    |> close()
  end

  defp offer_assistance(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kirishu]")
      |> mes("By any chance, are you")
      |> mes("heading to Juno? I have")
      |> mes("a favor to ask if you're")
      |> mes("going there. Or did you")
      |> mes("need help finding your")
      |> mes("way around this city?")
      |> next()
      |> select(["Sure, I'm heading to Juno.", "I need help finding my way around!", "Cancel."])

    case choice do
      1 -> ask_to_visit_kasis(ctx)
      2 -> give_directions(ctx)
      3 -> wish_good_travels(ctx)
      _ -> ctx
    end
  end

  defp ask_to_visit_kasis(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("Well, if you're going to")
    |> mes("Juno and you're not busy,")
    |> mes("would you visit a pastry")
    |> mes("chef named Kasis for me?")
    |> mes("He's an old friend and I'm")
    |> mes("a little worried about him.")
    |> next()
    |> mes("[Kirishu]")
    |> mes("Usually, he sends us")
    |> mes("lunches around this time")
    |> mes("without fail, but since lunch")
    |> mes("hasn't arrived yet, I can't help but wonder, ''What happened?''")
    |> next()
    |> mes("[Kirishu]")
    |> mes("Of course, I'd be lying if")
    |> mes("I said my hunger didn't factor")
    |> mes("into my concern for his welfare. Anyway, if you have the time,")
    |> mes("you can find Kasis in Juno's")
    |> mes("Bakery. Thanks, adventurer.")
    |> close()
  end

  defp give_directions(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kirishu]")
      |> mes("First of all, if you")
      |> mes("go just outside of the")
      |> mes("Airport, you can find")
      |> mes("Guides that can tell you")
      |> mes("about all the important")
      |> mes("places of interest in Einbroch.")
      |> next()
      |> mes("[Kirishu]")
      |> mes("Now, if you want to take")
      |> mes("a rest before or after a")
      |> mes("flight on one of the Airships,")
      |> mes("you can use the passenger")
      |> mes("lounge on the second floor.")
      |> mes("It's a good tip to know~")
      |> next()
      |> mes("[Kirishu]")
      |> mes("Did you have any")
      |> mes("other questions to ask")
      |> mes("me while you're here?")
      |> next()
      |> select(["Can I take a picture with you?", "About Einbroch", "No, thanks."])

    case choice do
      1 -> pose_for_picture(ctx)
      2 -> describe_einbroch(ctx)
      3 -> wish_pleasant_stay(ctx)
      _ -> ctx
    end
  end

  defp pose_for_picture(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("Pardon me?")
    |> mes("I don't hear that")
    |> mes("request often, but")
    |> mes("I suppose it couldn't")
    |> mes("do any harm to pose")
    |> mes("for just one picture.")
    |> next()
    |> cutin("ein_soldier.bmp", 1)
    |> mes("[Kirishu]")
    |> mes("Cheese~")
    |> close2()
    |> cutin("", 255)
  end

  defp describe_einbroch(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("You know, it's hard to")
    |> mes("believe that Einbroch has")
    |> mes("become a major industrial")
    |> mes("so quickly. I guess it's the")
    |> mes("result of the demand for the")
    |> mes("ores mined over in Einbech.")
    |> next()
    |> mes("[Kirishu]")
    |> mes("Although Einbech and Einbroch")
    |> mes("can't survive without each other, Einbech is in a pretty sorry state")
    |> mes("compared to Einbroch. If you've")
    |> mes("ever been there, you know what")
    |> mes("I mean. It's almost tragic.")
    |> next()
    |> mes("[Kirishu]")
    |> mes("Most of the prosperity of")
    |> mes("this city is attributed to the")
    |> mes("productivity of the factories.")
    |> mes("But along with great wealth,")
    |> mes("these factories have also")
    |> mes("brought pollution problems.")
    |> next()
    |> mes("[Kirishu]")
    |> mes("If you hear the")
    |> mes("Smog Alert, you should")
    |> mes("run to safety as quickly")
    |> mes("as you can! It's dangerous")
    |> mes("to be out in the open when")
    |> mes("the pollution levels are high!")
    |> close()
  end

  defp wish_pleasant_stay(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("Well then, I hope")
    |> mes("that you enjoy your")
    |> mes("travels here in Einbroch.")
    |> close()
  end

  defp wish_good_travels(ctx) do
    ctx
    |> mes("[Kirishu]")
    |> mes("Have a good time in")
    |> mes("Einbroch, adventurer.")
    |> mes("I hope you enjoy your")
    |> mes("travels here in the")
    |> mes("Schwarzwald Republic.")
    |> close()
  end
end
