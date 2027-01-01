defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwordsQuest.MiddleAgedMan do
  @moduledoc """
  Walker, the first of three blacksmith brothers, starts the doomed sword pentagram.

  ## Behavior

  - Recognizes the Seal of Muriniel and agrees to help its bearer.
  - Takes the materials for the first part of the pentagram, then tells the swords' history.
  - Sends the player to his brother Morf in Payon and comments on later progress.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mjolnir_02",
        x: 186,
        y: 193,
        dir: 4,
        sprite: 57,
        name: "Middle-Aged Man",
        scope: :shared,
        unique_name: "Middle-Aged Man#magum1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :dmdswrd_Q, 0) do
      stage when stage <= 30 ->
        ctx
        |> mes("[Middle-Aged Man]")
        |> mes("It's been a while since")
        |> mes("someone has come this")
        |> mes("way. Not too many people")
        |> mes("pass by here, so I rarely")
        |> mes("receive visitors. Feel free")
        |> mes("to rest and relax a while~")
        |> close()

      31 ->
        recognize_seal(ctx)

      32 ->
        request_materials(ctx)

      33 ->
        collect_materials(ctx)

      34 ->
        hand_over_pentagram(ctx)

      35 ->
        ctx
        |> mes("[Walker]")
        |> mes("Look for my older")
        |> mes("brother Morf in the")
        |> mes("tavern in Payon-- He's")
        |> mes("always drinking over there.")
        |> mes("Hopefully, he'll help you finish the doomed sword pentagram.")
        |> close()

      stage when stage in [36, 37] ->
        ctx
        |> mes("[Walker]")
        |> mes("Ah, so you've")
        |> mes("already met with")
        |> mes("Morf? When you get")
        |> mes("the chance, please give")
        |> mes("him my regards and let")
        |> mes("him know that I'm doing well.")
        |> close()

      38 ->
        ctx
        |> mes("[Walker]")
        |> mes("So how has Morf been?")
        |> mes("I know he's eccentric, and")
        |> mes("perhaps a little rude, but")
        |> mes("he's really a very good man.")
        |> close()

      39 ->
        ctx
        |> mes("[Walker]")
        |> mes("It's good that Morf")
        |> mes("was able to help you.")
        |> mes("As for our younger brother,")
        |> mes("Huey, I haven't heard from")
        |> mes("him in a while. I think he's")
        |> mes("travelling around in Morocc?")
        |> close()

      stage when stage in 40..44 ->
        ctx
        |> mes("[Walker]")
        |> mes("I trust that Huey")
        |> mes("is taking good care")
        |> mes("of himself. If you happen")
        |> mes("to see him again, would")
        |> mes("you ask him to come visit")
        |> mes("me one of these days?")
        |> close()

      _ ->
        ctx
        |> mes("[Walker]")
        |> mes("Oh! You've completed")
        |> mes("the pentagram and come")
        |> mes("into possession of one of")
        |> mes("the doomed swords? I'm")
        |> mes("glad to hear it. If Father were")
        |> mes("alive, he would be so proud.")
        |> close()
    end
  end

  defp recognize_seal(ctx) do
    ctx
    |> mes("[Middle-Aged Man]")
    |> mes("It's been a while since")
    |> mes("someone has come this")
    |> mes("way. Not too many people")
    |> mes("pass by here, so I rarely")
    |> mes("receive visitors. Why don't")
    |> mes("you relax and chat for a while?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("What are you doing out")
    |> mes("here in this secluded")
    |> mes("area? You don't have")
    |> mes("to work here, do you?")
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("Well, just managing this")
    |> mes("summer house gets me")
    |> mes("enough income to get by.")
    |> mes("Ah, I also craft various")
    |> mes("things as sort of a hobby.")
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("Yeap, when I was younger,")
    |> mes("I had my own forge in town.")
    |> mes("It was a good family business,")
    |> mes("and all of my siblings ended up")
    |> mes("making wares for town lords")
    |> mes("and even the royal family.")
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("But then, the accident")
    |> mes("happened, and we had")
    |> mes("to close shop. Well, that's")
    |> mes("my story. Not a very happy")
    |> mes("one, I gu ess, but otherwise")
    |> mes("I've lived a long, good life.")
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("Now what exactly")
    |> mes("brings you here?")
    |> mes("Are you just exploring")
    |> mes("the land, or are you")
    |> mes("hunting monsters, or...?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Actually, um,")
    |> mes("I was led here by")
    |> mes("this thing. It's called")
    |> mes("the Seal of Muriniel.")
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("Oh... Oh my.")
    |> mes("Let me see that.")
    |> mes("Oh, yes. This is the")
    |> mes("real thing. So... It's")
    |> mes("finally found me. Well,")
    |> mes("I guess I'm at your service.")
    |> next()
    |> next()
    |> mes("[Middle-Aged Man]")
    |> mes("My name is Walker, and")
    |> mes("my brothers and I were the 3")
    |> mes("most talented blacksmiths")
    |> mes("in Juno. Seeing as you've")
    |> mes("been chosen by fate, we'll all")
    |> mes("help you obtain a doomed sword.")
    |> next()
    |> mes("[Walker]")
    |> mes("First of all, the doomed")
    |> mes("swords are sealed in magic")
    |> mes("scrolls as pentagrams. When")
    |> mes("their true owners appear, they")
    |> mes("can be released by using")
    |> mes("Muriniel's Seal.")
    |> next()
    |> mes("[Walker]")
    |> mes("Now, for my part in unsealing")
    |> mes("the doomed swords, I'll need")
    |> mes("the highest quality materials.")
    |> mes("Give me a few minutes and")
    |> mes("I'll let you know what you")
    |> mes("need to bring to me.")
    |> set_char_var(:dmdswrd_Q, 32)
    |> close()
  end

  defp request_materials(ctx) do
    ctx
    |> mes("[Walker]")
    |> mes("Now, I should let you")
    |> mes("know that I can only form")
    |> mes("a portion of the pentagram")
    |> mes("that will release one of the")
    |> mes("doomed swords. You need my")
    |> mes("brothers' help to complete it.")
    |> next()
    |> mes("[Walker]")
    |> mes("Once the pentagram")
    |> mes("is complete and activated,")
    |> mes("you will unseal the doomed")
    |> mes("sword that is best suited to")
    |> mes("you. I'm sorry, but I have no")
    |> mes("way to predict what it may be.")
    |> next()
    |> mes("[Walker]")
    |> mes("For now, you must take")
    |> mes("the first step and bring")
    |> mes("me the following items.")
    |> mes("Make sure to take note")
    |> mes("of what I will require...")
    |> next()
    |> list_materials()
    |> set_char_var(:dmdswrd_Q, 33)
    |> close()
  end

  defp collect_materials(ctx) do
    if count_item(ctx, 714) > 0 and count_item(ctx, 962) > 2 and count_item(ctx, 1003) > 0 and
         count_item(ctx, 609) > 24 and count_item(ctx, 1008) > 0 do
      ctx
      |> mes("[Walker]")
      |> mes("Ah, very good.")
      |> mes("You've brought")
      |> mes("everything I need.")
      |> mes("Now, please wait for")
      |> mes("a moment while I finish")
      |> mes("the preparations...")
      |> delitem(714, 1)
      |> delitem(962, 3)
      |> delitem(1003, 1)
      |> delitem(609, 25)
      |> delitem(1008, 1)
      |> set_char_var(:dmdswrd_Q, 34)
      |> close()
    else
      ctx
      |> mes("[Walker]")
      |> mes("Hmm...? You still")
      |> mes("haven't brought me")
      |> mes("everything I need to")
      |> mes("begin the doomed sword")
      |> mes("pentagram. Let me remind you")
      |> mes("which materials to get for me.")
      |> next()
      |> list_materials()
      |> close()
    end
  end

  defp list_materials(ctx) do
    ctx
    |> mes("[Walker]")
    |> mes("I will need")
    |> mes("^FF00001 Emperium^000000,")
    |> mes("^FF00003 Tentacles^000000,")
    |> mes("^FF000025 Amulets^000000,")
    |> mes("^FF00001 Coal^000000, and")
    |> mes("^FF00001 Necklace of Oblivion^000000.")
  end

  defp hand_over_pentagram(ctx) do
    ctx
    |> mes("[Walker]")
    |> mes("Ah, you're back.")
    |> mes("I managed to finish this")
    |> mes("sooner than I expected since")
    |> mes("you gave me materials of")
    |> mes("exceptionally good quality.")
    |> next()
    |> mes("[Walker]")
    |> mes("Back when I was 15, my other")
    |> mes("two brothers were taught by")
    |> mes("Dwarves to create the pentragram that will release a doomed sword.")
    |> mes("However, they taught each of us different parts of the pentagram.")
    |> next()
    |> mes("[Walker]")
    |> mes("I guess the Dwarves split")
    |> mes("up our knowledge because")
    |> mes("they wanted to prolong the")
    |> mes("return of the Executioner")
    |> mes("sword within our generation.")
    |> next()
    |> mes("[Walker]")
    |> mes("Originally, Executioner")
    |> mes("was one of three swords")
    |> mes("that the Dwarves were")
    |> mes("ordered to forge for an evil")
    |> mes("organization in exchange")
    |> mes("for their village's safety.")
    |> next()
    |> mes("[Walker]")
    |> mes("Despite their incredible")
    |> mes("forging skills, the Dwarves")
    |> mes("had difficulty procuring the")
    |> mes("rare materials required to")
    |> mes("forge the weapons within")
    |> mes("the 15 day deadline.")
    |> next()
    |> mes("[Walker]")
    |> mes("Desperate for help, the")
    |> mes("Dwarves traveled to meet")
    |> mes("my father, a renown smith")
    |> mes("and adventurer at the time. He")
    |> mes("was sympathetic to their plight")
    |> mes("and gave them what they needed.")
    |> next()
    |> mes("[Walker]")
    |> mes("In gratitude for my father's")
    |> mes("help, the Dwarves taught my")
    |> mes("brothers how to create the")
    |> mes("doomed sword pentagram,")
    |> mes("but we could only complete")
    |> mes("it if we all worked together.")
    |> next()
    |> mes("[Walker]")
    |> mes("Sadly, I heard that the evil")
    |> mes("organization that forced the")
    |> mes("Dwarves to forge the swords")
    |> mes("killed them when they refused")
    |> mes("to give up their forging secrets. ")
    |> next()
    |> mes("[Walker]")
    |> mes("However, the Dwarves could")
    |> mes("not reveal that the Executioner")
    |> mes("was enchanted with a terrible")
    |> mes("curse powered by the Dwarves'")
    |> mes("hatred which threatens the life")
    |> mes("of Executioner's wielder.")
    |> next()
    |> mes("[Walker]")
    |> mes("Oh, don't worry too much.")
    |> mes("If you happen to obtain the")
    |> mes("Executioner, the seal should")
    |> mes("have weakened the curse")
    |> mes("enough so that it won't kill")
    |> mes("you that quickly. Well, then...")
    |> next()
    |> mes("[Walker]")
    |> mes("You should visit my brother")
    |> mes("Morf for the next part of the")
    |> mes("doomed sword pentagram.")
    |> mes("Morf should be easy to find,")
    |> mes("as he's usually drinking")
    |> mes("all day in Payon's tavern.")
    |> next()
    |> mes("[Walker]")
    |> mes("Please, take this scroll")
    |> mes("with the pentagram with you,")
    |> mes("and give my regards to Morf")
    |> mes("once you see him. If you do")
    |> mes("succeed in obtaining a doomed sword, use its power responsibly.")
    |> set_char_var(:dmdswrd_Q, 35)
    |> close()
  end
end
