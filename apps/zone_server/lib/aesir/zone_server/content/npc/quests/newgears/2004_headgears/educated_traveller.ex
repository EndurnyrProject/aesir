defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.EducatedTraveller do
  @moduledoc """
  Lee Hester makes animal hats for travelers who carry a Claw of Desert Wolf.

  ## Behavior

  - Chats about the desert until the player carries a Claw of Desert Wolf.
  - Makes the Drooping Cat, Smokie Leaf, Lazy Smokie, or Blue Fish hat when the player has its
    materials, and keeps the claw as well.
  - Explains the chosen hat and its materials when any of them are missing.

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
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "morocc",
        x: 273,
        y: 79,
        dir: 4,
        sprite: 99,
        name: "Educated Traveller",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      max_weight(ctx) - weight(ctx) < 5000 or checkweight(ctx, [{1201, 1}]) == 0 ->
        ctx
        |> mes("- Wait a minute! -")
        |> mes("- Currently you're over weight -")
        |> mes("- to receive more items from this NPC. -")
        |> mes("- Please try again after -")
        |> mes("- you put some items into Kafra Storage. -")
        |> close()

      count_item(ctx, 7030) > 0 ->
        offer_hats(ctx)

      true ->
        ctx
        |> mes("[Lee Hester]")
        |> mes("Isn't it such")
        |> mes("a beautiful day")
        |> mes("today?")
        |> next()
        |> mes("[Lee Hester]")
        |> mes("Beautiful...")
        |> mes("But insanely hot.")
        |> mes("I live here, I should know. Still, nothing can beat the Morocc sunset.")
        |> next()
        |> mes("[Lee Hester]")
        |> mes(
          "It's amazing how so many different animals can live in the desert. I've been spending some time researching the ways of animals, reading books in the Juno Library..."
        )
        |> next()
        |> mes("[Lee Hester]")
        |> mes("Trying to figure out the Animal Kingdom's secrets of dealing with the heat.")
        |> next()
        |> mes("[Lee Hester]")
        |> mes(
          "I hope you're having a good time here in Morocc. If you ever question the special abilities of animals, just think of the majestic Desert Wolf that's able to thrive in the harsh Morocc deserts."
        )
        |> emotion(:wrap)
        |> close()
    end
  end

  defp offer_hats(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Lee Hester]")
      |> mes("Hm...?")
      |> mes("What's that")
      |> mes("you have on you?")
      |> mes("Ah, a Claw of Desert Wolf~!")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "You can only get one of those if you've been traveling for a long time in the desert. I guess someone like you also appreciates the beauty of my homeland."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("Ahahaha~")
      |> mes(
        "If you've spent enough time in the Morocc desert, I'm sure you also appreciate the value of a high quality hat to beat the heat."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "Tell you what. I've learned a lot studying about animals, so if you give me the right materials, I'll make you a ^3355FFtruly great hat^000000."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("Just remember...")
      |> mes(
        "If you give me any equipment compounded with cards or with upgrades, ^ff0000any upgraded abilities and cards in those items will be lost after I make something out of them.^000000 So, please keep that in mind."
      )
      |> next()
      |> select(["Drooping Cat", "Smokie Leaf", "Lazy Smokie", "Blue Fish", "That's... okay."])

    case choice do
      1 ->
        drooping_cat(ctx)

      2 ->
        smokie_leaf(ctx)

      3 ->
        lazy_smokie(ctx)

      4 ->
        blue_fish(ctx)

      5 ->
        ctx
        |> mes("[Lee Hester]")
        |> mes("Oh... I see.")
        |> mes(
          "I'm a little disappointed, but you probably already have a nice hat to keep the sun out of your eyes. Well, if you change your mind, I'll be here."
        )
        |> close()

      _ ->
        ctx
    end
  end

  defp drooping_cat(ctx) do
    if count_item(ctx, 2233) > 0 and count_item(ctx, 983) > 0 and count_item(ctx, 7206) > 299 do
      ctx
      |> mes("[Lee Hester]")
      |> mes("Ah...")
      |> mes("You brought everything.")
      |> mes("Excellent! Okay, give me some time to create the 'Drooping Cat.'")
      |> next()
      |> scratching_noises()
      |> reassure()
      |> finishing_noises("*Chikachikachoom*")
      |> present_hat("Drooping Cat")
      |> delitem(2233, 1)
      |> delitem(983, 1)
      |> delitem(7206, 300)
      |> delitem(7030, 1)
      |> give_item(5058, 1)
      |> emotion(:delight)
      |> close()
    else
      ctx
      |> mes("[Lee Hester]")
      |> mes("Why don't I make you...")
      |> mes("a 'Drooping Cat?'")
      |> mes("Having a cat for a hat makes a certain sort of sense if you'll just hear me out...")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "At the Juno Library, I read in this issue of 'Funtime Kid Science' that all cats, whether they're wild or domesticated, are hunters that have mastered the art of saving their energy."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "After investing many hours napping in the sun, they've developed the perfect position to nap in any place and in any condition: the lazy feline droop."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "It's impossible for humans to even imitate this special feline skill without the inspiration from this hat!"
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "And even if you don't manage to copy the napping cat droop, at least this'll keep the sun off the top of your head, if not out of your eyes."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("The items I need are...")
      |> mes("1 ^ff0000slotted Circlet^000000,")
      |> mes("1 ^ff0000Black Dyestuffs^000000")
      |> mes("and 300 ^ff0000Black Cat Doll^000000.")
      |> next()
      |> mes("[Lee Hester]")
      |> mes("I will make a Drooping Cat right away when you bring all of those items.")
      |> close()
    end
  end

  defp smokie_leaf(ctx) do
    if count_item(ctx, 945) > 599 do
      ctx
      |> mes("[Lee Hester]")
      |> mes("Ah...")
      |> mes("You brought everything.")
      |> mes("Excellent! Okay, give me some time to put this 'Smokie Leaf' together.")
      |> next()
      |> scratching_noises()
      |> reassure()
      |> mes(".........")
      |> next()
      |> finishing_noises("*P-peeeeeeeeep*")
      |> present_hat("Smokie Leaf")
      |> delitem(945, 600)
      |> delitem(7030, 1)
      |> give_item(5064, 1)
      |> emotion(:surprise)
      |> close()
    else
      ctx
      |> mes("[Lee Hester]")
      |> mes("How about...")
      |> mes("a 'Smokie Leaf?'")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I know, I know, wearing a big ol' Leaf on top of your head sounds impractical. But, it makes a certain sort of sense if you'll just hear me out."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "Do you ever notice how on a hot day, you feel a lot cooler when you wear white, but you're a lot warmer when you wear black?"
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "After some intense thinking, and reading some 'Funtime Kid Science' magazines in Juno, I realized that the color black absorbs sunlight and heat, and that the color white reflects it."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("So...")
      |> mes(
        "What happens if you're wearing no colors? If my ^333333*ahem*^000000 hypothesis is correct, you wouldn't feel any heat if you were invisible!"
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "That's why I've created this Racoon Leaf, in an attempt to imitate Smokie's uncanny invisibility powers."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("It...")
      |> mes(
        "I haven't gotten it to work the way I want to yet. But it's a big leaf! It'll offer some shade."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("All I need to make this is...")
      |> mes("600 ^ff0000Raccoon Leaf^000000.")
      |> mes("It's weird, but I need a whole lot of little leaves to make a big one.")
      |> close()
    end
  end

  defp lazy_smokie(ctx) do
    if count_item(ctx, 1026) > 999 and count_item(ctx, 7065) > 99 and count_item(ctx, 945) > 9 do
      ctx
      |> mes("[Lee Hester]")
      |> mes("Ah....")
      |> mes("You brought everything.")
      |> mes("Excellent! Okay, give me some time to create the 'Lazy Smokie' hat.")
      |> mes("....")
      |> next()
      |> scratching_noises()
      |> next()
      |> reassure()
      |> mes(".........")
      |> next()
      |> finishing_noises("*Glunk.*")
      |> present_hat("Lazy Smokie")
      |> delitem(1026, 1000)
      |> delitem(7065, 100)
      |> delitem(945, 10)
      |> delitem(7030, 1)
      |> give_item(5084, 1)
      |> emotion(:smile)
      |> close()
    else
      ctx
      |> mes("[Lee Hester]")
      |> mes("Why don't I make...")
      |> mes("a 'Lazy Smokie?'")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I know, I know, having a Racoon on your head sounds ridiculous, but it makes a certain sort of sense if you'll just hear me out."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "So I learned from an issue of 'Funtime Kid Science' at Juno Library that different colors absorb or reflect sunlight."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "Wearing one color makes you feel warmer, and another makes you feel cooler on a hot day."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("So I was thinking...")
      |> mes("What if I had no colors?")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "And, as we all know, you wear no colors if you're invisible, or when you're completely nude. I've already conducted my nudity experiment with sad and pitiable results..."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "So now I'm experimenting with invisibility. I've tried using a human sized Smokie Leaf to become invisible, but it didn't really work yet. So I got to thinking..."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "If I somehow connected a Smokie to me, would I become invisible when he becomes invisible?"
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I haven't been able to try it yet, because Smokies are pretty heavy and I've got to build up my neck muscles before I can strap a Smokie to my head."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "So of course I need a practice Smokie to wear on my head before I'm ready for the real thing."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("And that was how I invented the 'Lazy Smokie' hat.")
      |> next()
      |> mes("[Lee Hester]")
      |> mes("The items I need are...")
      |> mes("1000 ^ff0000Acorn^000000,")
      |> mes("100 ^ff0000Sea-Otter Fur^000000 and")
      |> mes("10 ^ff0000Raccoon Leaf^000000.")
      |> close()
    end
  end

  defp blue_fish(ctx) do
    if count_item(ctx, 624) > 0 and count_item(ctx, 959) > 299 and count_item(ctx, 551) > 49 and
         count_item(ctx, 1023) > 0 and count_item(ctx, 938) > 99 do
      ctx
      |> mes("[Lee Hester]")
      |> mes("Ah...")
      |> mes("You brought everything.")
      |> mes(
        "Excellent! Okay, give me some time to create the 'Blue Fish' hat out of all this fish."
      )
      |> next()
      |> scratching_noises()
      |> reassure()
      |> finishing_noises("*Wataaaaa~!*")
      |> present_hat("Blue Fish")
      |> delitem(624, 1)
      |> delitem(959, 300)
      |> delitem(551, 50)
      |> delitem(1023, 1)
      |> delitem(938, 100)
      |> delitem(7030, 1)
      |> give_item(5065, 1)
      |> emotion(:aha)
      |> close()
    else
      ctx
      |> mes("[Lee Hester]")
      |> mes("Ah! I got it!")
      |> mes("How about I make you...")
      |> mes("a 'Blue Fish' hat?")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I know putting a Fish on top of your head doesn't sound like the best idea, but it makes a certain sort of sense if you'll just hear me out."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "So I was reading some issues of 'Funtime Kid Science' at the Juno Library, and read about animals that take naps under the sun when they feel really hot."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(" So then I thought...")
      |> mes("Animals that don't take naps under the sun must never feel hot?")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I decided to make a hat of that one perfect beast that was immune to the sun, never having to succumb its power."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "I set to work immediately, listing all the animals I know that don't take naps in the sun. Then, I removed any animals from the list that I didn't like, especially the ones with really long names."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("Finally, I had only three creatures on my list: the Emu, the Giraffe and the Fish.")
      |> next()
      |> mes("[Lee Hester]")
      |> mes(
        "First, I removed Emu, because everyone kept telling me I was spelling it wrong. And as everyone knows, a Giraffe hat would just look ridiculous. So, of course, I chose the Fish."
      )
      |> next()
      |> mes("[Lee Hester]")
      |> mes("And that, my friend, was how I invented the 'Blue Fish' hat.")
      |> next()
      |> mes("[Lee Hester]")
      |> mes("The items I need are...")
      |> mes("^ff00001 Rotten Fish,")
      |> mes("300 Stinky Scale,")
      |> mes("50 Sushi,")
      |> mes("1 Fish Tail^000000 and")
      |> mes("^ff0000100 Sticky Mucus^000000.")
      |> close()
    end
  end

  defp scratching_noises(ctx) do
    ctx
    |> mes("*Scratch scratch...*")
    |> next()
    |> mes("*Scratch scratch...*")
    |> mes("*Tap tap...*")
    |> next()
    |> mes("*Scratch scratch...*")
    |> mes("*Tap tap...*")
    |> mes("*Scratch scratch...*")
    |> next()
    |> mes("^3355FFHmm...")
    |> mes("Those don't sound like hat-making noises...^000000")
    |> next()
  end

  defp reassure(ctx) do
    ctx
    |> mes("[Lee Hester]")
    |> mes("Oh, don't worry. It's almost done.")
    |> next()
  end

  defp finishing_noises(ctx, last_noise) do
    ctx
    |> mes("*Swish swish...*")
    |> next()
    |> mes("*Swish swish...*")
    |> mes("*Chomp chomp...*")
    |> next()
    |> mes("*Swish swish...*")
    |> mes("*Chomp chomp...*")
    |> mes(last_noise)
    |> next()
  end

  defp present_hat(ctx, hat) do
    ctx
    |> mes("[Lee Hester]")
    |> mes("There you go. *Phew~*")
    |> mes(
      "Your own '#{hat}' hat, powered by a scientific principle! Also, would you mind if I keep that Desert Wolf Claw? Heh heh, thanks~"
    )
  end
end
