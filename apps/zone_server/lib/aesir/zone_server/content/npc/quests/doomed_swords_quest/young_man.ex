defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwordsQuest.YoungMan do
  @moduledoc """
  Huey, the youngest brother, completes the pentagram and releases a doomed sword.

  ## Behavior

  - Requires his materials in exact amounts, no more and no less.
  - Unseals Grimtooth (50%), Mysteltainn (30%), or Executioner (20%).
  - Holds the revealed sword for a player who cannot carry it yet.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Fixed the progress saved when a sword is revealed: the original `set magum,getarg(3)` wrote a
    variable no script reads, so the steps that hold a revealed sword (`dmdswrd_Q` 42 to 44) were
    unreachable and an overloaded player drew a new sword on every visit. It now sets `dmdswrd_Q`.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "morocc",
        x: 248,
        y: 159,
        dir: 4,
        sprite: 86,
        name: "Young Man",
        scope: :shared,
        unique_name: "Young Man#magum1"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @grimtooth 1237
  @mysteltainn 1138
  @executioner 1169

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :dmdswrd_Q, 0) do
      39 ->
        accept_pentagram(ctx)

      40 ->
        collect_materials(ctx)

      41 ->
        unseal_sword(ctx)

      42 ->
        claim_sword(ctx, @grimtooth)

      43 ->
        claim_sword(ctx, @mysteltainn)

      44 ->
        claim_sword(ctx, @executioner)

      45 ->
        ctx
        |> mes("[Huey]")
        |> mes("So how are you handling")
        |> mes("that doomed sword? Whatever")
        |> mes("you do, don't abuse its power")
        |> mes("and you should be fine. I've")
        |> mes("got faith that you'll never")
        |> mes("succumb to the blade's curse.")
        |> next()
        |> mes("[Huey]")
        |> mes("Anyway, I really")
        |> mes("should thank you for")
        |> mes("the opportunity to use")
        |> mes("my skills. I mean, I didn't")
        |> mes("want what I had learned from")
        |> mes("the Dwarves to go to waste.")
        |> close()

      _ ->
        ctx
        |> mes("[Huey]")
        |> mes("You know, I've traveled")
        |> mes("to all sorts of places, but")
        |> mes("the heat here in Morocc")
        |> mes("is the worst I've ever")
        |> mes("experienced! It's so humid")
        |> mes("and uncomfortable here...")
        |> close()
    end
  end

  defp accept_pentagram(ctx) do
    ctx
    |> mes("[Huey]")
    |> mes("Excuse me, but...")
    |> mes("Um, did you need")
    |> mes("something? You")
    |> mes("look like you have")
    |> mes("a question for me.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Actually, I'm looking for")
    |> mes("somebody named Huey.")
    |> mes("I hear he's the only one")
    |> mes("that can help me finish")
    |> mes("this... well... Do you know")
    |> mes("where I can find him?")
    |> next()
    |> mes("[Huey]")
    |> mes("Y-yes. I-I'm Huey.")
    |> mes("But why are you looking")
    |> mes("for me? Oh! Are you some")
    |> mes("kind of messenger from one")
    |> mes("of my brothers? I haven't heard")
    |> mes("from them in quite a while.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Actually, I'm trying to")
    |> mes("obtain a doomed sword.")
    |> mes("To do that, I've already")
    |> mes("got the Seal of Muriniel,")
    |> mes("and your brothers have")
    |> mes("started this pentagram.")
    |> next()
    |> mes("[Huey]")
    |> mes("Are you serious?")
    |> mes("You've come this far to")
    |> mes("get one of those accursed")
    |> mes("blades? Mm, would you please")
    |> mes("let me see the pentagram? Oh,")
    |> mes("my brothers did such good work!")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Ah, yes. Here.")
    |> next()
    |> mes("[Huey]")
    |> mes("I don't know if you can")
    |> mes("appreciate it, but this")
    |> mes("pentagram has really good")
    |> mes("craftsmanship! Now, if my")
    |> mes("older brothers have already helped you, I shall do the same.")
    |> next()
    |> mes("[Huey]")
    |> mes("My older brothers are even")
    |> mes("better blacksmiths than me,")
    |> mes("so if you were able to convince")
    |> mes("them to aid you, I don't really")
    |> mes("have the right to refuse to help you. Besides, if I don't...")
    |> next()
    |> mes("[Huey]")
    |> mes("...Then my brother's work")
    |> mes("would have been for nothing.")
    |> mes("And then... They might just")
    |> mes("come looking for me. Morf")
    |> mes("especially. Oh, right! Materials! I need these for the pentagram!")
    |> next()
    |> mes("[Huey]")
    |> mes("Please bring me")
    |> mes("^FF00009 Rubies^000000,")
    |> mes("^FF00006 Blades of Darkness^000000,")
    |> mes("^FF00009 Bloody Edges^000000, and")
    |> mes("^FF00001 Loki's Whisper^000000.")
    |> next()
    |> mes("[Huey]")
    |> mes("While you gather the")
    |> mes("necessary items, I'll be")
    |> mes("finishing my preparations.")
    |> mes("Oh, and bring me the ^FF0000exact")
    |> mes("amounts^000000--^FF0000no more^000000, ^FF0000no less^000000.")
    |> mes("Okay now, I'll see you later~")
    |> set_char_var(:dmdswrd_Q, 40)
    |> close()
  end

  defp collect_materials(ctx) do
    if count_item(ctx, 7024) == 9 and count_item(ctx, 7023) == 6 and count_item(ctx, 723) == 9 and
         count_item(ctx, 7019) == 1 do
      ctx
      |> mes("[Huey]")
      |> mes("Oh, you're back. Did")
      |> mes("you bring everything")
      |> mes("I need for the pentagram")
      |> mes("in the exact amounts? Mmm...")
      |> mes("Ah! Yes, perfect! Nice work~")
      |> next()
      |> mes("[Huey]")
      |> mes("Would you please wait")
      |> mes("while I finish this pentagram?")
      |> mes("This is going to take some")
      |> mes("time, but trust me, we're")
      |> mes("almost done. All your hard")
      |> mes("work will pay off soon~")
      |> delitem(7024, 9)
      |> delitem(7023, 6)
      |> delitem(723, 9)
      |> delitem(7019, 1)
      |> set_char_var(:dmdswrd_Q, 41)
      |> close()
    else
      ctx
      |> mes("[Huey]")
      |> mes("In order to finish the")
      |> mes("pentagram, I'll need some")
      |> mes("items in the exact quantities--")
      |> mes("no more, no less. If you have")
      |> mes("too many of a required item, why don't you put it in your Storage?")
      |> next()
      |> mes("[Huey]")
      |> mes("Please bring me")
      |> mes("^FF00009 Rubies^000000,")
      |> mes("^FF00006 Blades of Darkness^000000,")
      |> mes("^FF00009 Bloody Edges^000000, and")
      |> mes("^FF00001 Loki's Whisper^000000.")
      |> mes("Well, I'll be waiting~")
      |> close()
    end
  end

  defp unseal_sword(ctx) do
    ctx =
      ctx
      |> mes("[Huey]")
      |> mes("Hey there, your timing's")
      |> mes("perfect! I just completed")
      |> mes("the pentagram for unsealing")
      |> mes("one of the doomed swords.")
      |> mes("There's just one last step...")
      |> next()
      |> mes("[Huey]")
      |> mes("Would you put the Seal of Murinel to the pentagram? That will unlock")
      |> mes("the seal, causing the doomed sword best suited for you to manifest.")
      |> mes("Soon, Grimtooth, Mysteltainn,")
      |> mes("or Executioner will be yours...")
      |> next()
      |> mes("^3355FFYou carefully place the")
      |> mes("Seal of Muriniel to the")
      |> mes("pentagram. A few parts of")
      |> mes("the pentagram immediately")
      |> mes("begin to quitely pulse with")
      |> mes("a soft and gentle glow.^000000")
      |> next()
      |> mes("[Huey]")
      |> mes("It's... It's starting! The")
      |> mes("sections of the pentagram")
      |> mes("are activating in the order")
      |> mes("in which they were completed.")
      |> mes("The parts that are lit now")
      |> mes("must be Walker's work...")
      |> next()
      |> mes("^3355FFSuddenly, another section")
      |> mes("of the pentagram activates,")
      |> mes("and parts of the pentagram")
      |> mes("flare unstably with an")
      |> mes("intense, unsteady light.^000000")
      |> next()
      |> mes("[Huey]")
      |> mes("That must be...")
      |> mes("Morf must have done")
      |> mes("that part. Okay, when")
      |> mes("the light stabilizes and")
      |> mes("the entire pentagram is")
      |> mes("glowing, it'll be ready.")
      |> next()
      |> mes("^3355FFThe unactivated portions")
      |> mes("of the pentagram ignite,")
      |> mes("and the entire pentagram")
      |> mes("emits a warm, effusive glow.^000000")
      |> next()
      |> mes("[Huey]")
      |> mes("Okay, this is important!")
      |> mes("One of the doomed swords")
      |> mes("is going to manifest very soon.")
      |> mes("When you can see the sword")
      |> mes("within the light, grab it quickly! ")
      |> next()
      |> mes("[Huey]")
      |> mes("Wait, can you--?")
      |> mes("There, I see it! Now")
      |> mes("quickly, take it! It's yours!")
      |> next()

    case Enum.random(1..10) do
      roll when roll <= 5 -> reveal_sword(ctx, @grimtooth, 42)
      roll when roll <= 8 -> reveal_sword(ctx, @mysteltainn, 43)
      _ -> reveal_sword(ctx, @executioner, 44)
    end
  end

  defp reveal_sword(ctx, sword, stage) do
    ctx
    |> mes("^3355FFYou reach within the")
    |> mes("blinding light and grasp")
    |> mes("the sword's handle. When")
    |> mes("the light dissipates, you")
    |> mes("can see that you have")
    |> mes("obtained a #{Rathena.getitemname(sword)}.^000000")
    |> set_char_var(:dmdswrd_Q, stage)
    |> next()
    |> claim_sword(sword)
  end

  defp claim_sword(ctx, sword) do
    if checkweight(ctx, [{sword, 1}]) == 0 do
      ctx
      |> mes("[Huey]")
      |> mes("Hold on, you're carrying")
      |> mes("too many things with you.")
      |> mes("You better store some things")
      |> mes("to make more of your inventory")
      |> mes("space available. Then, we can finally claim your doomed sword.")
      |> close()
    else
      ctx
      |> mes("[Huey]")
      |> react_to(sword)
      |> next()
      |> mes("[Huey]")
      |> mes("Well, it looks like my")
      |> mes("work here is done. I'm glad")
      |> mes("I got the chance to use these")
      |> mes("ancient skills, and it's an honor to meet a worthy adventurer.")
      |> mes("My brothers should be proud.")
      |> next()
      |> mes("[Huey]")
      |> mes("Speaking of which,")
      |> mes("please give Morf and")
      |> mes("Walker my regards if you")
      |> mes("happen to see them. Well")
      |> mes("then, take care of yourself, and be cautious in using that sword.")
      |> set_char_var(:dmdswrd_Q, 45)
      |> give_item(sword, 1)
      |> close()
    end
  end

  defp react_to(ctx, @grimtooth) do
    ctx
    |> mes("Th-that's the Grimtooth!")
    |> mes("Ever since I've been taught")
    |> mes("the pentagram techniques by")
    |> mes("those Dwarves, I've never once")
    |> mes("imagined that I'd see that sword. Please use that weapon wisely.")
  end

  defp react_to(ctx, @mysteltainn) do
    ctx
    |> mes("I don't believe it!")
    |> mes("You... You've been found")
    |> mes("worthy of the Mysteltainn?")
    |> mes("Be careful, and don't let")
    |> mes("its power overwhelm you.")
    |> mes("Wield it only for just ends...")
  end

  defp react_to(ctx, @executioner) do
    ctx
    |> mes("Th-that's...!")
    |> mes("The Executionier has")
    |> mes("chosen you to wield it?")
    |> mes("You must have an extremely")
    |> mes("strong will, or something...")
    |> mes("Don't give in to the bloodlust.")
  end
end
