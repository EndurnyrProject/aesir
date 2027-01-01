defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2006Headgears.Ghenirhemin do
  @moduledoc """
  Ghenirhemin, a wealthy heir in Hugel who restores his ancestor's Valkyrie Helm.

  ## Behavior

  - Only tells his story to players carrying at least 10,000,000 Zeny
  - Asks for ten monster cards, 1,000 Rune of the Darkness, 1,000 Bloody Rune and 10,000,000 Zeny
  - Once paid, the fusion takes repeated visits: one to settle in, then a one in ten chance per
    visit for it to start, then a one in ten chance per visit for the helm to be finished
  - Progress is kept in `moza_valkylie` and returns to 0 with the reward, so the quest can be
    repeated

  ## Credits

  - Original from rAthena, authors and Contributors
    - DiviniaRO members
    - reddozen
    - Lupus
    - L0ne_W0lf
    - yyCC

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "hugel", x: 147, y: 103, dir: 3, sprite: 897, name: "Ghenirhemin", scope: :shared}
    ]

  @price 10_000_000

  @materials [
    {4219, 1},
    {4114, 1},
    {4177, 1},
    {4259, 1},
    {4212, 1},
    {4073, 1},
    {4112, 1},
    {4081, 1},
    {4251, 1},
    {4166, 1},
    {7511, 1000},
    {7563, 1000}
  ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :moza_valkylie, 0) do
      5 -> check_fusion(ctx)
      4 -> await_fusion(ctx)
      3 -> ask_for_patience(ctx)
      2 -> check_materials(ctx)
      1 -> offer_helm(ctx)
      _ -> greet(ctx)
    end
  end

  defp check_fusion(ctx) do
    ctx =
      ctx
      |> specialeffect(:lightsphere)
      |> mes("[Ghenirhemin]")
      |> mes("The materials are still being fused.")

    if Enum.random(1..10) == 3, do: award_helm(ctx), else: close(ctx)
  end

  defp award_helm(ctx) do
    ctx
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Umm?! Oh...oh?! Isn't this...")
    |> mes("Isn't this...?!")
    |> next()
    |> specialeffect(:forestlight2)
    |> mes("[Ghenirhemin]")
    |> mes("Ah...ahahaha, we've made it! We've made it!")
    |> mes("Valkyre's Helm...We've recreated Valkyre's Helm,")
    |> mes("a glorious godly armor!")
    |> mes("Ah...does this mean...?")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("We are writing new history!")
    |> mes("Yes, we just have started writing new history.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Thank you so much for giving me a chance to participate in this.")
    |> mes("I am sure that my ancestors in heaven will be glad")
    |> mes("to see this successful recreation of Valkyre's Helm.")
    |> mes("Hahahahaha!")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Please take this helm.")
    |> mes("As I promised, this is yours.")
    |> mes("Please take pride in yourself, and")
    |> mes("do not disgrace this Helm through evil doings.")
    |> next()
    |> set_char_var(:moza_valkylie, 0)
    |> give_item(5171, 1)
    |> mes("[Ghenirhemin]")
    |> mes("May God bless this adventurer")
    |> mes("who has written new history.")
    |> mes("I, Gheirhemin pray to god for his safe journey")
    |> mes("who is now heading toward the new history.")
    |> close()
  end

  defp await_fusion(ctx) do
    if Enum.random(1..10) == 7 do
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("............")
      |> next()
      |> specialeffect(:lightsphere)
      |> mes("[Ghenirhemin]")
      |> mes("Oh...oh? They....they just have started being fused!")
      |> mes("Look at this shining light!")
      |> mes("I can't...I can't believe that")
      |> mes("this is what happens in Valhala!")
      |> next()
      |> set_char_var(:moza_valkylie, 5)
      |> mes("[Ghenirhemin]")
      |> mes("We are now witnessess of the God's grace...ah....")
      |> close()
    else
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("....Let's wait a little longer.")
      |> close()
    end
  end

  defp ask_for_patience(ctx) do
    ctx
    |> set_char_var(:moza_valkylie, 4)
    |> mes("[Ghenirhemin]")
    |> mes("Will you stop being anxious?")
    |> mes("Just relax and wait, will you?")
    |> mes("In a sense, we are holding a holy rite,")
    |> mes("and it is not going to happen faster,")
    |> mes("only because you, a human wants it to happen faster.")
    |> close()
  end

  defp check_materials(ctx) do
    if zeny(ctx) >= @price and has_materials?(ctx) do
      request_materials(ctx)
    else
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("Please bring me")
      |> mes("^FF00001 Sage Worm Card, 1Argiope Card,")
      |> mes("^FF00001 Dryad Card, 1 Wooden Golem Card,")
      |> mes("^FF00001 Bongun Card, 1 Pirate Skeleton Card,")
      |> mes("^FF00001 Marduk Card, 1 Hode Card,")
      |> mes("^FF00001 Elder Card, 1 Nightmare Terror Card,^000000")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("^FF00001,000 Rune of the Darkness,")
      |> mes("^FF00001,000 Bloody Rune,")
      |> mes("^FF0000and the helm price, 10,000,000 zeny^000000.")
      |> next()
      |> discuss_price()
    end
  end

  defp has_materials?(ctx) do
    Enum.all?(@materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp request_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("Hmm...I am impressed that you have brought everything")
      |> mes("despite of the difficulty in gathering them. It was difficult, wasn't it?")
      |> mes("Haha, I can tell just by looking at your face.")
      |> mes("Good job, my friend, you did a good job.")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("Now, please hand them to me.")
      |> mes("If I place them together in one place,")
      |> mes("I am pretty sure that they will start")
      |> mes("being fused into the helm with their own mysterious powers.")
      |> next()
      |> select(["Give him the items.", "Don't give him the items."])

    if choice == 1 do
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("Excellent. Now, all we have to do")
      |> mes("is just waiting until they finish being fused into one.")
      |> next()
      |> take_materials()
      |> pay_zeny(@price)
      |> set_char_var(:moza_valkylie, 3)
      |> mes("[Ghenirhemin]")
      |> mes("Now I am all nervous")
      |> mes("in anticipation of a good result. Hahahaha.")
      |> close()
    else
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("?")
      |> close()
    end
  end

  defp take_materials(ctx) do
    Enum.reduce(@materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end

  defp discuss_price(ctx) do
    ctx
    |> mes("[Ghenirhemin]")
    |> mes("It surely is a reasonable price considering that ")
    |> mes("you are about to obtain a godly power, don't you think?")
    |> next()
    |> set_char_var(:moza_valkylie, 2)
    |> mes("[Ghenirhemin]")
    |> mes("Let's discuss it later")
    |> mes("once you prepare the money and the items.")
    |> mes("Now I am so exhausted")
    |> mes("as it has been a while since the last time that I talked this much.")
    |> mes("Excuse me.")
    |> close()
  end

  defp offer_helm(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("You must be pretty surprised by now.")
      |> mes("Yes, it is surely understandable.")
      |> mes("If you have travelled many places,")
      |> mes("and heard many stories, you would know what this is.")
      |> mes("Yes, it is ^FF0000Valkyre's Helm^000000.")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("A legendary helm only allowed to men")
      |> mes("who have transcended their limit.")
      |> mes("A godly armor that is blessed with an incredible power.")
      |> mes("Can you see now that my story is true?")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("It has passed so many years, and thus")
      |> mes("its power has become weakened,")
      |> mes("but you can still feel something holy about the helm.")
      |> mes("Don't you think?")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("Well...I am not allowed to wear this helm.")
      |> mes("Thus, if I find someone who is just perfect for this helm,")
      |> mes("I am going to give this to him without any regret.")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("Of course, I can't give away")
      |> mes("such a valuable thing for nothing in return.")
      |> mes("That's how it goes, you know?")
      |> mes("I maybe think about giving it to you")
      |> mes("because you seem to be wealthier than others,")
      |> mes("and I can sense special aura from you.")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("So, what do you say?")
      |> mes("I think that I have an eye for right men.")
      |> mes("I feel that you will be able to fully recreate this Valkyre's Helm")
      |> mes("as well as use it to its full potential.")
      |> next()
      |> select(["Sure.", "No, thanks."])

    if choice == 1, do: explain_restoration(ctx), else: respect_refusal(ctx)
  end

  defp explain_restoration(ctx) do
    ctx
    |> mes("[Ghenirhemin]")
    |> mes("You are an ambitious young man as I expected.")
    |> mes("It is surely a great advantage.")
    |> mes("Okay, I will tell you what I know from now on.")
    |> mes("So, listen carefully.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("First, we have to fully restore the helm's power.")
    |> mes("To do so, we must find monster cards")
    |> mes("that possess mysterious powers.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("That's not all. You know,")
    |> mes("we can't just glue those monster cards")
    |> mes("on the helm. Thus, we need a power that")
    |> mes("enables us to fuse the cards and the helm into one.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Ancient runes are perfect to supply the power,")
    |> mes("especially we need Rune of the Darkness, and Bloody Rune.")
    |> mes("Perhaps, they were chosen because of their sealed dark power")
    |> mes("and bloody sticky power? That's just my guess, hahahaha!")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Once we successfully restore the helm's power,")
    |> mes("you are expected to purchase the helm from me.")
    |> mes("As I said earlier, I am not going to")
    |> mes("give away such a valuable thing with nothing in return.")
    |> mes("It will also demonstrate your qualification to become the helm's owner.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Basically, you have to bring me...")
    |> mes("Ah, there are so many things that you need to bring me.")
    |> mes("I suggest you to write down, and memorize them.")
    |> next()
    |> mes("Please bring me")
    |> mes("^FF00001 Sage Worm Card, 1Argiope Card,")
    |> mes("1 Dryad Card, 1 Wooden Golem Card,")
    |> mes("1 Bongun Card, 1 Pirate Skeleton Card,")
    |> mes("1 Marduk Card, 1 Hode Card,")
    |> mes("1 Elder Card, 1 Nightmare Terror Card,^000000")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("^FF00001,000 Rune of the Darkness,")
    |> mes("1,000 Bloody Rune,")
    |> mes("and the helm price, 10,000,000 zeny^000000.")
    |> next()
    |> discuss_price()
  end

  defp respect_refusal(ctx) do
    ctx
    |> mes("[Ghenirhemin]")
    |> mes("Haha, I understand that")
    |> mes("it is not an easy choice to make.")
    |> mes("Take your time, my friend.")
    |> mes("If you still don't want the helm, I respect your decision.")
    |> close()
  end

  defp greet(ctx) do
    if zeny(ctx) >= @price, do: offer_story(ctx), else: dismiss_poor(ctx)
  end

  defp offer_story(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("Hmm...you look like a poor-looking wanderer,")
      |> mes("but you seem to have an enormous amount of money with you.")
      |> mes("I guess that the old saying was right:")
      |> mes("''Don't judge a book by its cover.''")
      |> next()
      |> mes("[Ghenirhemin]")
      |> mes("You maybe understand my story.")
      |> mes("Would you like to listen to my long story?")
      |> mes("It may or may not be interesting to you,")
      |> mes("but I gurantee that it will never bore you in either way.")
      |> next()
      |> select(["Listen.", "Don't listen."])

    if choice == 1 do
      tell_story(ctx)
    else
      ctx
      |> mes("[Ghenirhemin]")
      |> mes("What a shame! However, I don't want to force you to")
      |> mes("do something that you don't want to do. Hahaha.")
      |> mes("Just remember, you just have made another choice for your life.")
      |> close()
    end
  end

  defp tell_story(ctx) do
    ctx
    |> mes("[Ghenirhemin]")
    |> mes("Good, let me introduce myself.")
    |> mes("My name is Ghenirhemin.")
    |> mes("I am no different than others,")
    |> mes("if I may speak of my only advantage,")
    |> mes("I have little more money than them. Hahaha.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("However, I did not earn my money,")
    |> mes("but I inherited the fortune from my ancestors,")
    |> mes("who were all gifted businessmen.")
    |> mes("I thank to him for handing over such great fortune.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("In fact, I am ashamed to tell you that")
    |> mes("I do not know what exactly my ancestors did")
    |> mes("to make this much fortune. Perhaps some would have held business,")
    |> mes("some others would have been great artists...")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Our family is just blessed enough to have")
    |> mes("such great ancestors, who brought wealth to their family.")
    |> mes("It would take me at least a week to list")
    |> mes("every single successful ancestor of mine.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("However, I like to tell you about one of my amazing ancestors,")
    |> mes("who has become our family hero.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Well, actually I do not know exactly")
    |> mes("what he did, but I know that")
    |> mes("he brought glory and fame")
    |> mes("to our family for the first time.")
    |> mes("However, since it has been so long, we do not have")
    |> mes("any document about him, so...")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("I clearly remember one thing about him though.")
    |> mes("He was the only human who was able to")
    |> mes("become close to the gods, and he demonstrated")
    |> mes("his godly power to bring light to us, humans.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("I don't know how he obtained the godly power,")
    |> mes("or how he could become close to the gods.")
    |> mes("I just remember these things because I was repeatedly told")
    |> mes("about his amazing story ever since I was born...")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("I can show you that I am not making things up.")
    |> mes("I told you that we do not have any document about him, right?")
    |> mes("However, there is something that I can show you.")
    |> mes("Now, take a look at this.")
    |> next()
    |> set_char_var(:moza_valkylie, 1)
    |> mes("[Ghenirhemin]")
    |> mes("See? This surely tells you that")
    |> mes("I am not making things up!")
    |> mes("This is what my ancestor used to use!")
    |> close()
  end

  defp dismiss_poor(ctx) do
    ctx
    |> mes("[Ghenirhemin]")
    |> mes("Everything has meaning and reason to exist in this world.")
    |> mes("You and I, we are destined to meet with each other today.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("Well...although I said that everything has meaning,")
    |> mes("unfortunately you are not interesting to me at all.")
    |> mes("Call me a money monger,")
    |> mes("but I like the rich.")
    |> next()
    |> mes("[Ghenirhemin]")
    |> mes("If you prove me that you are wealthy,")
    |> mes("I maybe change my mind, and become interested in you.")
    |> mes("But, I will decide whether or not I will be interested in you")
    |> mes("when you show me your money. Hahahaha!")
    |> close()
  end
end
