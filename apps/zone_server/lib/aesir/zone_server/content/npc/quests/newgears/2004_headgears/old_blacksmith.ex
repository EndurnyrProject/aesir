defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.OldBlacksmith do
  @moduledoc """
  Hatbyr Mhore, a travelling Blacksmith in Juno, merges Elven Ears with a pair of wings.

  ## Behavior

  - Makes Angel Wing Ears from an Angel Wing, Elven Ears and 20,000 zeny.
  - Makes Devil Wing Ears from an Evil Wing, Elven Ears and 20,000 zeny.
  - Offers the headgear that matches the wing the player carries, preferring the Angel Wing, and
    also takes orders for the other one.
  - Needs 200 weight free before he starts.
  - Explains the recipes to players without Elven Ears and a wing.
  - Turns away players who cannot carry another item.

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
        map: "yuno",
        x: 241,
        y: 52,
        dir: 3,
        sprite: 813,
        name: "Old Blacksmith",
        scope: :shared,
        unique_name: "Old Blacksmith#hgear"
      }
    ]

  @angel_wing 2254
  @evil_wing 2255
  @elven_ears 2286

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    if checkweight(ctx, [{1201, 1}]) == 0, do: overweight(ctx), else: introduce(ctx)
  end

  defp overweight(ctx) do
    ctx
    |> mes("- Wait a minute! -")
    |> mes("- Currently you're carrying -")
    |> mes("- too many items with you. -")
    |> mes("- Please try again after -")
    |> mes("- you put some items into Kafra Storage. -")
    |> close()
  end

  defp introduce(ctx) do
    ctx =
      ctx
      |> mes("[Skillful Looking Artisan]")
      |> mes("Aha~")
      |> mes("You must really like to travel! You're certainly not from around here.")
      |> next()
      |> mes("[Skillful Looking Artisan]")
      |> mes("Allow me to introduce myself. My name is Hatbyr Mhore, a travelling Blacksmith.")
      |> next()

    cond do
      has_wing_and_ears?(ctx, @angel_wing) -> offer_angel_ears(ctx)
      has_wing_and_ears?(ctx, @evil_wing) -> offer_devil_ears(ctx)
      true -> share_idea(ctx)
    end
  end

  defp offer_angel_ears(ctx) do
    {ctx, choice} =
      ctx
      |> admire_materials("Angel Wing")
      |> select([
        "Umm, let me think.",
        "Okay, make it for me then.",
        "Can you make it with an Evil Wing..?"
      ])

    case choice do
      1 -> lament_hesitation(ctx)
      2 -> order_angel_ears(ctx)
      3 -> order_devil_ears_instead(ctx)
      _ -> ctx
    end
  end

  defp offer_devil_ears(ctx) do
    {ctx, choice} =
      ctx
      |> admire_materials("Evil Wing")
      |> select([
        "Umm, let me think.",
        "Okay, make it for me then.",
        "Can you make it with an Angel Wing..?"
      ])

    case choice do
      1 -> lament_hesitation(ctx)
      2 -> order_devil_ears(ctx)
      3 -> order_angel_ears_instead(ctx)
      _ -> ctx
    end
  end

  defp admire_materials(ctx, wing) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Oh? It seems that you're carrying some valuable stuff with you.")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "Hmm, if you like, I could make you something truly amazing with that ^4d4dff#{wing}^000000 and ^4d4dffElven Ears^000000 that you have."
    )
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes("How does that sound?")
    |> mes(
      "Oh, and don't you worry about my skill! I'm pretty well known among Blacksmiths for my talent, and my knack of making great things out of junk."
    )
    |> next()
  end

  defp lament_hesitation(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "Huh. What's to think about?! I was gonna use all of my skill to create something special for you. Ah well..."
    )
    |> close()
  end

  defp order_angel_ears(ctx) do
    {ctx, choice} =
      ctx
      |> quote_price("Angel Wing")
      |> warn_about_upgrades()
      |> ask_if_ready()

    cond do
      choice != 1 ->
        ctx |> postpone() |> enjoy_view()

      overloaded?(ctx) ->
        scold_overloaded(ctx)

      can_craft?(ctx, @angel_wing) ->
        ctx
        |> mes("[Hatbyr Mhore]")
        |> start_groove()
        |> mes("[Hatbyr Mhore]")
        |> mes("There you go, buddy.")
        |> mes("I am proud to say this is my masterpiece. Please take this item. I call it...")
        |> mes("'Angel Wing Ears!'")
        |> deliver_angel_ears()

      true ->
        list_missing_materials(ctx, "Angel Wing")
    end
  end

  defp order_devil_ears_instead(ctx) do
    {ctx, choice} =
      ctx
      |> quote_other_wing("Evil Wing", "Okay then, I will need...?")
      |> warn_about_upgrades()
      |> ask_if_ready()

    cond do
      choice != 1 ->
        ctx |> postpone() |> enjoy_view()

      overloaded?(ctx) ->
        scold_overloaded(ctx)

      can_craft?(ctx, @evil_wing) ->
        ctx
        |> mes("[Hatbyr Mhore]")
        |> mes("Alright, it's time to roll!")
        |> specialeffect(:repairweapon)
        |> next()
        |> mes("[Hatbyr Mhore]")
        |> mes(
          "There you go, buddy. I am proud to say this is my masterpiece. I call it... 'Devil Wing Ears!'"
        )
        |> deliver_devil_ears()

      true ->
        ctx
        |> mes("[Hatbyr Mhore]")
        |> mes(
          "I'm sorry buddy, but I can't make this item without the stuff I need. Remember I need 1 Devil Wing, 1 Elven Ears and 20,000 zeny."
        )
        |> close()
    end
  end

  defp order_devil_ears(ctx) do
    {ctx, choice} =
      ctx
      |> quote_price("Devil Wing")
      |> mes("[Hatbyr Mhore]")
      |> mes(
        "I don't care how many times you've upgraded the items you brought, but please ^4d4dff carry only items that you need to create this item. I can't mess up my artwork because of some mistake you might make. ^000000"
      )
      |> next()
      |> ask_if_ready()

    cond do
      choice != 1 ->
        ctx |> postpone() |> enjoy_view()

      overloaded?(ctx) ->
        ask_about_baggage(ctx)

      can_craft?(ctx, @evil_wing) ->
        ctx
        |> mes("[Hatbyr Mhore]")
        |> start_groove()
        |> mes("[Hatbyr Mhore]")
        |> mes("There you go, buddy.")
        |> mes(
          "I am proud to say this is my masterpiece. Please take this item. I call it... 'Devil Wing Ears!'"
        )
        |> deliver_devil_ears()

      true ->
        list_missing_materials(ctx, "Devil Wing")
    end
  end

  defp order_angel_ears_instead(ctx) do
    {ctx, choice} =
      ctx
      |> quote_other_wing("Angel Wing", "Okay then, then I'll need...")
      |> warn_about_upgrades()
      |> ask_if_ready()

    cond do
      choice != 1 ->
        ctx |> postpone() |> mes(" ") |> enjoy_view()

      overloaded?(ctx) ->
        ask_about_baggage(ctx)

      can_craft?(ctx, @angel_wing) ->
        ctx
        |> start_groove()
        |> mes("[Hatbyr Mhore]")
        |> mes("There you go, buddy.")
        |> mes(
          "I am proud to say this is my masterpiece. Please take this item. I call it... 'Angel Wing Ears!'"
        )
        |> deliver_angel_ears()

      true ->
        list_missing_materials(ctx, "Angel Wing")
    end
  end

  defp quote_price(ctx, wing) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Aha~ Good good good.")
    |> mes("Let's see let's see...")
    |> mes("1 #{wing}")
    |> mes("1 Elven Ears...")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes("Some other crap and")
    |> mes("...20,000 zeny.")
    |> mes(
      "I must say this is a very cheap price to pay for such a great item. But before I start, I should tell you..."
    )
    |> next()
  end

  defp quote_other_wing(ctx, wing, request) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Of course, I can make an item")
    |> mes("out of an #{wing} as well!")
    |> mes("That sort of thing is simple for me!")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(request)
    |> mes("1 #{wing},")
    |> mes("1 Elven Ears,")
    |> mes("...and 20,000 zeny.")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "I must say this is a very cheap price considering the item I will make for you. But before I start, I should tell you..."
    )
    |> next()
  end

  defp warn_about_upgrades(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "I don't care how many times you've upgraded the items you brought, but please ^4d4dff carry only items that you need to create this item.^000000 I can't mess up my artwork because of some mistake you might make."
    )
    |> next()
  end

  defp ask_if_ready(ctx),
    do: select(ctx, ["I am ready.", "Okay, let me go store my other items first."])

  defp postpone(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("No problem.")
    |> mes("Come back anytime you want.")
  end

  defp enjoy_view(ctx),
    do: ctx |> mes("I'll just be here enjoying the view.") |> close()

  defp overloaded?(ctx), do: max_weight(ctx) - weight(ctx) < 2000

  defp scold_overloaded(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Ouch...!")
    |> mes(
      "Why are you carrying so many items with you? Leave all your extra baggage somewhere else and come back."
    )
    |> close()
  end

  defp ask_about_baggage(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Ouch, why are you carrying")
    |> mes("so many items with you?")
    |> mes("Leave all your extra baggage somewhere else and come back.")
    |> close()
  end

  defp has_wing_and_ears?(ctx, wing),
    do: count_item(ctx, wing) > 0 and count_item(ctx, @elven_ears) > 0

  defp can_craft?(ctx, wing), do: has_wing_and_ears?(ctx, wing) and zeny(ctx) >= 20_000

  defp start_groove(ctx) do
    ctx
    |> mes("Alright...")
    |> mes("Let's get a groove on!")
    |> specialeffect(:repairweapon)
    |> next()
  end

  defp deliver_angel_ears(ctx) do
    ctx
    |> take_payment(@angel_wing)
    |> give_item(5074, 1)
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "There's no doubt that you'll be the talk of the town sporting these fashionable things."
    )
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "The glamour of an angel and the cuteness of Elven Ears is almost too much goodness for one headgear~!"
    )
    |> close()
  end

  defp deliver_devil_ears(ctx) do
    ctx
    |> take_payment(@evil_wing)
    |> give_item(5068, 1)
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "You'll be wowing everyone on the streets with your fashionable new look that says 'It feels so good to be so bad.' Glad to be of service~!"
    )
    |> close()
  end

  defp take_payment(ctx, wing),
    do: ctx |> delitem(wing, 1) |> delitem(@elven_ears, 1) |> pay_zeny(20_000)

  defp list_missing_materials(ctx, wing) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes(
      "I'm sorry buddy, but I can't make this item without having the things I need. Remember, I need 1 #{wing}, 1 Elven Ears and 20,000 zeny."
    )
    |> close()
  end

  defp share_idea(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hatbyr Mhore]")
      |> mes(
        "I happened to come to Juno while I was traveling around the world. Being someplace up in the clouds makes me a little nervous, but still, the scenery looks great from up here."
      )
      |> next()
      |> mes("[Hatbyr Mhore]")
      |> mes(
        "Although I really enjoy traveling more than staying in my shop, I'm still a Blacksmith at heart and I always gotta be making something. It's been a while since I've made my last creation..."
      )
      |> next()
      |> mes("[Hatbyr Mhore]")
      |> mes("Hmm...")
      |> mes("If I had some materials, I think I could put together some pretty amazing stuff.")
      |> next()
      |> mes("[Hatbyr Mhore]")
      |> mes("If by any chance, you have an Angel Wing or Evil Wing, and")
      |> mes("Elven Ears, would you give me a chance to smith something?")
      |> next()
      |> mes("[Hatbyr Mhore]")
      |> mes("I was thinking...")
      |> mes("Elven Ears are great...")
      |> mes(
        "And everyone loves Angel Wing or Devil Wing. Wouldn't it be totally fab if I could combine the Elven Ears with one of the wings?!"
      )
      |> next()
      |> select(["Give me more information.", "Yeah, I will think about it."])

    if choice == 1 do
      explain_recipes(ctx)
    else
      ctx
      |> mes("[Hatbyr Mhore]")
      |> mes("No problem.")
      |> mes(
        "I'm always here at this scenic spot so I can enjoy the view. Just come back whenever you feel like it."
      )
      |> close()
    end
  end

  defp explain_recipes(ctx) do
    ctx
    |> mes("[Hatbyr Mhore]")
    |> mes("Oh, right.")
    |> mes("Let me tell")
    |> mes("you exactly I need.")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes("For creating Angel Wing Ears, I need 1 ^4d4dffAngel Wing^000000,")
    |> mes("1 ^4d4dffElven Ears^000000 and")
    |> mes("^4d4dff20,000 zeny^000000.")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes("For creating Devil Wing Ears,")
    |> mes("I need 1 ^4d4dffDevil Wing^000000,")
    |> mes("1 ^4d4dffElven Ears^000000 and")
    |> mes("^4d4dff20,000 zeny^000000.")
    |> next()
    |> mes("[Hatbyr Mhore]")
    |> mes("Come back anytime when you have those materials.")
    |> mes(
      "I will let you have either the elegance of an angel or the charisma of a demon with the wearables only I can craft."
    )
    |> close()
  end
end
