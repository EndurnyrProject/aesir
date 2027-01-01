defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2006Headgears.Chungwolmang do
  @moduledoc """
  Chungwolmang, a traditional mask craftsman in Payon who has run out of luck.

  ## Behavior

  - Takes a Four Leaf Clover, then 500 Log and 10 Elastic Band, before he works again
  - Explains the materials for the Hahoe Mask, Bride Mask and Mythical Lion Mask
  - Offers the first mask the player has all materials for, in the order Hahoe, Mythical Lion,
    Bride; the mask the player asked about earlier is not remembered, and declining the offer ends
    the conversation without trying the next one
  - Progress is kept in `moza_tal` and returns to 0 with the mask, so each mask needs a new clover

  ## Credits

  - Original from rAthena, authors and Contributors
    - DiviniaRO members
    - reddozen
    - Lupus
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "payon", x: 135, y: 320, dir: 3, sprite: 97, name: "Chungwolmang", scope: :shared}
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @recipes [
    {5176, [{7015, 20}, {952, 100}, {1028, 100}]},
    {5177, [{1048, 500}, {1053, 2}, {980, 1}]},
    {5169, [{1049, 20}, {1059, 500}, {1054, 2}, {1024, 100}]}
  ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :moza_tal, 0) do
      2 -> check_recipes(ctx)
      1 -> check_tools(ctx)
      _ -> seek_luck(ctx)
    end
  end

  defp check_recipes(ctx) do
    case Enum.find(@recipes, fn {_mask, materials} -> has_materials?(ctx, materials) end) do
      {mask, materials} -> offer_mask(ctx, mask, materials)
      nil -> repeat_materials(ctx)
    end
  end

  defp has_materials?(ctx, materials) do
    Enum.all?(materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp offer_mask(ctx, mask, materials) do
    name = Rathena.getitemname(mask)

    {ctx, choice} =
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Oh, you have brought everything")
      |> mes("to make a #{name}. Excellent.")
      |> mes("Please give me the materials. I will make the mask right away.")
      |> next()
      |> select(["Give him the items.", "Don't give him the items."])

    if choice == 1 do
      craft_mask(ctx, mask, name, materials)
    else
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Err? Don't you want #{name}?")
      |> mes("Alright then...coward.")
      |> close()
    end
  end

  defp craft_mask(ctx, mask, name, materials) do
    ctx
    |> mes("[Chungwolmang]")
    |> mes("Great, I like your unhesitating attitude!")
    |> mes("Alright then, I will make the mask as quickly as I can!")
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Thud Thud Thud Thud -")
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Fumble Fumble Fumble -")
    |> mes("- Thud Thud Thud Thud -")
    |> next()
    |> take_materials(materials)
    |> give_item(mask, 1)
    |> set_char_var(:moza_tal, 0)
    |> mes("[Chungwolmang]")
    |> mes("Wow, it was a piece of cake!")
    |> mes("You know, I am not an artisan only in title.")
    |> mes("Hahaha, here, take your #{name}.")
    |> mes("I hope that you will wear it with pride, hahaha!")
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("Aright, I need to take a rest")
    |> mes("until I have next customer. Hahaha, bye!")
    |> close()
  end

  defp take_materials(ctx, materials) do
    Enum.reduce(materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end

  defp repeat_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Well well, have you not gathered the materials yet?")
      |> mes("You'd better hurry because I can't wait so long!")
      |> mes("Wait, what mask did you ask me to make anyways?")
      |> next()
      |> select(["Hahoe Mask", "Bride Mask", "Mythical Lion Mask"])

    case choice do
      1 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Oh, yes, you want Hahoe Mask.")
        |> hahoe_materials()
        |> close()

      2 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Oh, yes, you want Bride Mask.")
        |> bride_materials()
        |> close()

      3 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Oh, yes, you want Mythical Lion Mask.")
        |> lion_materials()
        |> close()

      _ ->
        ctx
    end
  end

  defp hahoe_materials(ctx) do
    ctx
    |> mes("Then you need to bring... ^FF000020 Bookclip in Memory^000000,")
    |> mes("^FF0000100 Cactus Needle^000000, and")
    |> mes("^FF0000100 Mane^000000.")
    |> mes("Bring the exact amount of materials, then I will give you the mask right away.")
  end

  defp bride_materials(ctx) do
    ctx
    |> mes("Then you need to bring... ^FF000020 Skirt of Virgin^000000,")
    |> mes("^FF0000500 Fabric^000000, ^FF00002 Ancient Lips^000000,")
    |> mes("and ^FF0000100 Squid Ink^000000.")
    |> mes("Bring the exact amount of materials, then I will give you the mask right away.")
  end

  defp lion_materials(ctx) do
    ctx
    |> mes("Then you need to bring... ^FF0000500 Horrendous Hair^000000,")
    |> mes("^FF00002 Ancient Tooth^000000, and")
    |> mes("^FF00001 Orange Dyestuffs^000000.")
    |> mes("Bring the exact amount of materials, then I will give you the mask right away.")
  end

  defp check_tools(ctx) do
    if count_item(ctx, 7201) >= 500 and count_item(ctx, 7200) >= 10 do
      choose_mask(ctx)
    else
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Umm...the things that I've asked you were")
      |> mes("^FF0000500 Log^000000 and ^FF000010 Elastic Band^000000.")
      |> mes("Thanks in advance.")
      |> close()
    end
  end

  defp choose_mask(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Ah, Four Leaf Clover must bring me luck")
      |> mes("because you came back faster than I thought! Wow...")
      |> mes("Thank you so much, now I think that")
      |> mes("I have fortune on my side. Hahaha!")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("Alright! I will return your favor as I promised.")
      |> mes("I will tell you everything. In fact,")
      |> mes("I am a traditional mask craftsman.")
      |> mes("I am proud to tell you that no one can beat me")
      |> mes("in crafting traditional masks! Ahem!")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I had experienced emotional instability")
      |> mes("as well as had bad luck with everything due to various reasons.")
      |> mes("But, that's history now! I am back, hahahaha!")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I feel good, and I have fortune back to my side.")
      |> mes("I really appreciate you for helping me to feel better.")
      |> mes("In return, I am going to make you a traditional mask! Hahaha!")
      |> mes("You should be thankful for that I am offering you a great gift.")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("You know why? Because there is no one who can offer you")
      |> mes("such a valuable item except me.")
      |> mes("Anyhow, I can make 3 different masks:")
      |> mes("Hahoe Mask, Bride Mask and Mythical Lion Mask.")
      |> mes("Which one whould you like to have? Pick one.")
      |> next()
      |> select(["Hahoe Mask", "Bride Mask", "Mythical Lion Mask"])

    case choice do
      1 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Great, you want Hahoe Mask, eh? That's easy!")
        |> hahoe_materials()
        |> begin_commission()

      2 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Great, you want Bride Mask, eh? That's easy!")
        |> bride_materials()
        |> begin_commission()

      3 ->
        ctx
        |> mes("[Chungwolmang]")
        |> mes("Great, you want Mythical Lion Mask, eh? That's easy!")
        |> lion_materials()
        |> begin_commission()

      _ ->
        ctx
    end
  end

  defp begin_commission(ctx) do
    ctx
    |> delitem(7201, 500)
    |> delitem(7200, 10)
    |> set_char_var(:moza_tal, 2)
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("...Why are you eyeing at me?")
    |> mes("What, did you expect me to make the mask for free?")
    |> mes("If you did, you must think of it this way.")
    |> mes("My term of payback is to use my skills,")
    |> mes("and let you have my precious mask,")
    |> mes("not making the mask for you at free of charge, understood?")
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("At least I am not charging you with service fee, am I?")
    |> mes("Just bring me the materials, I will do my best")
    |> mes("to make an incredible mask for you!")
    |> next()
    |> mes("[Chungwolmang]")
    |> mes("In the meantime, I am going to prepare")
    |> mes("the work by using these Log and Elastic Band.")
    |> mes("So come back as soon as you can, okay?")
    |> close()
  end

  defp seek_luck(ctx) do
    if count_item(ctx, 706) > 0 do
      request_clover(ctx)
    else
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Arrrgghhh... I neeed... I need...")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I want to be lucky! Someone, please bring me luck!")
      |> mes("I am not asking too much! I need one thing!")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I need a ^FF0000Four Leaf Clover^000000!")
      |> mes("Somebody, please bring me a Four Leaf Clover!")
      |> close()
    end
  end

  defp request_clover(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Ah...! Hey! I can tell something unique about you.")
      |> mes("Do you have a Four Leaf Clover by any chance?")
      |> mes("Do you mind if I ask you to give me the clover?")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I am not asking you to give it to me for free.")
      |> mes("Although I can't gurantee it,")
      |> mes("I will be able to pay back your favor sooner or later.")
      |> mes("So, can I take it?")
      |> next()
      |> select(["Sure.", "No, you can't."])

    if choice == 1 do
      ctx
      |> mes("[Chungwolmang]")
      |> mes("Oh! Thank you so much!")
      |> mes("Muhahahahahaha! Now I will become a lucky guy!")
      |> mes("With the clover, fortune will be on my side again!")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("Oh, right! I almost forgot.")
      |> mes("I promised you to pay back your favor, right?")
      |> mes("I know that this might sound selfish,")
      |> mes("but, hey, can you do me one more favor?")
      |> mes("Since you did me a favor already,")
      |> mes("I don't think that it would be")
      |> mes("that hard for you to help me one more time?")
      |> mes("Please, show me your generosity~")
      |> next()
      |> mes("[Chungwolmang]")
      |> mes("I need... ^FF0000500 Log^000000 and")
      |> mes("^FF000010 Elastic Band^000000.")
      |> mes("Will you be so kind to bring them to me?")
      |> mes("In fact, I can't pay you back unless I have them.")
      |> next()
      |> delitem(706, 1)
      |> set_char_var(:moza_tal, 1)
      |> mes("[Chungwolmang]")
      |> mes("You want me to pay you back, don't you?")
      |> mes("So, please bring them to me, please~")
      |> close()
    else
      ctx
      |> mes("[Chungwolmang]")
      |> mes("I see... Well, it is not easy to give away the lucky charm")
      |> mes("to a stranger without a second thought.")
      |> mes("...Haha, but that doesn't make me stop being upset.")
      |> mes("How dare you to refuse my request? Hah!")
      |> close()
    end
  end
end
