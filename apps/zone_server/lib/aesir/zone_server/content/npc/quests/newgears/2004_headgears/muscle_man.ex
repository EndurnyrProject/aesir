defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.MuscleMan do
  @moduledoc """
  Muscle Man researches artificial limbs and pays for Alarm parts with an Alarm Mask.

  ## Behavior

  - Strikes a pose on every conversation: he changes his look and four companions appear around
    him. The pose ends four seconds later.
  - Trades 3,000 Clock Hands and a Mr. Scream for an Alarm Mask.
  - Otherwise tells his story and lists the materials.
  - Turns away players who cannot carry another item, without posing.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alde_alche",
        x: 88,
        y: 180,
        dir: 0,
        sprite: 748,
        name: "Muscle Man",
        scope: :shared,
        unique_name: "Muscle Man#Alarm Mask"
      }
    ]

  @companions [
    " #Alarm Mask Man1",
    " #Alarm Mask Man2",
    " #Alarm Mask Man3",
    " #Alarm Mask Man4"
  ]

  @impl true
  def on_event("OnTimer4000", ctx) do
    ctx
    |> specialeffect(:flasher)
    |> set_npc_display(npc: "Muscle Man#Alarm Mask", sprite: 748)
    |> hide_companions()
    |> stopnpctimer()
  end

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      overweight(ctx)
    else
      ctx = strike_pose(ctx)

      if count_item(ctx, 1095) >= 3000 and count_item(ctx, 2288) >= 1,
        do: ask_for_materials(ctx),
        else: tell_story(ctx)
    end
  end

  defp overweight(ctx) do
    ctx
    |> mes("[Muscle Man]")
    |> mes("Hmmm...")
    |> mes("It's seems you're carrying too much stuff for me to give anything to you.")
    |> next()
    |> mes("[Muscle Man]")
    |> mes(
      "Talk to me again after you've freed up some of your inventory space by putting some of your things into the Kafra Storage."
    )
    |> close()
  end

  defp strike_pose(ctx) do
    ctx
    |> mes("[Muscle Man]")
    |> mes("Oooh yeah!")
    |> mes(
      "Sometimes, even I can't believe how much this body of mine ripples with sexy love muscles~! I can barely hold them all in..."
    )
    |> next()
    |> mes("[Muscle Man]")
    |> mes("It's...")
    |> mes("It's sexy time!")
    |> next()
    |> specialeffect(:flasher)
    |> set_npc_display(npc: "Muscle Man#Alarm Mask", sprite: 1193)
    |> show_companions()
    |> initnpctimer()
  end

  defp show_companions(ctx) do
    @companions
    |> Enum.reduce(ctx, fn name, ctx -> enablenpc(ctx, name) end)
    |> blast_companions()
  end

  defp hide_companions(ctx) do
    @companions
    |> Enum.reduce(ctx, fn name, ctx -> disablenpc(ctx, name) end)
    |> blast_companions()
  end

  defp blast_companions(ctx) do
    Enum.reduce(@companions, ctx, fn name, ctx ->
      specialeffect(ctx, :claymore, :area, name)
    end)
  end

  defp ask_for_materials(ctx) do
    {ctx, choice} = select(ctx, ["Give him items", "Cancel"])

    if choice == 1 do
      ctx
      |> mes("[Muscle Man]")
      |> mes("Ooh... Finally!")
      |> mes("You brought them!")
      |> mes("Excellent, excellent!")
      |> next()
      |> mes("[Muscle Man]")
      |> mes("Alright...")
      |> mes("Now I can use this Mr.Scream and all these clock hands to continue my testing.")
      |> next()
      |> delitem(1095, 3000)
      |> delitem(2288, 1)
      |> give_item(5086, 1)
      |> mes("[Muscle Man]")
      |> mes("And, this is yours. All yours.")
      |> next()
      |> mes("[Muscle Man]")
      |> mes("Well then... Farewell!")
      |> mes("Don't forget to bring me more Mr.Screams and clock hands if you find more of them!")
      |> close()
    else
      ctx
      |> mes("[Muscle Man]")
      |> mes("Hmmm...?")
      |> mes(
        "That's funny, I thought you would have that Mr. Scream mask and all those clock hands by now..."
      )
      |> close()
    end
  end

  defp tell_story(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Muscle Man]")
      |> mes("But...")
      |> mes(
        "Not everyone is fortunate to have a magnificent, flawless physique. There are people in this world that have tragically lost appendages in accidents."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "When I realized this, I decided to help these people and began to research technology for artificial limbs. My studies have lead me to Alarms and their own mechanical limbs known as 'Ruimento.'"
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "The Alarms, and their 'Ruimento,' are made from an ancient mysterious technology. You can only find these in the Clock Tower."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "So I am trying to research a method to reproduce Ruimetto, except in a smaller form for the human body. If I'm successful, it would be a medical miracle!"
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "However, I need help in completing my research. Hence, the reason I've told you my story, adventurer."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "I desperately need materials to continuing testing so that I can develop a prototype. I'll need ^0000FFClock Hand^000000 from Alarms and ^0000FFMr. Scream^000000 in order to continue my research."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "I would collect these things myself but everytime I go up to the Clock Tower, I can't bear to break the Alarms, and just stare in awe at their mechanical, masculine physiques."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes("So...")
      |> mes("If you help me out, I promise to give you, um...")
      |> next()
      |> mes("[Muscle Man]")
      |> mes("...this Alarm Mask!")
      |> mes(".....")
      |> next()
      |> mes("[Muscle Man]")
      |> mes(
        "I'd wear it myself, if it weren't for the fact that people never look at my face anyway. Everyone I meet seems to be fixated on my chiseled form. But trust me, this mask is pretty cool."
      )
      |> next()
      |> mes("[Muscle Man]")
      |> mes("Please adventurer...")
      |> mes("Help me give muscles to the world.")
      |> next()
      |> select(["Alright.", "........."])

    if choice == 1, do: welcome_enthusiast(ctx), else: reassure_speechless(ctx)
  end

  defp welcome_enthusiast(ctx) do
    ctx
    |> mes("[Muscle Man]")
    |> mes(
      "Oh~~! You know how I feel about Alarm's beautiful mechanic muscle! I am glad to have met someone who shares my good sense of taste."
    )
    |> next()
    |> mes("[Muscle Man]")
    |> mes("Okay, here's the deal.")
    |> mes("Bring me...")
    |> mes("^0000FF3000 Clock Hand^000000 and")
    |> mes("^0000FF1 Mr. Scream^000000.")
    |> next()
    |> mes("[Muscle Man]")
    |> mes(
      "With those, I will be able to continue my research, at least for a while. As I told you, I will give you this awesome ^0000FFAlarm Mask^000000 for those items!"
    )
    |> next()
    |> mes("[Muscle Man]")
    |> mes("Now! Go for it!")
    |> mes("Let's spread our love for muscle around the globe!")
    |> close()
  end

  defp reassure_speechless(ctx) do
    ctx
    |> mes("[Muscle Man]")
    |> mes("Oh~! I'm sorry!!")
    |> mes("I guess I must have pumped one of these glorious biceps on accident.")
    |> next()
    |> mes("[Muscle Man]")
    |> mes(
      "I forget how breathtaking the sheer majesty of my body can be. It's alright, take your time, savor the visual pleasure..."
    )
    |> next()
    |> mes("[Muscle Man]")
    |> mes("But listen, I'll need:")
    |> mes("^0000FF3000 Clock Hand^000000 and")
    |> mes("^0000FF1 Mr. Scream^000000")
    |> mes("in order to continue my research.")
    |> next()
    |> mes("[Muscle Man]")
    |> mes(
      "As I told you, I will give you this really nifty ^0000FFAlarm Mask^000000 for those items, as well as do any sort of pose for you."
    )
    |> next()
    |> mes("[Muscle Man]")
    |> mes("Now! Go for it!")
    |> mes("Let's spread our love for muscle around the globe!")
    |> close()
  end
end
