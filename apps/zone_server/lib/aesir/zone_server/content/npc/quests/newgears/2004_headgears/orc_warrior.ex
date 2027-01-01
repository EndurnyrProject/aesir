defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.OrcWarrior do
  @moduledoc """
  An Orc Warrior who tells stories about his tribe and grants Orc ranks to worthy humans.

  ## Behavior

  - Occasionally lets a player of base level 55 or higher buy a conversation, or throws the
    player out for asking for a duel.
  - Tells ten stories for 1,000 Jellopies each and gives an Orcish Axe after the last one.
  - Occasionally challenges players who carry 100 Orcish Vouchers, but not the axe, to win
    10,000 battles.
  - Records vouchers towards that goal, then grants warrior status, a helm, and a voucher.
  - Occasionally offers a hero trial to warriors who neither carry nor wear the helm.
  - Grants hero status, an Orcish Sword, and an emblem for 100 returned Heroic Emblems.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
    - Qwadrat
    - Lupus
    - Evera
    - KarLaeda
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Omitted the 10,000 cap on recorded victories: its branch only runs below 10,000
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "in_orcs01",
        x: 31,
        y: 93,
        dir: 1,
        sprite: 1023,
        name: "Orc Warrior",
        scope: :shared,
        unique_name: "Orc Warrior#1",
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: talk(ctx)

  @impl true
  def on_talk(ctx), do: talk(ctx)

  defp talk(ctx) do
    ctx = disable_items(ctx)

    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("- Wait a minute !! -")
      |> mes("- Currently you're carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please try again -")
      |> mes("- after you lose some weight. -")
      |> close()
    else
      converse(
        ctx,
        get_char_var(ctx, :orcs_hero_hat, 0),
        get_char_var(ctx, :orcs_hero_hat2, 0)
      )
    end
  end

  defp converse(ctx, stage, _victories) when stage < 1 do
    ctx =
      ctx
      |> mes("[Orc Warrior]")
      |> mes(".......")
      |> mes(".........")
      |> mes("Human, what are you doing in my home?!")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Hurrumph.")
      |> mes(
        "I guess you decided to come inside, thinking no one was around, to rest after killing others of my kind."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Well! We Orcs are a proud race!")
      |> mes("So don't expect me to talk to you.")
      |> mes("Though, I must admit that you have courage to enter an Orc's home.")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "I'm too tired to kill you today, but keep silent! If you're wounded, you can bleed quietly on the floor and die with some honor I suppose."
      )

    if Enum.random(1..5) == 5 and base_level(ctx) >= 55,
      do: ask_for_conversation(ctx),
      else: close(ctx)
  end

  defp converse(ctx, stage, _victories) when stage in 1..10 do
    if count_item(ctx, 909) > 999, do: tell_story(ctx, stage), else: demand_jellopy(ctx, stage)
  end

  defp converse(ctx, 11, _victories) do
    cond do
      count_item(ctx, 1304) > 0 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "You have made a lot of effort to show me your respect. Now, if you want to learn more about Orcs, feel free to come back anytime, my friend."
        )
        |> close()

      Enum.random(1..5) != 5 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "Hm? You don't seem to understand our way of life completely. It's strange that you are so curious about other races, human."
        )
        |> close()

      count_item(ctx, 931) > 99 ->
        offer_warrior_trial(ctx)

      true ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "The best way of understanding the Orc tribe is to do battle with them. By competing in power and skills, eventually you will understand and respect your opponent."
        )
        |> next()
        |> mes("[Orc Warrior]")
        |> mes("So, go outside and fight.")
        |> mes(
          "Although you may be learning theory by talking with me, you must experience our way of life for yourself."
        )
        |> close()
    end
  end

  defp converse(ctx, _stage, victories) when victories > 99 and victories < 10_000 do
    if count_item(ctx, 931) > 0 do
      offer_to_record(ctx, victories)
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Come take a rest here.")
      |> mes("You have won #{victories} victories over Orc Warriors.")
      |> close()
    end
  end

  defp converse(ctx, 14, _victories) do
    cond do
      count_item(ctx, 2299) > 0 or is_equipped(ctx, 2299) == 1 ->
        greet_helmed_warrior(ctx)

      Enum.random(1..10) == 1 ->
        offer_hero_trial(ctx)

      true ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "Warrior, may a fresh light be with you in battle. Show your opponents your indomitable spirit. Take pride in being a human that has been given the title of Orc Warrior!"
        )
        |> close()
    end
  end

  defp converse(ctx, 15, _victories) do
    if count_item(ctx, 968) > 99 do
      decide_on_emblems(ctx)
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Hm...")
      |> mes("Struggling, are you?")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Well, Orc Hero is held in high regard by other Orcs for their great power. As a human, you will probably have difficulty in dealing with him."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "However, you made the decision to go through with this test! Still, there's no need to rush it. Life is an endless series of battles, so the combat will come."
      )
      |> close()
    end
  end

  defp converse(ctx, stage, _victories) when stage > 15 do
    cond do
      count_item(ctx, 968) < 1 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "Warrior, where did you leave your Heroic Emblem? Without the token, I cannot recognize you as an Orc Hero. Please find it and keep it with you anywhere you go."
        )
        |> close()

      count_item(ctx, 1124) < 1 and is_equipped(ctx, 1124) == 0 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "Warrior, where did you leave your sword? Without the sword, I cannot recognize you as an Orc Hero. Please find it and keep it with you anywhere you go."
        )
        |> close()

      true ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes("The most")
        |> mes("powerful warrior...")
        |> mes("Orc Hero!")
        |> mes("That's who you are!")
        |> mes("May God be with you in battle!")
        |> close()
    end
  end

  defp converse(ctx, _stage, _victories) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("....................")
    |> close()
  end

  defp ask_for_conversation(ctx) do
    {ctx, choice} = ctx |> next() |> select([".....", "Come on, let's talk."])

    if choice == 1, do: close(ctx), else: demand_first_jellopy(ctx)
  end

  defp demand_first_jellopy(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "You dare invite an Orc to conversation?! We Orcs are a savage race! Born out suffering, we only live to fight and do battle!"
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Talk with humans?!")
      |> mes(
        "Hah! The only way I will suffer such humiliation would be if you too, lost your dignity."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("You can bleed in my house, but I will only talk with you if...")
      |> mes("You bring ^FF00001000 Jellopy^000000!")
      |> next()
      |> select(["I challenge you to a duel, Orc!", "1000 Jellopies it is."])

    if choice == 1 do
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Humans... such annoying bastards!")
      |> mes("If you want to fight, go outside!")
      |> mes("So get out of my house!")
      |> close2()
      |> warp("gef_fild10", 100, 100)
    else
      ctx
      |> set_char_var(:orcs_hero_hat, 1)
      |> mes("[Orc Warrior]")
      |> mes("Hah! It's a promise then!")
      |> mes("Bwahahahahhahahahahahaha!")
      |> mes("That's 1000 Jellopies!")
      |> mes("Are all you humans so foolish?!")
      |> close()
    end
  end

  defp tell_story(ctx, 1) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("WHAT?!")
    |> mes("That's so much Jellopy!!")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "I do not like this joke you have played on me human. Still, I refuse to believe that you have really brought ^FF00001000 Jellopy^000000."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("We Orcs are a proud race and do not like to admit when we are wrong.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("One...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("One... T-two...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("One... T-two...")
    |> mes("Three...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("One... T-two...")
    |> mes("Three...")
    |> mes("....F-f-fooooour...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(".......")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(".......")
    |> mes(".........")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(".......")
    |> mes(".........")
    |> mes("............")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-eight...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-eight...")
    |> mes("Nine hundred ninety-nine...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-eight...")
    |> mes("Nine hundred ninety-nine...")
    |> mes("One...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-eight...")
    |> mes("Nine hundred ninety-nine...")
    |> mes("One... One thousand.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Curse you, human.")
    |> mes("You have shall your 'conversation.'")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "I hate humans! In fact, all Orcs hate humans! Hate you hate you hate you with a passion!"
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 2)
    |> mes("[Orc Warrior]")
    |> mes("So...")
    |> mes("Still in the mood to talk?!")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Tough!")
    |> mes("If you want to")
    |> mes("hear more, bring...")
    |> mes("^FF00001000 Jellopy^000000!")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Now get out of here, you horrible stinking, poor excuse for an animal!!")
    |> close()
  end

  defp tell_story(ctx, 2) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("No.... Not again!!")
    |> mes("What are you doing with so much Jellopy?!")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Damn...!")
    |> mes("I refuse to speak to you until I've finished counting all of this Jellopy.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...")
    |> mes(".....")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...")
    |> mes(".....")
    |> mes("ONE THOUSAND.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Once again, human, you've managed to infuriate me. But we Orcs are a proud race. I shall fulfill my part of this pathetic deal."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Now, where was I?")
    |> mes("Oh right.")
    |> mes("How much I hate humans.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Humans are always invading our village, intruding on our land! They kill our warriors not out of honor, but for selfish human reasons!!"
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Bah! Humans have built their own towns and cities. Do they keep their senseless killing amongst each other?! NO! Humans have to rampage and ravage everything!!"
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 3)
    |> mes("[Orc Warrior]")
    |> mes("Now, if you want")
    |> mes("to listen to more,")
    |> mes("bring me...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("^FF00001000 Jellopy^000000 again!")
    |> mes("I do not think that you can endure much more of this torture.")
    |> mes("Bwahahahahahha~!")
    |> close()
  end

  defp tell_story(ctx, 3) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes(".....")
    |> mes(
      "Again, human, you confound me with your stubborness. I see that humans are masochists. Or just like to annoy Orcs by making them count a thousand Jellopies."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("*sigh* Let me count...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...")
    |> mes(".......")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-nine...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Nine hundred ninety-nine...")
    |> mes("...A thousand.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Argh~!")
    |> mes("Now where was I?")
    |> mes("Oh right, why humans are scum.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "How dare humans think they're so great?! We Orcs have also made contributions to the world!"
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Humans may have built cities and towns, but we Orcs have also created our own cave complexes and canals!"
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "We Orcs have invented many useful things! Of course, now we've had to keep these things to ourselves. Why? Because of the stupidity and greed of humans!!"
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "We Orcs have once constructed a tower for a human, but were then trapped and enslaved there. Needless to say, humans are deserving of our wrath and fury."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("*Sigh*")
    |> mes("I don't understand why I am sharing this story about my tribe.")
    |> mes("That's enough for today!")
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 4)
    |> mes("[Orc Warrior]")
    |> mes("Grrr~! If you want to listen longer go bring me ^FF00001000 Jellopy^000000 again.")
    |> close()
  end

  defp tell_story(ctx, 4) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("Oh... it's you again.")
    |> mes(
      "I can see the Jellopy in your hands, and I'm pretty sure you've brought a thousand again, so let's get this over with."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("*Sigh* I suppose it's time for our conversation.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Once upon a time, Orcs and humans were allies. I... I miss those times. But it's no use to long for old comraderies. It's impossible to clear up such misunderstandings from ages ago..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "There are too many wicked humans that have pursued wealth and fame at any cost. They don't understand ideals like honor and loyalty, and use any means to get whatever they want."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Those hateful humans started to get rid of every obstacle that stood between them and what they wanted, not caring if friend or foe stood in their way."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("...I've talked too much already.")
    |> mes("That's the end of the conversation for today.")
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 5)
    |> mes("[Orc Warrior]")
    |> mes("Now, if you want to listen some more, go bring me")
    |> mes("^FF00001000 Jellopy^000000 again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 5) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("*Sigh...*")
    |> mes("You're too tough to get rid of.")
    |> mes("Do you really want to listen to me so much...?")
    |> mes("Okay... I will tell you a little bit more then.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("For us Orcs, victory in battle is the greatest honor.")
    |> mes(
      "We fight boldly and fearlessly with our opponent, giving our all in hopes of a fair victory. We would die for victory in battle."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Even after death, we never lose the spirit of combat. It is said that some Orcs that have died unfairly will stand from their graves to seek even more battle."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "The difference between you humans and us is that we would never tolerate foul play in battle. But more importantly, Orcs never, ever retreat. An Orc will always fight till the last breath..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Orcs never restore health during battle using your silly medicines. Hmpf. Humans can be so weak, drinking bottles of Potion to keep up in a fight. Oh well, though, I'm not sure if you're the same."
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 6)
    |> mes("[Orc Warrior]")
    |> mes("Now, if you want")
    |> mes("to listen to me")
    |> mes("some more, go and")
    |> mes("bring me ^FF00001000 Jellopy^000000")
    |> mes("again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 6) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes(
      "What the...! Don't you know when to stop? I do not believe a human would like to hear about Orcs so much. But..."
    )
    |> mes("We Orcs are a proud race, and I shall oblige.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "We only select the strongest of our tribe to become warriors. When Orcs reach adulthood, they are sent to the forest to survive alone in its environment."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Those Orcs that come back alive are recognized as true members of the tribe. The strongest males are chosen to become Orc Warriors, and the strongest females are chosen as Orc Ladies."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Orcs that have proven to have good sight and dexterity are given bows and arrows and become Orc Archers."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "We Orcs have a special training course called 'The Trial of Fire.' If any Orc Warrior passes this course, he will be protected by our fire god..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "That Orc will have stronger physical strength and abilities than normal Orc Warriors. These warriors are known as High Orcs."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Hm, well to you humans, we may all look the same, but we Orcs can tell each other apart. How about you, human? Do I look the same as every Warrior outside to you?"
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 7)
    |> mes("[Orc Warrior]")
    |> mes("Now...")
    |> mes("If you want to")
    |> mes("listen longer,")
    |> mes("go bring me")
    |> mes("^FF00001000 Jellopy^000000")
    |> mes("again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 7) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes(
      "I expected you to quit by now. But I was wrong, because you're here once again. We made a deal and I will keep my promise."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Last time, we were")
    |> mes("talking about our")
    |> mes("warriors...")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Sometimes, a few Orcs are born among us, possessing phenomenal strength and talent. It is rumored that they could compete with 10,000 warriors at a time..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "They are the best warriors of the Orc tribe, and are known to you as Orc Heroes. Not only are they the strongest ones among us, but they also our leaders in battle."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "As proof of their status, Orc Heroes are given Vouchers of Orcish Hero, as well as special swords that are only allowed to be used by our heroes."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("That sword can tear the sky, sever the earth and make a waterfall flow backwards.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "The special helmet that is only worn by Orc Heroes represents the power and honor of the Orc Warriors."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Well, humans rarely get the chance to see this helmet unless they're in battle with an Orc Hero themselves..."
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 8)
    |> mes("[Orc Warrior]")
    |> mes("Now, if you want")
    |> mes("to listen longer,")
    |> mes("go and bring me")
    |> mes("^FF00001000 Jellopy^000000")
    |> mes("again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 8) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("Oh, hello. You're back.")
    |> mes("Go ahead and put the 1000 Jellopies over there on the table by the skulls.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Ah yes, we were talking about Orc Heroes. Now, unlike Orc Heroes who are blessed with might from the day they were born, there are older, seasoned warriors that have managed to survive many years of combat."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "To Orc Warriors, we do not see age as weakness. We look up to old warriors as our trainers due to their experience in battle and their fighting skills."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Those old warriors have shown outstanding fighting abilities, even without the use of weapons."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "They could endure in battle for at least few days without axes. When you get to a certain fighting skill level, weapons can actually become a burden..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Among those well-experienced warriors, the greatest one of all is given the title of Orc Lord, and is given our respect as the leader of our tribe."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Every Orc can recognize him by his distinguished helm with the three horns.")
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 9)
    |> mes("[Orc Warrior]")
    |> mes("Now...")
    |> mes("If you want to")
    |> mes("listen longer,")
    |> mes("go bring me")
    |> mes("^FF00001000 Jellopy^000000")
    |> mes("again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 9) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes(
      "It's been a while I've seen such a determined human such as yourself. Just leave the Jellopy near the bed."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Now...")
    |> mes("Let me tell you")
    |> mes("more about the")
    |> mes("Orc Tribe.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Although I don't like to admit it, there are cowardly Orcs that run away from battle, or fight using dishonorable methods."
    )
    |> mes("Needless to say, they have brought shame and disgrace to our tribe.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "A curse is placed on those dishonorable Orcs so that they can be singled out by the tribe and banished from the village."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("You may recognize those cursed Orcs by their shrunken bodies and long teeth.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "We call these cursed Orcs Zenorc. They are forced to live inside of caves or dungeons, away from from honorable Orcs. It's difficult to believe that Zenorcs were once one of us..."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "I don't think there is a curse which transforms humans into a totally ugly creature depending on their deeds. So it is difficult to tell which humans are honorable..."
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 10)
    |> mes("[Orc Warrior]")
    |> mes("Now...")
    |> mes("If you want")
    |> mes("to hear more,")
    |> mes("go bring me")
    |> mes("^FF00001000 Jellopy^000000")
    |> mes("again tomorrow.")
    |> close()
  end

  defp tell_story(ctx, 10) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("With these...")
    |> mes(
      "You have brought me 10,000 Jellopies. I must say that I am impressed. Since you have shown me your respect, I will repay you with my honesty."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Considering the stories about my tribe, it's enough for me if you just listen. However, merely listening is totally different from having the experience as your own."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "I suggest you that you experience more battles with the many different Orcs out there. That's the best way of understanding and learning about the Orc tribe."
    )
    |> next()
    |> delitem(909, 1000)
    |> set_char_var(:orcs_hero_hat, 11)
    |> give_item(1304, 1)
    |> mes("[Orc Warrior]")
    |> mes(
      "This is a small token of my gratitue. This axe used to aid me in many battles and is very precious to me. I hope you will take care of this."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "You have made a lot of effort to show me respect, despite being a human. Now, if you want to learn more about Orcs, feel free to come back anytime, my friend."
    )
    |> close()
  end

  defp demand_jellopy(ctx, 1), do: ctx |> insist_on_jellopy("Did you already forget?!") |> close()

  defp demand_jellopy(ctx, 2), do: ctx |> insist_on_jellopy("Did you already forget!?") |> close()

  defp demand_jellopy(ctx, 3) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes("Did you already forget!?")
    |> mes("^FF00001000 Jellopy^000000!")
    |> mes("Show me your respect if")
    |> mes("you wish to talk!!")
    |> mes("I don't take the 2,000 jellopies you have given to me seriously!!")
    |> close()
  end

  defp demand_jellopy(ctx, 7) do
    ctx
    |> insist_on_jellopy("Did you already forget?")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("I don't take the 6,000 jellopies you have given to me that seriously.")
    |> close()
  end

  defp demand_jellopy(ctx, 10) do
    ctx
    |> insist_on_jellopy("Did you already forget?")
    |> mes("I don't take 9,000 jellopies you have given to me seriously.")
    |> close()
  end

  defp demand_jellopy(ctx, stage) do
    ctx
    |> insist_on_jellopy("Did you already forget?")
    |> mes("I don't take the #{stage - 1},000 jellopies you have given to me seriously.")
    |> close()
  end

  defp insist_on_jellopy(ctx, reminder) do
    ctx
    |> mes("[Orc Warrior]")
    |> mes(reminder)
    |> mes("^FF00001000 Jellopy^000000!")
    |> mes("Show me your respect")
    |> mes("if you want to talk.")
  end

  defp offer_warrior_trial(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "Oh, I see you've taken my advice and have been meeting many other Orcs through battle."
      )
      |> mes(
        "You must have learned much about the Orc's spirit of battle by seeing it for yourself firsthand."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "These Orchish Vouchers you have been collecting are the true token of Orc warriors. We recognize an Orc who won over 1,000 battles as a true Orc Warrior."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Still...")
      |> mes("You're a human, so I don't give we can give you that honor so easily...")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Alright...")
      |> mes("Go win over 10,000 battles.")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Then, I'm sure you can be granted status as a real Orc warrior. But, make sure you are fighting for honorable purposes, and that you have no other motive."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "You only achieve honor by winning battles. Even among Orcs, I'm sure you can prove your battle prowess by defeating 10,000 Orc Warriors."
      )
      |> next()
      |> select(["I don't think that is necessary.", "I will win 10,000 battles!"])

    if choice == 1 do
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "I see. I will not force you to choose what I wish to see you do. I respect your decision."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Although...")
      |> mes(
        "I wished for other Orcs to see and understand that not all humans are wicked and selfish."
      )
      |> close()
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "Ah, spoken like a true warrior. Alright then, go forth and do battle with others of my tribe, and bring me 10,000 Orcish Vouchers."
      )
      |> next()
      |> delitem(931, 100)
      |> set_char_var(:orcs_hero_hat, 13)
      |> set_char_var(:orcs_hero_hat2, 100)
      |> mes("[Orc Warrior]")
      |> mes(
        "I took 100 Orcish Voucher from you now. Now, fight and fight until you have defeated 10,000 more Orc Warriors so that the whole tribe will have to recognize you!"
      )
      |> close()
    end
  end

  defp offer_to_record(ctx, victories) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Warrior]")
      |> mes("You've come back...")
      |> mes(
        "It doesn't seem that you've accomplished your goal yet, but I do not expect you to defeat 10,000 Orc Warriors so easily."
      )
      |> next()
      |> mes("[Orc Warrrior]")
      |> mes(
        "If you wish, you may rest here. #{victories} victories over Orc Warriors are recognized by our tribe."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Do you wish to")
      |> mes("record your current")
      |> mes("victory with me?")
      |> next()
      |> select(["Yes, I do.", "I will do it later."])

    if choice == 1 do
      record_victories(ctx, victories + count_item(ctx, 931))
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes("I see, do as you wish.")
      |> mes(
        "I will be really disappointed in you if you quit in a challenge you have undertaken."
      )
      |> close()
    end
  end

  defp record_victories(ctx, total) when total < 10_000 do
    ctx
    |> take_vouchers()
    |> set_char_var(:orcs_hero_hat2, total)
    |> mes("[Orc Warrior]")
    |> mes("I hope you will")
    |> mes("continue your efforts")
    |> mes("in understanding the Orc")
    |> mes("way of life through battle.")
    |> mes("Don't give up.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "There are #{10_000 - total} battles ahead of you before you reach your goal. I understand the difficulty of this challenge, but I hope you make it."
    )
    |> close()
  end

  defp record_victories(ctx, _total) do
    title = if sex(ctx) == 1, do: "an Orc Warrior!!", else: "an Orc Lady!!"

    ctx
    |> mes("[Orc Warrior]")
    |> mes("Now...")
    |> mes("You won over")
    |> mes("10,000 battles")
    |> mes("with Orcs.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "For a human, accomplishing such a feat is truly astonishing. Through all of that fighting, I'm sure that you have learned both good and bad things about my tribe."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("Although you're a")
    |> mes("human, you have")
    |> mes("demonstrated incredible")
    |> mes("bravery and honor...")
    |> mes("I shall grant you true")
    |> mes("Orc Warrior status!!")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes("You are now...")
    |> mes(title)
    |> next()
    |> take_vouchers()
    |> set_char_var(:orcs_hero_hat, 14)
    |> set_char_var(:orcs_hero_hat2, 10_000)
    |> give_item(2299, 1)
    |> mes("[Orc Warrior]")
    |> mes(
      "This is a present for you. I am not sure if it will fit to your head or not, but try it. If your head is too big to wear this, I suggest that you carry this with you."
    )
    |> next()
    |> give_item(931, 1)
    |> mes("[Orc Warrior]")
    |> mes("As an Orc Warrior,")
    |> mes("I will now give you")
    |> mes("an Orcish Voucher")
    |> mes("of your very own.")
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Although it doesn't look different from the others, please keep this with care. You can only be recognized as an Orc warrior with this."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "Now, you may go back to where you have come from. Come drop by whenever my tribe comes to your mind."
    )
    |> next()
    |> mes("[Orc Warrior]")
    |> mes(
      "As you are now one who feels the true intent of the opponent after endless battles, I will now return you to the battleground."
    )
    |> close()
  end

  defp take_vouchers(ctx), do: delitem(ctx, 931, count_item(ctx, 931))

  defp greet_helmed_warrior(ctx) do
    if count_item(ctx, 931) == 1 do
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "Hm? You don't think you cannot come back to where you originally came, just because now you're an Orc Warrior, do you? Hahahahaha!"
      )
      |> close()
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Warrior...")
      |> mes("May a fresh")
      |> mes("light be with")
      |> mes("you in battle.")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Show your opponents your indomitable spirit. Take pride in being a human that has been given the title of Orc Warrior!"
      )
      |> close()
    end
  end

  defp offer_hero_trial(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Warrior]")
      |> mes("My my...")
      |> mes("Are you still")
      |> mes("hungry for blood...?")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "You don't seem to be satisfied even after being recognized as a warrior. But... I suppose the path of the warrior is to seek new and more difficult challenges."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Okay, would you like to go through another test? It may reduce all your effort in coming here to nothing. Even seasoned Orc Warriors fear taking this test."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "But, since you're an exceptional case, it might be possible for you to accomplish..."
      )
      |> next()
      |> select(["I am already satisfied.", "...I will take this challenge."])

    if choice == 1 do
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Yes, that's a good")
      |> mes("attitude. Sometimes,")
      |> mes("you must accept your")
      |> mes("limitations, or that")
      |> mes("you cannot beat")
      |> mes("certain opponents.")
      |> close()
    else
      ctx
      |> mes("[Orc Warrior]")
      |> mes(
        "Excellent, I admire your enthusiasm. This is a very rare chance to do battle with the strongest Orc Warriors."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Go fight with 100 Orc Heroes and bring me the tokens of the battles you have endured. Even if you're an excellent warrior, I assure you this test will be the hardest one you'll ever get."
      )
      |> next()
      |> set_char_var(:orcs_hero_hat, 15)
      |> mes("[Orc Warrior]")
      |> mes(
        "Now, go, warrior! I believe that you have a chance to succeed. Fight with 100 Orc Heroes, and I will grant you, a human, recognition as an Orc Hero!"
      )
      |> close()
    end
  end

  defp decide_on_emblems(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Orc Warrior]")
      |> mes("Ah...")
      |> mes("I knew you would succeed!")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "The Orc Heroes who were defeated by you also must have recognized your courage. Thank you, human, for showing us what is true strength."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("On behalf of")
      |> mes("the Orc tribe,")
      |> mes("let me pay")
      |> mes("you homage.")
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Now, make one last choice. What would you do with those Heroic Emblems? They might not be valuable to you humans, but for Orcs, they are treasured by those who own them."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes(
        "Since you are the victor of those battles, you have every right to keep them. But you could also return them to the Orc Heroes, meaning that you wish to meet them in battle once again."
      )
      |> next()
      |> mes("[Orc Warrior]")
      |> mes("Now, what would")
      |> mes("you want to do")
      |> mes("with the vouchers?")
      |> next()
      |> select(["I want to keep them.", "I shall return them to the Orc Heroes."])

    case choice do
      1 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes("Yes, that's")
        |> mes("not bad...")
        |> mes("Not bad at all.")
        |> next()
        |> mes("[Orc Warrior]")
        |> mes(
          "Nobody has the right to tell you what you can or cannot do. Please keep them as a memory of your victory."
        )
        |> close()

      2 ->
        ctx
        |> mes("[Orc Warrior]")
        |> mes(
          "What a great attitude for a warrior...! It will be a model to other Orcs to show respect to opponents that you have defeated!"
        )
        |> next()
        |> mes("[Orc Warrior]")
        |> mes(
          "You deserve to be an Orc Hero, the most powerful Orc warrior! As of today, you are now an Orc Hero!"
        )
        |> next()
        |> delitem(968, 100)
        |> set_char_var(:orcs_hero_hat, 16)
        |> give_item(1124, 1)
        |> mes("[Orc Warrior]")
        |> mes(
          "This is a sword only given to our heroes. I am not sure if you can use this or not, but as an Orc Hero, you're obligated to carry this with you always."
        )
        |> next()
        |> give_item(968, 1)
        |> mes("[Orc Warrior]")
        |> mes("Now that you")
        |> mes("are an Orc Hero,")
        |> mes("let me give you")
        |> mes("your own Heroic")
        |> mes("Emblem.")
        |> next()
        |> mes("[Orc Warrior]")
        |> mes(
          "Although it doesn't look different from the others, I hope you will keep it with care. You can only be recognized as an Orc Hero with this token."
        )
        |> next()
        |> mes("[Orc Warrior]")
        |> mes("Then, you may leave now....")
        |> mes(
          "A human who has a better understanding than other humans. One who showed others power regardless of the race, I leave you to the future of Chaos."
        )
        |> close()

      _ ->
        ctx
    end
  end
end
