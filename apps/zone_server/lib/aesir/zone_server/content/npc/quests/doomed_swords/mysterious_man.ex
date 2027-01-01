defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwords.MysteriousMan do
  @moduledoc """
  A reclusive blacksmith forges Mysteltainn, Grimtooth, and Executioner on commission.

  ## Behavior

  - Turns away overloaded players and anyone who has not learned about his trade.
  - Accepts an order for a sword once the player has heard its rumor, and lists its materials.
  - Exchanges the materials for the ordered sword. Orders stay recorded, so a sword can be forged
    again.
  - Requires an Emperium for every sword but keeps it only for Mysteltainn and Grimtooth.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Lupus

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Fixed the Executioner order taken after another order: the original
    `set dmdswrd_Q2,dmdswrd_Q2 | 4` only repeated the rumor the branch had just checked, so the
    sword could never be forged. It now records the order with 32, as the first-order branch does
    and the forging check expects.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "pay_fild08",
        x: 218,
        y: 283,
        dir: 2,
        sprite: 89,
        name: "Mysterious Man",
        scope: :shared,
        unique_name: "Mysterious Man#magum"
      }
    ]

  @mysteltainn_rumor 1
  @grimtooth_rumor 2
  @executioner_rumor 4
  @mysteltainn_order 8
  @grimtooth_order 16
  @executioner_order 32
  @any_rumor_or_order 63

  @impl true
  def on_talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("[Mysterious Man]")
      |> mes("Hold it.")
      |> mes("You're carrying")
      |> mes("far too many items")
      |> mes("with you. Speak to me")
      |> mes("after you've placed your")
      |> mes("goods into Kafra Storage.")
      |> close()
    else
      case get_char_var(ctx, :event_magum, 0) do
        0 -> if recorded?(ctx, @any_rumor_or_order), do: deny_swords(ctx), else: scold(ctx)
        1 -> admit_trade(ctx)
        5 -> offer_first_order(ctx)
        6 -> review_orders(ctx)
        _ -> ctx
      end
    end
  end

  defp recorded?(ctx, flags), do: :erlang.band(get_char_var(ctx, :dmdswrd_Q2, 0), flags) != 0

  defp record(ctx, flag) do
    recorded = get_char_var(ctx, :dmdswrd_Q2, 0)
    set_char_var(ctx, :dmdswrd_Q2, :erlang.bor(recorded, flag))
  end

  defp confront(ctx, speaker) do
    ctx
    |> mes(speaker)
    |> mes("Well...?")
    |> mes("What the hell")
    |> mes("are you looking at?")
    |> next()
  end

  defp deny_swords(ctx) do
    {ctx, choice} =
      ctx
      |> confront("[Mysterious Man]")
      |> select(["Have you heard of the Doomed Swords?", "I... I..."])

    if choice == 1 do
      ctx
      |> mes("[Mysterious Man]")
      |> mes("...!")
      |> mes("How the hell would")
      |> mes("I know about that?")
      |> mes("Leave me alone!")
      |> close()
    else
      ctx
      |> mes("[Mysterious Man]")
      |> mes("...")
      |> next()
      |> mes("[Mysterious Man]")
      |> mes("...")
      |> mes("......")
      |> next()
      |> mes("[Mysterious Man]")
      |> mes("Get lost.")
      |> close()
    end
  end

  defp scold(ctx) do
    {ctx, choice} =
      ctx
      |> confront("[Mysterious Man]")
      |> select(["Um, er...", "Nothing, sir."])

    if choice == 1 do
      ctx
      |> mes("[Mysterious Man]")
      |> mes("What...?!")
      |> next()
      |> mes("^3355FFThis guy is")
      |> mes("really intimidating!^000000")
      |> close()
    else
      ctx
      |> mes("[Mysterious Man]")
      |> mes("Nothing, huh?")
      |> mes("Well, right now, I'm")
      |> mes("looking at a bothersome")
      |> mes("adventurer! Get outta here")
      |> mes("and leave me the hell alone!")
      |> close()
    end
  end

  defp admit_trade(ctx) do
    {ctx, choice} =
      ctx
      |> confront("[Mysterious Man]")
      |> select(["Do you happen to be a blacksmith?", "No-Nothing!"])

    if choice == 1 do
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Hmpf. So you're not")
      |> mes("a total fool after all. Yes,")
      |> mes("I used to do smithing, but")
      |> mes("I don't do the simple work")
      |> mes("that most Blacksmiths")
      |> mes("can do nowadays...")
      |> close()
    else
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("...")
      |> mes("......")
      |> next()
      |> mes("[Mysterious Blacksmith]")
      |> mes("Get outta my sight.")
      |> close()
    end
  end

  defp offer_first_order(ctx) do
    {ctx, choice} =
      ctx
      |> confront("[Mysterious Blacksmith]")
      |> select(["I want you to make me a Doomed Sword.", "Er, nothing!"])

    if choice == 1, do: choose_first_order(ctx), else: close(ctx)
  end

  defp choose_first_order(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Hm. I don't know where")
      |> mes("the hell you may have heard")
      |> mes("of me, but I guess one of you")
      |> mes("adventurers would find me soon")
      |> mes("enough. Now, which doomed")
      |> mes("sword did you wish to possess?")
      |> next()
      |> select(["Mysteltainn.", "Grimtooth.", "Executioner.", "I ch-changed my mind!"])

    case choice do
      1 -> first_mysteltainn_order(ctx)
      2 -> first_grimtooth_order(ctx)
      3 -> first_executioner_order(ctx)
      4 -> dismiss_change_of_mind(ctx)
      _ -> ctx
    end
  end

  defp first_mysteltainn_order(ctx) do
    if recorded?(ctx, @mysteltainn_rumor) do
      ctx
      |> explain_mysteltainn()
      |> record(@mysteltainn_order)
      |> set_char_var(:event_magum, 6)
      |> close()
    else
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Just by looking at you,")
      |> mes("I can tell that you don't know")
      |> mes("enough about the Mysteltainn")
      |> mes("to fully understand all of the")
      |> mes("risks that come with wielding that sword. Yes, you're too green.")
      |> next()
      |> mes("[Mysterious Blacksmith]")
      |> mes("I can't take the risk")
      |> mes("of creating that accursed")
      |> mes("sword for you if you haven't")
      |> mes("learned enough about it to")
      |> mes("be fully prepared for any of")
      |> mes("the consequences...")
      |> close()
    end
  end

  defp first_grimtooth_order(ctx) do
    if recorded?(ctx, @grimtooth_rumor) do
      ctx
      |> explain_grimtooth()
      |> record(@grimtooth_order)
      |> set_char_var(:event_magum, 6)
      |> close()
    else
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Hmpf. You don't really")
      |> mes("know what you're asking")
      |> mes("for, do you? I won't create")
      |> mes("that kind of weapon for any")
      |> mes("ignorant fool. Learn more about")
      |> mes("Grimtooth before you ask again!")
      |> close()
    end
  end

  defp first_executioner_order(ctx) do
    if recorded?(ctx, @executioner_rumor) do
      ctx
      |> explain_executioner()
      |> record(@executioner_order)
      |> set_char_var(:event_magum, 6)
      |> close()
    else
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Do you even know what")
      |> mes("you are asking of me...?")
      |> mes("Fool! Go and learn more")
      |> mes("about the Executioner! Then,")
      |> mes("maybe you'll understand how")
      |> mes("dangerous that sword truly is!")
      |> close()
    end
  end

  defp dismiss_change_of_mind(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("Hmm...?")
    |> mes("That a fact?")
    |> close()
  end

  defp review_orders(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Hmmm...")
      |> mes("Have you brought")
      |> mes("the required items?")
      |> mes("Or did you forget what")
      |> mes("you needed to bring to me?")
      |> next()
      |> select([
        "Er, what were the items again?",
        "Yes, I brought all the required items.",
        "Oh! Um, never mind!"
      ])

    case choice do
      1 ->
        remind_materials(ctx)

      2 ->
        choose_sword_to_forge(ctx)

      3 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hmpf...")
        |> mes("Well then, come")
        |> mes("back when you know")
        |> mes("exactly what you want")
        |> mes("from me, adventurer.")
        |> close()

      _ ->
        ctx
    end
  end

  defp remind_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Hmpf. I thought so.")
      |> mes("Now, which sword did")
      |> mes("you want me to forge?")
      |> next()
      |> select(["Mysteltainn.", "Grimtooth.", "Executioner.", "Wait! I just remembered!"])

    case choice do
      1 ->
        if recorded?(ctx, @mysteltainn_rumor) or recorded?(ctx, @mysteltainn_order) do
          ctx |> list_mysteltainn_materials() |> close()
        else
          ctx
          |> mes("[Mysterious Blacksmith]")
          |> mes("Hmm. You don't understand")
          |> mes("enough about Mysteltainn for")
          |> mes("me to risk forging that sword")
          |> mes("for you. Think again: which")
          |> mes("sword did you ask me to create?")
          |> close()
        end

      2 ->
        if recorded?(ctx, @grimtooth_rumor) or recorded?(ctx, @grimtooth_order) do
          ctx |> list_grimtooth_materials() |> close()
        else
          ctx
          |> mes("[Mysterious Blacksmith]")
          |> mes("Hmm. You don't know enough")
          |> mes("about the Grimtooth for me to")
          |> mes("risk forging it for you. Learn")
          |> mes("more about that dagger if you")
          |> mes("really want to possess it...")
          |> close()
        end

      3 ->
        if recorded?(ctx, @executioner_rumor) or recorded?(ctx, @executioner_order) do
          ctx |> list_executioner_materials() |> close()
        else
          ctx
          |> mes("[Mysterious Blacksmith]")
          |> mes("You don't know anything")
          |> mes("about the Executioner. Learn")
          |> mes("more about that sword before")
          |> mes("you consider asking me to")
          |> mes("forge that monstrocity.")
          |> close()
        end

      4 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Fine.")
        |> mes("Then bring all")
        |> mes("the items I require")
        |> mes("when you are ready.")
        |> close()

      _ ->
        ctx
    end
  end

  defp choose_sword_to_forge(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("So you think you're")
      |> mes("ready. Now, which sword")
      |> mes("did you want me to craft?")
      |> next()
      |> select(["Mysteltainn", "Grimtooth", "Executioner", "I ch-changed my mind!"])

    case choice do
      1 -> mysteltainn_order(ctx)
      2 -> grimtooth_order(ctx)
      3 -> executioner_order(ctx)
      4 -> dismiss_change_of_mind(ctx)
      _ -> ctx
    end
  end

  defp mysteltainn_order(ctx) do
    cond do
      recorded?(ctx, @mysteltainn_order) ->
        forge_mysteltainn(ctx)

      recorded?(ctx, @mysteltainn_rumor) ->
        ctx |> explain_mysteltainn() |> record(@mysteltainn_order) |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. If you truly want")
        |> mes("Mysteltainn, I advise you")
        |> mes("to learn more about it. You")
        |> mes("must know the risks involved")
        |> mes("in wielding that sort of power...")
        |> close()
    end
  end

  defp grimtooth_order(ctx) do
    cond do
      recorded?(ctx, @grimtooth_order) ->
        forge_grimtooth(ctx)

      recorded?(ctx, @grimtooth_rumor) ->
        ctx |> explain_grimtooth() |> record(@grimtooth_order) |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. I can't even consider")
        |> mes("forging Grimtooth for you")
        |> mes("when you know so very little")
        |> mes("about it. You better learn more")
        |> mes("about that sword before you")
        |> mes("ask me about it again.")
        |> close()
    end
  end

  defp executioner_order(ctx) do
    cond do
      recorded?(ctx, @executioner_order) ->
        forge_executioner(ctx)

      recorded?(ctx, @executioner_rumor) ->
        ctx |> explain_executioner() |> record(@executioner_order) |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hmpf. I don't think")
        |> mes("you understand enough")
        |> mes("about the Executioner to")
        |> mes("ask me to forge it. You better")
        |> mes("learn more about that accursed")
        |> mes("sword if you really want it...")
        |> close()
    end
  end

  defp forge_mysteltainn(ctx) do
    ctx =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("Mysteltainn. Hm.")
      |> mes("Let me make sure")
      |> mes("that you brought")
      |> mes("everything I need to")
      |> mes("create this sword...")
      |> next()

    cond do
      count_item(ctx, 7018) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Well, well.")
        |> mes("You've forgotten")
        |> mes("to bring ^0099FF1 Young Twig^000000,")
        |> mes("the embodiment of the")
        |> mes("Mysteltainn twig used to kill Baldur. Hurry and bring it...")
        |> close()

      count_item(ctx, 7019) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. You forgot to bring")
        |> mes("^0099FF1 Loki's Whispers^000000. We need")
        |> mes("that to imbue the sword with")
        |> mes("immense, evil power. Go and")
        |> mes("find that as quickly as you can!")
        |> close()

      count_item(ctx, 7020) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm, you still need to")
        |> mes("bring ^0099FF1 Mother's Nightmare^000000")
        |> mes("to instill the power of misery")
        |> mes("and grave portent to this blade...")
        |> close()

      count_item(ctx, 7021) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm, you still need to")
        |> mes("bring ^0099FF1 Foolishness")
        |> mes("of the Blind^000000 to instill the")
        |> mes("energy of tragic regret into")
        |> mes("the curse imbued into the blade...")
        |> close()

      count_item(ctx, 714) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("You have everything")
        |> mes("I require to forge the")
        |> mes("Mysteltainn, but you must")
        |> mes("still prove yourself capable")
        |> mes("of wielding it. Bring ^0099FF1 Emperium^000000 and I will recognize your worth.")
        |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Well done, adventurer.")
        |> mes("All seems to be in readiness.")
        |> mes("Give me a minute to summon")
        |> mes("the dark power to forge the")
        |> mes("forbidden sword, Mysteltainn.")
        |> next()
        |> mes("[Mysterious Blacksmith]")
        |> mes("I... I never thought")
        |> mes("I would ever see this")
        |> mes("sword again. Take it,")
        |> mes("quickly! I d-don't want")
        |> mes("to touch it if I can avoid it.")
        |> delitem(7018, 1)
        |> delitem(7019, 1)
        |> delitem(7020, 1)
        |> delitem(7021, 1)
        |> delitem(714, 1)
        |> give_item(1138, 1)
        |> next()
        |> mes("[Mysterious Blacksmith]")
        |> mes("Be very careful.")
        |> mes("Don't let yourself")
        |> mes("be consumed by the")
        |> mes("power of that sword!")
        |> mes("By all means, resist")
        |> mes("Mysteltainn's tragic curse!")
        |> close()
    end
  end

  defp forge_grimtooth(ctx) do
    ctx =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("You want to me")
      |> mes("to forge Grimtooth.")
      |> mes("First, let me check")
      |> mes("if you brought all")
      |> mes("the items I require.")
      |> next()

    cond do
      count_item(ctx, 7002) < 100 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. I still need")
        |> mes("^0099FF100 Ogre Teeth^000000 to")
        |> mes("create a blade that can")
        |> mes("withstand the might of the")
        |> mes("Grimtooth's curse magic.")
        |> mes("Go and bring them soon.")
        |> close()

      count_item(ctx, 724) < 5 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("In order to place")
        |> mes("the curse that grants")
        |> mes("the Grimtooth its immense")
        |> mes("power, I need you to bring")
        |> mes("^0099FF5 Cursed Rubies^000000. Hurry")
        |> mes("and bring them to me soon.")
        |> close()

      count_item(ctx, 7023) < 10 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. I still need")
        |> mes("^0099FF10 Blades of Darkness^000000")
        |> mes("in order to for me to forge")
        |> mes("the Grimtooth. Bring those")
        |> mes("here as soon as you can.")
        |> close()

      count_item(ctx, 7022) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. You almost have")
        |> mes("everything ready, but")
        |> mes("I'll need ^0099FF1 Broken Sword")
        |> mes("Handle^000000 in order to forge")
        |> mes("the Grimtooth. Hurry and")
        |> mes("bring me one of those...")
        |> close()

      count_item(ctx, 714) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("You have everything I need")
        |> mes("to create the sword, but I won't forge it until you prove that you")
        |> mes("are capable of controlling its")
        |> mes("power. Bring me 1 Emperium")
        |> mes("as proof of your worthiness.")
        |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("I see that you have")
        |> mes("come fully prepared.")
        |> mes("Perhaps you have grave")
        |> mes("need of Grimtooth's power.")
        |> mes("Give me a moment as I forge")
        |> mes("this accursed sword for you...")
        |> next()
        |> mes("[Mysterious Blacksmith]")
        |> mes("There, it's finished!")
        |> mes("Now hurry and take it!")
        |> mes("I, I don't want to handle")
        |> mes("the Grimtooth longer than")
        |> mes("I have to! You'll understand")
        |> mes("soon enough once you use it...")
        |> delitem(7002, 100)
        |> delitem(724, 5)
        |> delitem(7023, 10)
        |> delitem(7022, 1)
        |> delitem(714, 1)
        |> give_item(1237, 1)
        |> next()
        |> mes("[Mysterious Blacksmith]")
        |> mes("I know that you might")
        |> mes("have good intentions for")
        |> mes("Grimtooth's power, but do")
        |> mes("not overestimate yourself!")
        |> mes("Always be wary of Grimtooth,")
        |> mes("and don't let it eat your soul!")
        |> close()
    end
  end

  defp forge_executioner(ctx) do
    ctx =
      ctx
      |> mes("[Mysterious Blacksmith]")
      |> mes("The Executioner sword.")
      |> mes("Let me see if you've come")
      |> mes("prepared to wield that blade")
      |> mes("with your own two hands...")
      |> next()

    cond do
      count_item(ctx, 7017) < 2 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. In order for me")
        |> mes("to forge the Executioner,")
        |> mes("I need you to bring me")
        |> mes("^0099FF2 Executioner's Gloves^000000.")
        |> close()

      count_item(ctx, 7024) < 10 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("In order to craft the")
        |> mes("blade, I need at least")
        |> mes("^0099FF10 Bloody Edges^000000. Find")
        |> mes("those as quickly as you")
        |> mes("can and bring them to me.")
        |> close()

      count_item(ctx, 1008) < 3 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("In order to enchant")
        |> mes("the Executioner with")
        |> mes("its dark power, I will")
        |> mes("need you to bring me")
        |> mes("^0099FF3 Necklaces of Oblivion^000000.")
        |> mes("Go, hurry and get them!")
        |> close()

      count_item(ctx, 609) < 50 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Hm. You've forgotten to")
        |> mes("bring me ^0099FF50 Amulets^000000. I need")
        |> mes("those in order to imbue the")
        |> mes("incredible energies that")
        |> mes("give the Executioner its")
        |> mes("monstrous strength...")
        |> close()

      count_item(ctx, 714) < 1 ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("You have everything I need")
        |> mes("to forge the Executioner, but")
        |> mes("I'm still unsure of whether you")
        |> mes("are capable of handling its")
        |> mes("power. My fears will be allayed")
        |> mes("if you bring ^0099FF1 Emperium^000000.")
        |> close()

      true ->
        ctx
        |> mes("[Mysterious Blacksmith]")
        |> mes("Great, I see that you've")
        |> mes("prepared everything that")
        |> mes("I asked. Give me a moment")
        |> mes("while I summon the dark")
        |> mes("forces required to forge")
        |> mes("the Executioner...")
        |> next()
        |> mes("[Mysterious Blacksmith]")
        |> mes("It's been a long time")
        |> mes("since I've seen this")
        |> mes("terrifying sword. Now")
        |> mes("take it! Be wary, and don't")
        |> mes("let its bloodlust consume you!")
        |> delitem(7017, 2)
        |> delitem(7024, 10)
        |> delitem(1008, 3)
        |> delitem(609, 50)
        |> give_item(1169, 1)
        |> close()
    end
  end

  defp explain_mysteltainn(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("You want...")
    |> mes("that sword?")
    |> mes("Don't speak its")
    |> mes("name so lightly!")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Do you understand the curse")
    |> mes("on that sword? The Mysteltainn")
    |> mes("derives its dark power from the")
    |> mes("twig that was used to kill Baldur, god of light. Let me relate the")
    |> mes("story as briefly as I can...")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("In the era of the gods,")
    |> mes("the beautiful, pure and")
    |> mes("joyful Baldur was loved by")
    |> mes("all living creatures, save for")
    |> mes("one: Loki, the god of trickery.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("When Loki, out of jealousy,")
    |> mes("decided to kill Baldur, the")
    |> mes("goddess Freyja had a dream")
    |> mes("about Baldur's death. Fearing")
    |> mes("the realization of her dream,")
    |> mes("she counseled with the gods.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("To protect Baldur, the gods")
    |> mes("decided to extract an oath")
    |> mes("to never harm Baldur from")
    |> mes("every creature, object and")
    |> mes("natural force. All who were")
    |> mes("asked agreed to make this oath.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Of all the beings and objects")
    |> mes("in the universe, Freya only")
    |> mes("neglected to ask one tree to")
    |> mes("make this oath: the Mysteltainn. Freyja believed it was far too")
    |> mes("small and insignificant to ask.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Believing that everything")
    |> mes("in the universe had sworn")
    |> mes("not to harm Baldur, the gods")
    |> mes("made it their new pastime to")
    |> mes("throw daggers and knives at")
    |> mes("the now nigh invincible god.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("However, Loki was determined")
    |> mes("to kill Baldur and, disguising")
    |> mes("himself, politely asked Freyja")
    |> mes("if there was any object in the")
    |> mes("world that did not take the")
    |> mes("oath to not harm Baldur.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Freyja suspected nothing and")
    |> mes("told Loki about the secret of")
    |> mes("Mysteltainn. The next time the gods played their game of throwing")
    |> mes("objects at Baldur, Loki was there with a small Mysteltainn twig.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Then, to compound his")
    |> mes("treachery, Loki tricked")
    |> mes("Hod, Baldur's blind twin")
    |> mes("brother, into throwing the")
    |> mes("twig into Baldur's heart. And")
    |> mes("so, the god of light was slain.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Over the years,")
    |> mes("Mysteltainn has been")
    |> mes("fashioned into the sword")
    |> mes("that you may be familiar")
    |> mes("with today. Its power is")
    |> mes("strictly forbidden by the gods.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("However, if you're willing")
    |> mes("to risk that sword's curse")
    |> mes("for the sake of its power,")
    |> mes("I will forge it for you if you")
    |> mes("can bring me the following")
    |> mes("items. They'll make sense...")
    |> next()
    |> list_mysteltainn_materials()
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("I'm not asking for much.")
    |> mes("You are only bringing the raw")
    |> mes("materials to forge the sword,")
    |> mes("and an Emperium to prove your")
    |> mes("worthiness to me. I will wait")
    |> mes("for your return, adventurer.")
  end

  defp explain_grimtooth(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("Ah, yes. You must be")
    |> mes("wondering how such a small")
    |> mes("dagger can contain such power.")
    |> mes("It's simple. I cast forbidden")
    |> mes("curse magic to inbue the dagger with its awesome destructiveness.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("The curse I cast is so")
    |> mes("powerful that if I use it on")
    |> mes("a metal dagger, it would")
    |> mes("immediately melt down. Ogre")
    |> mes("tooth is the only material that")
    |> mes("can withstand the curse magic.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Of course, it's only")
    |> mes("fair to warn you that")
    |> mes("the power of the curse")
    |> mes("is such that the more you")
    |> mes("use the Grimtooth, the more it burns away at your very soul...")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("I am willing to forge")
    |> mes("the Grimtooth if you can")
    |> mes("prove worthy to wield its")
    |> mes("power and provide all of the")
    |> mes("materials I need to create it.")
    |> next()
    |> list_grimtooth_materials()
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("I don't need the")
    |> mes("Emperium to create")
    |> mes("the accursed sword, but I do")
    |> mes("require you to prove that you")
    |> mes("are worthy of the Grimtooth's")
    |> mes("power. Can you truly handle it?")
  end

  defp explain_executioner(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("So you're telling me that")
    |> mes("you want a sword that's been")
    |> mes("cursed by all the souls that've")
    |> mes("died from the thousands of death sentences it has carried out?")
    |> mes("Ha ha ha! Very interesting!")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Yes... Each time this")
    |> mes("sword cut down a guilty")
    |> mes("criminal, the blade was")
    |> mes("cursed by the rage and")
    |> mes("regret of the slain.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Over time, the Executioner")
    |> mes("accumulated a truly dreadful")
    |> mes("power from the hatred of those")
    |> mes("it had killed. However, he who")
    |> mes("uses this sword risks becoming consumed by insanity and hatred.")
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("The last person for whom")
    |> mes("I created this sword asked")
    |> mes("me to destroy it, fearing that")
    |> mes("it would corrupt his mind with")
    |> mes("its bloodlust. But if you think you can endure, I may forge it...")
    |> next()
    |> list_executioner_materials()
    |> next()
    |> mes("[Mysterious Blacksmith]")
    |> mes("Those are the items I need")
    |> mes("to create a sword imbued with")
    |> mes("evil power. As for the Emperium, consider it my test to see if you")
    |> mes("are truly capable of wielding")
    |> mes("the accursed Executioner...")
  end

  defp list_mysteltainn_materials(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("^0099FF1 Young Twig^000000,")
    |> mes("^0099FF1 Emperium^000000,")
    |> mes("^0099FF1 Loki's Whispers^000000,")
    |> mes("^0099FF1 Mother's Nightmare^000000 and")
    |> mes("^0099FF1 Foolishness of the Blind^000000.")
    |> mes("That is what I need.")
  end

  defp list_grimtooth_materials(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("I will need...")
    |> mes("^0099FF1 Emperium^000000,")
    |> mes("^0099FF100 Ogre Teeth^000000,")
    |> mes("^0099FF10 Blades of Darkness^000000,")
    |> mes("^0099FF5 Cursed Rubies^000000 and")
    |> mes("^0099FF1 Broken Sword Handle^000000.")
  end

  defp list_executioner_materials(ctx) do
    ctx
    |> mes("[Mysterious Blacksmith]")
    |> mes("Just bring me...")
    |> mes("^0099FF50 Amulets^000000,")
    |> mes("^0099FF1 Emperium^000000,")
    |> mes("^0099FF2 Executioner's Gloves^000000,")
    |> mes("^0099FF10 Bloody Edges^000000 and")
    |> mes("^0099FF3 Necklaces of Oblivion^000000.")
  end
end
