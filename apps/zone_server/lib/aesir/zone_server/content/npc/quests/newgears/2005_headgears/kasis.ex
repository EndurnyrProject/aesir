defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Kasis do
  @moduledoc """
  Kasis, the Juno baker who can no longer send lunch to his friends at the Einbroch Factory.

  ## Behavior

  - Without the supplies, he explains that his supplier's contract expired and asks for 50 Milk,
    50 Cheese, 50 Pieces of Cake and 50 Old Frying Pans.
  - With all of them, he trades them for a Crunch Toast, whether the player offers them at once or
    only after first claiming not to know about the request.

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
        map: "yuno",
        x: 222,
        y: 116,
        dir: 3,
        sprite: 851,
        name: "Kasis",
        scope: :shared,
        unique_name: "Kasis#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if carrying_lunch_supplies?(ctx),
      do: recognize_supplies(ctx),
      else: lament_empty_bakery(ctx)
  end

  defp carrying_lunch_supplies?(ctx) do
    count_item(ctx, 519) >= 50 and count_item(ctx, 7031) >= 50 and count_item(ctx, 548) >= 50 and
      count_item(ctx, 539) >= 50
  end

  defp recognize_supplies(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kasis]")
      |> mes("Milk, Cheese,")
      |> mes("Old Frying Pans,")
      |> mes("Pieces of Cake...")
      |> mes("Th-that's everything")
      |> mes("I need to make lunch for")
      |> mes("my friends in the Factory!")
      |> next()
      |> select(["Well, I did promise to help you.", "What are you talking about?"])

    case choice do
      1 -> trade_supplies_for_toast(ctx)
      2 -> eye_supplies(ctx)
      _ -> ctx
    end
  end

  defp eye_supplies(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kasis]")
      |> mes("Oh...")
      |> mes("Oh, I'm so sorry.")
      |> mes("I must have confused")
      |> mes("you with someone else.")
      |> next()
      |> mes("[Kasis]")
      |> mes("You see, I've been asking")
      |> mes("adventurers that have been")
      |> mes("passing through to provide")
      |> mes("me with food supplies so that")
      |> mes("I can make lunch for my friends")
      |> mes("that are working in Einbroch.")
      |> next()
      |> mes("[Kasis]")
      |> mes("Yes...")
      |> mes("So...")
      |> mes("Sorry...")
      |> mes("To... Bother you.")
      |> next()
      |> mes("^3355FFAs if entranced,")
      |> mes("Kasis continues to")
      |> mes("stare at the Milk, Cheese")
      |> mes("Old Frying Pans and Pieces")
      |> mes("of Cake that you are carrying.^000000")
      |> next()
      |> select(["You can have these if you want.", "Um, why are you staring?"])

    case choice do
      1 -> accept_supplies(ctx)
      2 -> admire_supplies(ctx)
      _ -> ctx
    end
  end

  defp accept_supplies(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("Really? Is it alright")
    |> mes("with you for me to have")
    |> mes("all of this Milk, Cheese,")
    |> mes("Pieces of Cake and these")
    |> mes("Old Frying Pans? Oh, bless")
    |> mes("your kind heart, adventurer~")
    |> next()
    |> trade_supplies_for_toast()
  end

  defp trade_supplies_for_toast(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("Finally, I can treat my")
    |> mes("buddies to a wonderful")
    |> mes("feast! They'll be so pleased!")
    |> mes("Oh, I'd really like to repay you")
    |> mes("somehow, but I'm not sure")
    |> mes("what I could possibly give...")
    |> next()
    |> mes("[Kasis]")
    |> mes("Of course! Why don't")
    |> mes("you treat yourself to")
    |> mes("my specialty, Kasis's")
    |> mes("Crunch Toast? It looks")
    |> mes("simple, but it actually")
    |> mes("requires great skill to make.")
    |> next()
    |> mes("[Kasis]")
    |> mes("Here you are!")
    |> mes("Please enjoy this and always")
    |> mes("remember that breakfast is the")
    |> mes("most important meal of the day!")
    |> mes("Now, I better prepare those")
    |> mes("lunches. Goodbye, my friend~")
    |> delitem(519, 50)
    |> delitem(7031, 50)
    |> delitem(548, 50)
    |> delitem(539, 50)
    |> give_item(5107, 1)
    |> close()
  end

  defp admire_supplies(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("Oh, let me apologize")
    |> mes("again. But I can't help")
    |> mes("but admire the quality of")
    |> mes("your goods. Er, you know,")
    |> mes("the food you're carrying. I'm")
    |> mes("a chef by trade, after all.")
    |> close()
  end

  defp lament_empty_bakery(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kasis]")
      |> mes("I'm sorry, but we're closed")
      |> mes("right now. Unfortunately, we")
      |> mes("don't have any more bread")
      |> mes("in stock. ^333333*Siiiiiiiiigh...*^000000")
      |> next()
      |> select(["Is something wrong?", "End Conversation."])

    case choice do
      1 -> explain_expired_contract(ctx)
      2 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp explain_expired_contract(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kasis]")
      |> mes("Well, my current contract")
      |> mes("with the company that's been")
      |> mes("providing me with ingredients")
      |> mes("has expired. Of course, it's")
      |> mes("bad enough that I don't have")
      |> mes("the food to run this business.")
      |> next()
      |> mes("[Kasis]")
      |> mes("But I also feel like I'm")
      |> mes("letting my friends down.")
      |> mes("You see, I've been sending")
      |> mes("them lunch every day since")
      |> mes("they've been working in the")
      |> mes("Factory over in Einbroch.")
      |> next()
      |> mes("[Kasis]")
      |> mes("I'm unable to make")
      |> mes("lunch for them at the")
      |> mes("moment, but I really want to")
      |> mes("help my buddies, especially")
      |> mes("since their financial situation")
      |> mes("seems pretty bad right now.")
      |> next()
      |> select(["Do you want me to help you?", "I'm so sorry to hear that."])

    case choice do
      1 -> request_supplies(ctx)
      2 -> hope_for_supplier(ctx)
      _ -> ctx
    end
  end

  defp request_supplies(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("Sure, I'm willing to accept")
    |> mes("help from wherever I can find")
    |> mes("it. If you would, I'd like you to bring me some food supplies")
    |> mes("that I can use to make lunches")
    |> mes("for my friends at the Factory.")
    |> next()
    |> mes("[Kasis]")
    |> mes("Would you")
    |> mes("please get me")
    |> mes("^4D4DFF50 Milk^000000,")
    |> mes("^4D4DFF50 Cheese^000000,")
    |> mes("^4D4DFF50 Pieces of Cake^000000 and")
    |> mes("^4D4DFF50 Old Frying Pans^000000?")
    |> next()
    |> mes("[Kasis]")
    |> mes("I'd really appreciate")
    |> mes("your help. My friends seem")
    |> mes("so depressed to be working")
    |> mes("in the Factory and I want to")
    |> mes("do all I can to cheer them up.")
    |> mes("Thanks for your kind offer~")
    |> close()
  end

  defp hope_for_supplier(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("I'm trying to renew")
    |> mes("my contract with the")
    |> mes("company that's been")
    |> mes("providing me with food")
    |> mes("supplies, but it hasn't")
    |> mes("been working out so far...")
    |> next()
    |> mes("[Kasis]")
    |> mes("I don't know what's")
    |> mes("happening, but hopefully")
    |> mes("I can find a new supplier")
    |> mes("soon. There are my friends")
    |> mes("to worry about, as well as")
    |> mes("the sake of my business.")
    |> close()
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Kasis]")
    |> mes("Anyway, please come")
    |> mes("again. Hopefully, we'll")
    |> mes("have some good bread")
    |> mes("in stock next time, okay?")
    |> close()
  end
end
