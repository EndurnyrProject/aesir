defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwordsQuest.OldMan do
  @moduledoc """
  Morf, the hard-drinking second brother, continues the doomed sword pentagram.

  ## Behavior

  - Asks for Yellow Potions to sober up before he works on the pentagram.
  - Takes the materials for the second part, then finishes it after a random number of visits.
  - Sends the player to his brother Huey in Morocc and comments on later progress.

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
        map: "payon",
        x: 248,
        y: 159,
        dir: 1,
        sprite: 120,
        name: "Old Man",
        scope: :shared,
        unique_name: "Old Man#magum1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :dmdswrd_Q, 0) do
      35 ->
        ctx
        |> mes("[Old Man]")
        |> mes("Wha--? Who are")
        |> mes("you? Whaddya want?")
        |> mes("Lemme alone so I can")
        |> mes("drink in peace! ^333333*Urp*^000000")
        |> next()
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("Um, excuse me, but are")
        |> mes("you Morf? I'm been sent")
        |> mes("by your brother, Walker,")
        |> mes("to ask if you can help")
        |> mes("me with this pentagram.")
        |> next()
        |> mes("[Old Man]")
        |> mes("Huh...? Lemme see...")
        |> mes("Oh. This is Walker's")
        |> mes("work alright. Y-you really")
        |> mes("want a doomed sword, huh?")
        |> mes("A-and that's really the Seal")
        |> mes("of Muriel you have there?")
        |> next()
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("Oh, the Seal!")
        |> mes("Here, take a look")
        |> mes("if you want. If it's")
        |> mes("not the real thing, then")
        |> mes("I went through a lot of")
        |> mes("trouble to get a fake.")
        |> next()
        |> mes("[Old Man]")
        |> mes("Arrrgh! That's the real")
        |> mes("thing! Does this mean")
        |> mes("I have to really work on")
        |> mes("this now?! I'm still drunk!")
        |> mes("Damn... I guess I have no")
        |> mes("choice but to sober up.")
        |> next()
        |> mes("[Old Man]")
        |> mes("Ugh... But I'm gonna")
        |> mes("have such a hangover.")
        |> mes("Hey! Bring me 20 Yellow")
        |> mes("Potions so I can nurse")
        |> mes("the headache I'm gonna")
        |> mes("have! I'll need them so bad...")
        |> set_char_var(:dmdswrd_Q, 36)
        |> close()

      36 ->
        sober_up(ctx)

      37 ->
        collect_materials(ctx)

      38 ->
        check_progress(ctx)

      39 ->
        ctx
        |> mes("[Morf]")
        |> mes("If you really want to")
        |> mes("finish that pentagram,")
        |> mes("then find my youngest")
        |> mes("brother Huey in Morocc.")
        |> mes("He should help you out.")
        |> mes("I mean, if I did, then he will!")
        |> close()

      40 ->
        ctx
        |> mes("[Morf]")
        |> mes("You actually found")
        |> mes("Huey? How's my little")
        |> mes("baby brother doing? Well,")
        |> mes("if he's fine, then make him")
        |> mes("finish that pentagram. I don't want all my work to go to waste!")
        |> close()

      stage when stage in 42..44 ->
        ctx
        |> mes("[Morf]")
        |> mes("It's good to hear")
        |> mes("that Huey is fine and")
        |> mes("that nothing's wrong with")
        |> mes("his health. In that case,")
        |> mes("he should be writing me")
        |> mes("and Walker more often!")
        |> close()

      45 ->
        ctx
        |> mes("[Morf]")
        |> mes("Now that you have one")
        |> mes("of those doomed swords,")
        |> mes("I want you to only use it for")
        |> mes("the right reasons. The curses")
        |> mes("of the swords are most dangerous when your conviction wavers.")
        |> close()

      _ ->
        ctx
        |> mes("[Old Man]")
        |> mes("Arrrrrrrrrghhhh~!")
        |> mes("My heart freakin' hurts!")
        |> mes("Times like these, I sure")
        |> mes("could use a Yellow Potion to")
        |> mes("help cope with my hangovers.")
        |> mes("C'mon, I freakin' need my meds!")
        |> close()
    end
  end

  defp sober_up(ctx) do
    if count_item(ctx, 503) > 19 do
      ctx
      |> mes("[Old Man]")
      |> mes("Oh, thank goodness you've")
      |> mes("brought me the potions! Now,")
      |> mes("these'll help me cope with the")
      |> mes("unfamiliar sensation that you")
      |> mes("people call sobriety. Ugh...")
      |> mes("I can think clearly... Damn!")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("......")
      |> mes(".........")
      |> mes("............")
      |> next()
      |> mes("[Old Man]")
      |> mes("Gimme the scroll")
      |> mes("with the pentagram.")
      |> mes("Let's see, here. Hey,")
      |> mes("Walker did a great job")
      |> mes("on this. Alright, listen.")
      |> mes("This is what I need from you...")
      |> next()
      |> list_materials()
      |> next()
      |> mes("[Old Man]")
      |> mes("You have to bring me")
      |> mes("those items so that I can")
      |> mes("continue forming the doomed")
      |> mes("sword pentagram. I'll just be")
      |> mes("waiting for you right here.")
      |> delitem(503, 20)
      |> set_char_var(:dmdswrd_Q, 37)
      |> close()
    else
      ctx
      |> mes("[Old Man]")
      |> mes("Arrrgh! Did you bring")
      |> mes("me 20 Yellow Potions?")
      |> mes("This hangover is getting")
      |> mes("worse and worse! H-hurry")
      |> mes("up and get me my meds!")
      |> close()
    end
  end

  defp collect_materials(ctx) do
    if count_item(ctx, 7022) > 2 and count_item(ctx, 1003) > 0 and count_item(ctx, 1019) > 2 and
         count_item(ctx, 7021) > 0 and count_item(ctx, 7002) > 49 do
      forge_pentagram(ctx)
    else
      ctx
      |> mes("[Old Man]")
      |> mes("What, did you forget")
      |> mes("what I need? Grrr, I'll")
      |> mes("tell you again, but you")
      |> mes("better not forget this time!")
      |> next()
      |> list_materials()
      |> close()
    end
  end

  defp list_materials(ctx) do
    ctx
    |> mes("[Old Man]")
    |> mes("^FF00001 Coal^000000,")
    |> mes("^FF00003 Trunks^000000,")
    |> mes("^FF00003 Old Hilts^000000,")
    |> mes("^FF000050 Orge Teeth^000000, and")
    |> mes("^FF00001 Foolishness of the Blind^000000.")
  end

  defp forge_pentagram(ctx) do
    ctx
    |> mes("[Morf]")
    |> mes("Hey, you've brought")
    |> mes("everything? Good, the")
    |> mes("sooner I get this done,")
    |> mes("the sooner I can get back")
    |> mes("to drinking. All you need")
    |> mes("to do now is sit and wait.")
    |> next()
    |> mes("[Morf]")
    |> mes("Alright. Let's get...")
    |> mes("Started? Where did I put")
    |> mes("that thing I needed? Um...")
    |> mes("Ah, there we go. Hrrrm...")
    |> next()
    |> hammer()
    |> wait_in_silence()
    |> hammer()
    |> polish()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Excuse me...")
    |> mes("But is it almost done?")
    |> next()
    |> wait_in_silence()
    |> hammer()
    |> polish()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("H-hey, when is this")
    |> mes("thing going to be finished?")
    |> mes("Isn't it about time already?")
    |> next()
    |> mes("[Morf]")
    |> mes("Hey! Be patient,")
    |> mes("you can't rush")
    |> mes("perfection. It'll")
    |> mes("take as long as it")
    |> mes("has to. But yeah,")
    |> mes("I'm almost finished...")
    |> next()
    |> wait_in_silence()
    |> mes("[Morf]")
    |> mes("Just...")
    |> mes("Just give me a")
    |> mes("few more minutes...")
    |> delitem(7022, 3)
    |> delitem(1003, 1)
    |> delitem(1019, 3)
    |> delitem(7021, 1)
    |> delitem(7002, 50)
    |> set_char_var(:dmdswrd_Q, 38)
    |> close()
  end

  defp hammer(ctx) do
    ctx
    |> mes("^3355FF*Scheeeezzzz*")
    |> mes("*Clang Clang*")
    |> mes("*Rattle Rattle*")
    |> mes("*Th-thump thump*^000000")
    |> next()
    |> mes("^3355FF*Crrrrrrunch*")
    |> mes("*Sh-sh-sh-shoom*")
    |> mes("*Rub-rub-rub-rub*")
    |> mes("*Flip ka-chink*^000000")
    |> next()
  end

  defp polish(ctx) do
    ctx
    |> mes("^3355FF*Rub Rub Rub Rub*")
    |> mes("*Rub-Rub-Rub-Rub*")
    |> mes("*Rub Rub Rub Rub*")
    |> mes("*Rub-Rub-Rub-Rub*")
    |> mes("*Rub Rub Rub Rub*")
    |> mes("*Rub-Rub-Rub-Rub*^000000")
    |> next()
    |> mes("^3355FF*Rub-Rub-Rub-Rub*")
    |> mes("*Rub Rub Rub Rub*")
    |> mes("*Rub-Rub-Rub-Rub*")
    |> mes("*Rub Rub Rub Rub*")
    |> mes("*Rub-Rub-Rub-Rub*")
    |> mes("*Rub Rub Rub Rub*^000000")
    |> next()
  end

  defp wait_in_silence(ctx) do
    ctx
    |> mes(".........")
    |> mes("............")
    |> mes("...............")
    |> mes("..................")
    |> next()
  end

  defp check_progress(ctx) do
    case Enum.random(1..10) do
      roll when roll in [1, 10] ->
        finish_pentagram(ctx)

      2 ->
        ctx
        |> mes("[Morf]")
        |> mes("Be patient, youngster,")
        |> mes("I need more time! Don't")
        |> mes("you understand that if")
        |> mes("I screw up this pentagram,")
        |> mes("you'll have to start all over")
        |> mes("again? Yeah, that's right~")
        |> close()

      3 ->
        ctx
        |> mes("[Morf]")
        |> mes("Not... Done... Yet.")
        |> mes("It'll be done when it's")
        |> mes("done, okay? Why don't you")
        |> mes("take a walk or something")
        |> mes("to kill the time, yeah?")
        |> close()

      4 ->
        ctx
        |> mes("[Morf]")
        |> mes("Yeah, you know what?")
        |> mes("It's time for another break.")
        |> mes("Let me rest my cramped hands")
        |> mes("and enjoy one of these Yellow")
        |> mes("Potions that you've brought")
        |> mes("me. Yep, that's a good idea.")
        |> close()

      5 ->
        ctx
        |> mes("[Morf]")
        |> mes("Look...")
        |> mes("If you're just")
        |> mes("gonna stand there")
        |> mes("and breathe down my")
        |> mes("neck while I'm working,")
        |> mes("you might as well be useful.")
        |> next()
        |> mes("[Mork]")
        |> mes("Bring me some")
        |> mes("snacks or something,")
        |> mes("or get the hell out of")
        |> mes("here until I'm done!")
        |> close()

      6 ->
        ctx
        |> mes(".........")
        |> mes("............")
        |> mes("...............")
        |> next()
        |> mes("^3355FFMorf has fallen")
        |> mes("into a deep sleep.^000000")
        |> close()

      7 ->
        ctx
        |> mes("[Morf]")
        |> mes("No...")
        |> mes("Still not done.")
        |> mes("Just like the last")
        |> mes("time you asked.")
        |> mes("Just... Wait...")
        |> close()

      8 ->
        ctx
        |> mes(".........")
        |> mes("............")
        |> mes("...............")
        |> next()
        |> mes("^3355FFMorf has fallen")
        |> mes("into a pretty restful")
        |> mes("slumber that he seems")
        |> mes("to be thoroughly enjoying.^000000")
        |> close()

      9 ->
        ctx
        |> mes("[Morf]")
        |> mes("You can see my hands, right?")
        |> mes("When they're not busy trying")
        |> mes("to finish this pentagram, that's probably a sign meaning that ")
        |> mes("I'm finished. Lookee, they're")
        |> mes("moving, still moving, see that?")
        |> close()
    end
  end

  defp finish_pentagram(ctx) do
    ctx
    |> mes("[Morf]")
    |> mes("Ooh, my back~!")
    |> mes("The searing pain!")
    |> mes("It looks like I have")
    |> mes("no choice but to take")
    |> mes("a break. That's why you")
    |> mes("shouldn't be pushing me!")
    |> next()
    |> mes("[Morf]")
    |> mes("Hey, while we've got some")
    |> mes("time, let me tell you a story")
    |> mes("about Mysteltainn, one of the")
    |> mes("doomed swords that you may")
    |> mes("receive if you manage to")
    |> mes("complete the pentagram.")
    |> next()
    |> mes("[Morf]")
    |> mes("Now, Mysteltainn is the")
    |> mes("name of the tree from which")
    |> mes("the twig that was used to")
    |> mes("kill Baldur, god of light, was")
    |> mes("obtained. It was the only")
    |> mes("thing that could harm Baldur...")
    |> next()
    |> mes("[Morf]")
    |> mes("From what I remember, the")
    |> mes("god Loki plotted to kill Baldur")
    |> mes("because he was jealous of")
    |> mes("the god of light that every")
    |> mes("living thing and inanimate")
    |> mes("object seemed to adore.")
    |> next()
    |> mes("[Morf]")
    |> mes("Loki tricked Baldur's mother")
    |> mes("into revealing Baldur's secret")
    |> mes("weakness. Now, the gods regularly made a game of throwing objects")
    |> mes("like darts at Baldur since he was immune to everything else.")
    |> next()
    |> mes("[Morf]")
    |> mes("When he learned that")
    |> mes("Mysteltainn could be used")
    |> mes("to kill Baldur, he took one of")
    |> mes("its twigs and tricked Baldur's")
    |> mes("blind brother into throwing it at Baldur in one of their games.")
    |> next()
    |> mes("[Morf]")
    |> mes("And so...")
    |> mes("That was how the")
    |> mes("god of light was killed.")
    |> mes("By Loki's trickery and the")
    |> mes("foolishness of the blind.")
    |> mes("That's Mysteltainn's story.")
    |> next()
    |> mes("[Morf]")
    |> mes("Now, if you do happen to")
    |> mes("get the Mysteltainn doomed")
    |> mes("sword from its seal, it won't")
    |> mes("be as powerful as the original")
    |> mes("one that, you know, killed a")
    |> mes("god. It can't be reproduced...")
    |> next()
    |> mes("[Morf]")
    |> mes("However, the fascimile is")
    |> mes("incredibly powerful, and you")
    |> mes("must make sure that you wield")
    |> mes("it responsibly. Now, I know")
    |> mes("you must be upset that I've")
    |> mes("taken so long to do this...")
    |> next()
    |> mes("[Morf]")
    |> mes("Please understand that")
    |> mes("I'm pretty old now, and that")
    |> mes("pentagram work isn't exactly")
    |> mes("easy. Anyway, my part is done.")
    |> mes("Now you gotta find Huey,")
    |> mes("my youngest brother.")
    |> next()
    |> mes("[Morf]")
    |> mes("Huey's been traveling")
    |> mes("around, but last I heard, he")
    |> mes("was in Morocc. If you can")
    |> mes("find him, he can complete")
    |> mes("this pentagram for you. Well,")
    |> mes("care now, and good luck.")
    |> set_char_var(:dmdswrd_Q, 39)
    |> close()
  end
end
