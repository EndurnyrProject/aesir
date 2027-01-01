defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Phendark do
  @moduledoc """
  Phendark, Zealotus's beloved, whose spirit is so broken that he cowers in front of humans.

  ## Behavior

  - Once Zealotus has asked for help, a player who carries any whip can lash him.
  - Given 369 Dark Crystal Fragments on Rybio's advice, he eats them without lasting effect.
  - When Rybio then suggests reverse psychology, the player builds a rumor out of three menus.
    Hearing that Zealotus hates him, and being insulted to the end, restores his rage.
  - A rumor that only mildly troubles him opens the same insult menu; every other one ends the
    conversation.

  ## Credits

  - Original from rAthena, authors and Contributors
    - MasterOfMuppets
    - ultramage
    - L0ne_W0lf
    - Xantara
    - Muad_Dib
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gl_prison1",
        x: 97,
        y: 104,
        dir: 1,
        sprite: 1202,
        name: "Phendark",
        scope: :shared,
        unique_name: "Phendark#LhzHat"
      }
    ]

  @whips 1950..1971

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :ZLMASKQ, 0) do
      0 -> ctx |> cower() |> close()
      1 -> plead_poverty(ctx)
      2 -> despair_of_humans(ctx)
      3 -> meet_crystal_bearer(ctx)
      4 -> wonder_about_crystals(ctx)
      5 -> start_rumor(ctx)
      step when step > 5 -> rage_at_zealotus(ctx)
      _ -> ctx
    end
  end

  defp player_tag(ctx), do: "[#{char_name(ctx, 0)}]"

  defp cower(ctx) do
    ctx
    |> mes("[Phendark]")
    |> mes("Huh? Oh no!")
    |> mes("Another h-human?!")
    |> mes("P-please! S-stay away,")
    |> mes("don't come near me!")
  end

  defp plead_poverty(ctx) do
    ctx =
      ctx
      |> cower()
      |> next()
      |> mes("[Phendark]")
      |> mes("I... I swear!")
      |> mes("I'm not carrying any")
      |> mes("rare items or stuff you")
      |> mes("can wear, so please don't")
      |> mes("beat me! I... Oh my god, you")
      |> mes("don't believe me, don't you?")
      |> next()
      |> mes("[Phendark]")
      |> mes("You humans never leave")
      |> mes("me alone! Why do you have")
      |> mes("to bully me like this?! I'm")
      |> mes("honestly not carrying anything")
      |> mes("of value! Z-Zealotus, please!")
      |> mes("Zealotus, heeeeeelp me~!")
      |> emotion(:cry)

    if carrying_whip?(ctx), do: crack_whip(ctx), else: close(ctx)
  end

  defp carrying_whip?(ctx), do: Enum.any?(@whips, &(count_item(ctx, &1) > 0))

  defp crack_whip(ctx) do
    ctx
    |> next()
    |> mes(player_tag(ctx))
    |> mes("You're pathetic!")
    |> mes("Aren't you supposed")
    |> mes("to be a monster? You know")
    |> mes("what Zealotus would do if")
    |> mes("she were actually here?")
    |> next()
    |> mes("[Phendark]")
    |> mes("^333333*Sniff...*^000000")
    |> mes("P-probably...")
    |> mes("Probably whip me.")
    |> next()
    |> mes("^3355FFYou nonchalantly^000000")
    |> mes("^3355FFbrandish your Whip.^000000")
    |> next()
    |> mes(player_tag(ctx))
    |> mes("That's right.")
    |> next()
    |> mes("^3355FF*Snap!*")
    |> mes("*Snap!*")
    |> mes("*Crack crack crack!*")
    |> mes("*Snap snap snap crack!*^000000")
    |> next()
    |> mes("[Phendark]")
    |> mes("Oh! That stinging pain")
    |> mes("that burns with bloodlust!")
    |> mes("It's almost as good as")
    |> mes("Zealtos's whip of love!")
    |> next()
    |> mes("[Phendark]")
    |> mes("Zealotus...")
    |> mes("She must be pissed")
    |> mes("at me, but I just can't")
    |> mes("stop being afraid of all")
    |> mes("you humans! Damn it all!")
    |> set_char_var(:ZLMASKQ, 2)
    |> close()
  end

  defp despair_of_humans(ctx) do
    ctx
    |> mes("[Phendark]")
    |> mes("Humans...")
    |> mes("They're everywhere!")
    |> mes("You guys--I can't...")
    |> mes("You're torturing me!")
    |> emotion(:cry)
    |> close()
  end

  defp meet_crystal_bearer(ctx) do
    if count_item(ctx, 7315) >= 369, do: fear_crystal_bearer(ctx), else: despair_of_humans(ctx)
  end

  defp fear_crystal_bearer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Phendark]")
      |> mes("Y-you again!")
      |> mes("Why do you hound me?!")
      |> mes("Th-there's nothing I can")
      |> mes("give you, so please don't")
      |> mes("hurt me! Oh, oh p-please...!")
      |> emotion(:profusely_sweat)
      |> next()
      |> select(["Feed him Dark Crystal Fragment.", "Threaten him."])

    case choice do
      1 -> eat_crystals(ctx)
      2 -> face_threat(ctx)
      _ -> ctx
    end
  end

  defp eat_crystals(ctx) do
    ctx
    |> mes("[Phendark]")
    |> mes("What...? You want")
    |> mes("me to eat these?")
    |> mes("It doesn't seem natural,")
    |> mes("but if Rybio says I should,")
    |> mes("it might not be that bad.")
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("[Phendark]")
    |> mes("What's supposed to")
    |> mes("happen now? My inner")
    |> mes("demon is supposed to")
    |> mes("awaken by eating these?")
    |> mes("That sounds ridiculous!")
    |> mes("Though, I did just eat crystal.")
    |> next()
    |> mes("[Phendark]")
    |> mes("Wh-whoa. Ugh!")
    |> mes("My chest! Something's")
    |> mes("burning inside! I c-can't--!")
    |> mes("Can't think straight... I'm...")
    |> mes("Slowly... Losing my humanity!")
    |> next()
    |> mes("[Phendark]")
    |> mes("Huh... Huuurg--!")
    |> mes("Huk-huk! Heeeeh!")
    |> mes("Heeeeeh! Waaoooooh!")
    |> next()
    |> mes("[Phendark]")
    |> mes("...")
    |> mes("Grrrrr...!")
    |> next()
    |> mes("[Phendark]")
    |> mes("^333333*Pant pant*^000000")
    |> mes("What... just...")
    |> mes("What happened?")
    |> set_char_var(:ZLMASKQ, 4)
    |> delitem(7315, 369)
    |> close()
  end

  defp face_threat(ctx) do
    ctx
    |> mes(player_tag(ctx))
    |> mes("So what happens")
    |> mes("if I don't decide not")
    |> mes("to hurt you? Whatcha")
    |> mes("gonna do then, huh?")
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("[Phendark]")
    |> mes("S-stop it!")
    |> mes("Just--Just stop it!")
    |> close()
  end

  defp wonder_about_crystals(ctx) do
    ctx
    |> mes("[Phendark]")
    |> mes("My chest was on fire,")
    |> mes("like I was, I dunno,")
    |> mes("burning with anger or")
    |> mes("something. It's gone")
    |> mes("now, but what were")
    |> mes("those crystals?")
    |> close()
  end

  defp start_rumor(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Phendark]")
      |> mes("You again? Oh no,")
      |> mes("you're not going to hurt")
      |> mes("me or make me eat those")
      |> mes("weird crystals again, are you?")
      |> next()
      |> mes("^3131FF#{player_tag(ctx)}^000000")
      |> select(["Rybio", "Injustice", "Zealotus"])

    case choice do
      1 -> ctx |> mes("Rybio") |> choose_feeling(0)
      2 -> ctx |> mes("Injustice") |> choose_feeling(0)
      3 -> ctx |> mes("Zealotus") |> choose_feeling(1)
      _ -> ctx
    end
  end

  defp choose_feeling(ctx, score) do
    {ctx, choice} = select(ctx, ["hates", "likes"])

    case choice do
      1 -> ctx |> mes("hates") |> choose_target(score + 2)
      2 -> ctx |> mes("likes") |> choose_target(score + 1)
      _ -> ctx
    end
  end

  defp choose_target(ctx, score) do
    {ctx, choice} = select(ctx, ["Rybio.", "Injustice.", "Phendark.", "Zealotus."])

    case choice do
      1 -> ctx |> mes("Rybio.") |> react_to_rumor(score)
      2 -> ctx |> mes("Injustice.") |> react_to_rumor(score)
      3 -> ctx |> mes("Phendark.") |> react_to_rumor(score + 1)
      4 -> ctx |> mes("Zealotus.") |> next() |> react_to_rumor(score)
      _ -> ctx
    end
  end

  defp react_to_rumor(ctx, 1) do
    ctx
    |> mes("[Phendark]")
    |> mes("I don't think")
    |> mes("congratulations are")
    |> mes("in order, but I guess")
    |> mes("that's good news to hear.")
    |> mes("Still, what a surprise!")
    |> close()
  end

  defp react_to_rumor(ctx, 2) do
    ctx
    |> mes("[Phendark]")
    |> mes("Hey...!")
    |> mes("I don't know if")
    |> mes("that's something")
    |> mes("I want to hear about!")
    |> insult_or_apologize()
  end

  defp react_to_rumor(ctx, 3) do
    ctx
    |> mes("[Phendark]")
    |> mes("I can't believe")
    |> mes("something like that!")
    |> mes("Oh, that doesn't matter.")
    |> mes("Zealotus is too good for me.")
    |> mes("I'm not even worthy of tasting")
    |> mes("the sting of her Love Whip.")
    |> emotion(:cry)
    |> close()
  end

  defp react_to_rumor(ctx, 4) do
    ctx
    |> mes("[Phendark]")
    |> mes("...")
    |> mes("......")
    |> mes("Hates me?")
    |> mes("N-no, that can't--")
    |> mes("I didn't, that doesn't--")
    |> next()
    |> insult_or_apologize()
  end

  defp react_to_rumor(ctx, _score) do
    ctx
    |> mes("[Phendark]")
    |> mes("Huh...?")
    |> mes("What is that")
    |> mes("supposed to mean?")
    |> close()
  end

  defp insult_or_apologize(ctx) do
    {ctx, choice} = select(ctx, ["Insult him.", "Apologize."])

    case choice do
      1 -> question_his_worth(ctx)
      2 -> apologize(ctx)
      _ -> ctx
    end
  end

  defp question_his_worth(ctx) do
    {ctx, choice} =
      ctx
      |> mes(player_tag(ctx))
      |> mes("First of all,")
      |> mes("what exactly sets")
      |> mes("you apart from all the")
      |> mes("other eligible monsters")
      |> mes("that she can choose from?")
      |> mes("Not like you're much better...")
      |> next()
      |> mes("[Phendark]")
      |> mes("...")
      |> mes("......")
      |> next()
      |> select(["Break his pride.", "Tell him you were joking."])

    case choice do
      1 -> break_his_pride(ctx)
      2 -> admit_joking(ctx)
      _ -> ctx
    end
  end

  defp break_his_pride(ctx) do
    {ctx, choice} =
      ctx
      |> mes("^3131FF#{player_tag(ctx)}^000000")
      |> mes("I mean, there are guys")
      |> mes("like Bloody Murderer out")
      |> mes("there who are more evil")
      |> mes("than you, and best of all,")
      |> mes("not afraid of humans!")
      |> next()
      |> select([
        "Go for the low blow.",
        "Try to salvage his confidence."
      ])

    case choice do
      1 -> restore_rage(ctx)
      2 -> salvage_confidence(ctx)
      _ -> ctx
    end
  end

  defp restore_rage(ctx) do
    ctx
    |> mes(player_tag(ctx))
    |> mes("You know, me and Zealotus")
    |> mes("were actually talking about")
    |> mes("you recently. She told me that")
    |> mes("the sight of you makes her")
    |> mes("feel sick! I mean, what kind")
    |> mes("of monster is afraid of humans?")
    |> next()
    |> mes(player_tag(ctx))
    |> mes("Now you've reached the")
    |> mes("point where even Injustice")
    |> mes("is manlier than you now,")
    |> mes("if you know what I mean!")
    |> mes("Hahahahahahahahaha!")
    |> next()
    |> mes("[Phendark]")
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("[Phendark]")
    |> mes("...")
    |> mes("......")
    |> mes(".........")
    |> next()
    |> mes("[Phendark]")
    |> mes("...")
    |> mes("......")
    |> mes(".........")
    |> mes("............")
    |> next()
    |> mes("[Phendark]")
    |> mes("GRRRRRR!")
    |> mes("THAT'S ENOUGH!")
    |> emotion(:anger)
    |> next()
    |> mes("[Phendark]")
    |> mes("I don't care who the")
    |> mes("hell she is, I'm going")
    |> mes("to see Zealotus and give")
    |> mes("that tramp a piece of my")
    |> mes("mind! Grrrr! She'll be sorry!")
    |> set_char_var(:ZLMASKQ, 6)
    |> emotion(:fret)
    |> close()
  end

  defp salvage_confidence(ctx) do
    ctx
    |> mes("^3131FF#{player_tag(ctx)}^000000")
    |> mes("But know that I think")
    |> mes("about it, maybe you look")
    |> mes("much tougher than that")
    |> mes("Bloody Murderer guy.")
    |> next()
    |> mes("[Phendark]")
    |> mes("*Sniff sniff*")
    |> mes("You really think so?")
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes(player_tag(ctx))
    |> mes("...Yeeeeeah.")
    |> close()
  end

  defp admit_joking(ctx) do
    ctx
    |> mes(player_tag(ctx))
    |> mes("But now that I think")
    |> mes("about it, you actually")
    |> mes("are much better than all")
    |> mes("those other monsters.")
    |> mes("That stuff I said before?")
    |> mes("I was just kidding you.")
    |> next()
    |> mes("[Phendark]")
    |> mes("^333333*Sniff!*^000000")
    |> mes("You're...")
    |> mes("Not helping!")
    |> close()
  end

  defp apologize(ctx) do
    ctx
    |> mes(player_tag(ctx))
    |> mes("I...")
    |> mes("I was just kidding!")
    |> mes("How could she hate")
    |> mes("somebody like you?")
    |> next()
    |> mes("[Phendark]")
    |> mes("No... No.")
    |> mes("You're right.")
    |> mes("I don't deserve love.")
    |> mes("Not from Zealotus or")
    |> mes("from anybody else...")
    |> close()
  end

  defp rage_at_zealotus(ctx) do
    ctx
    |> mes("[Phendark]")
    |> mes("Zealotus! How dare")
    |> mes("she say those things")
    |> mes("against me! Less manly")
    |> mes("than Injustice?! I'll just")
    |> mes("have to prove her wrong!")
    |> mes("Out the way, pithy human!")
    |> close()
  end
end
