defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.FHarrison do
  @moduledoc """
  F. Harrison, the bored gun lover who breaks a borrowed Butcher and rebuilds it stronger.

  ## Behavior

  - Asks a Gunslinger above base level 67 who carries a Butcher to lend it to him
    (`gun_na` 0 to 100).
  - Admits he broke it and lends his Crimson Bolt until the repair is done (101).
  - Lists the repair materials while the Lab Director looks for the Special Metal Rod
    (101 and 102).
  - With the rod found (103), takes 10 Steel, 2 Elunium, 1 Oridecon, 20 Coal and the Crimson
    Bolt, then hands over the improved Butcher on the next visit (104) and resets the quest.
  - Says nothing at any other stage, or to a Gunslinger with no Butcher to show.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
    - Lupus
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script quests/gunslinger_quests.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lighthalzen",
        x: 205,
        y: 284,
        dir: 6,
        sprite: 85,
        name: "F. Harrison",
        scope: :shared
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @oridecon 984
  @elunium 985
  @steel 999
  @coal 1003
  @crimson_bolt 13_102
  @butcher 13_158
  @repaired_butcher 13_159

  @repair_materials [{@steel, 10}, {@elunium, 2}, {@oridecon, 1}, {@coal, 20}]

  @impl true
  def on_talk(ctx), do: quest_progress(ctx, get_char_var(ctx, :gun_na, 0))

  defp quest_progress(ctx, 0) do
    cond do
      not gunslinger?(ctx) ->
        ctx
        |> mes("[F. Harrison]")
        |> mes("Man, I'm so bored...")
        |> mes("I wonder if there's anything")
        |> mes("interesting...")
        |> next()
        |> mes("[F. Harrison]")
        |> mes("Oh well... I'll just play with my")
        |> mes("beautiful 'Crimson Bolt'.")
        |> close()

      base_level(ctx) > 67 and count_item(ctx, @butcher) > 0 ->
        ask_for_butcher(ctx)

      true ->
        ctx
    end
  end

  defp quest_progress(ctx, 100) do
    if checkweight(ctx, [{@crimson_bolt, 1}]) == 0 do
      ctx
      |> mes("[F. Harrison]")
      |> mes("You are overweight.")
      |> mes("Even if I gave you the")
      |> mes("weapon, you cannot carry it.")
      |> mes("Please clear your inventory.")
      |> close()
    else
      confess(ctx)
    end
  end

  defp quest_progress(ctx, stage) when stage in [101, 102] do
    ctx
    |> list_repair_materials()
    |> mes("Talk to the 'Lab Director' for his")
    |> mes("assistance on the Rod.")
    |> close()
  end

  defp quest_progress(ctx, 103) do
    cond do
      not holds?(ctx, @repair_materials) ->
        ctx
        |> list_repair_materials()
        |> mes("Good thing you found the")
        |> mes("Special Metal Rod already.")
        |> close()

      count_item(ctx, @crimson_bolt) < 1 ->
        ctx
        |> mes("[F. Harrison]")
        |> mes("Aha! You got all the materials")
        |> mes("for me!")
        |> mes("... But where's my treasured")
        |> mes("'Crimson Bolt'!? I will not fix")
        |> mes("your Butcher for you if you don't")
        |> mes("bring it back to me!!")
        |> close()

      true ->
        ctx
        |> take(@repair_materials)
        |> delitem(@crimson_bolt, 1)
        |> set_char_var(:gun_na, 104)
        |> mes("[F. Harrison]")
        |> mes("Aha! You got all the materials")
        |> mes("for me! I'll get to the repair")
        |> mes("right away, please hold on...")
        |> close()
    end
  end

  defp quest_progress(ctx, 104) do
    if checkweight(ctx, [{@repaired_butcher, 1}]) == 0 do
      ctx
      |> mes("-You're overweight already.-")
      |> mes("-Come back after dropping some")
      |> mes("stuff first.-")
      |> close()
    else
      ctx
      |> set_char_var(:gun_na, 0)
      |> give_item(@repaired_butcher, 1)
      |> mes("[F. Harrison]")
      |> mes("Whew... Finally it's fixed, thanks")
      |> mes("to your effort. I'm very sorry")
      |> mes("for breaking it, and thank you")
      |> mes("for your effort. I feel guilty")
      |> mes("for just fixing it, so I added")
      |> mes("some extra power on it. I hope")
      |> mes("it'll work nicely for you.")
      |> mes("Well, enjoy it.")
      |> close()
    end
  end

  defp quest_progress(ctx, _stage), do: ctx

  defp ask_for_butcher(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[F. Harrison]")
      |> mes("Man, I'm so bored...")
      |> mes("I wonder if there's anything")
      |> mes("interesting...")
      |> next()
      |> mes("[F. Harrison]")
      |> mes("Eh? Are you a Gunslinger?")
      |> mes("I haven't seen that weapon")
      |> mes("in your hand before...")
      |> next()
      |> mes("[F. Harrison]")
      |> mes("May I take a look? Please?")
      |> mes("C'mon, let me take a look!")
      |> mes("I'm bored out of my mind here!")
      |> mes("Pleeeeeeeeeeeease~?")
      |> next()
      |> select(["No way.", "Here..."])

    if choice == 1 do
      ctx
      |> mes("[F. Harrison]")
      |> mes("Hah! You think you're the only")
      |> mes("one with a cool weapon!? Well")
      |> mes("I got my beautiful Crimson Bolt!")
      |> mes("Hmph!!")
      |> close()
    else
      ctx
      |> mes("[F. Harrison]")
      |> mes("Heheh... This is the newest")
      |> mes("development by Einbroch Firearms")
      |> mes("Lab, the so-called uncontrollable")
      |> mes("'Destroyer Butcher', eh?")
      |> mes("Interesting... VERY interesting...")
      |> next()
      |> mes("[F. Harrison]")
      |> mes("Hey, let me try it out for a")
      |> mes("bit, alright? Don't worry, I")
      |> mes("know how to handle weapons,")
      |> mes("I won't break it!")
      |> mes("That's that! Let's go~")
      |> delitem(@butcher, 1)
      |> set_char_var(:gun_na, 100)
      |> close()
    end
  end

  defp confess(ctx) do
    {ctx, _} =
      ctx
      |> mes("[F. Harrison]")
      |> mes("Hmm... Oh?")
      |> mes("Ahh...... Eh?")
      |> next()
      |> mes("[F. Harrison]")
      |> mes("Heheh... Hmm... Huh...?")
      |> next()
      |> select(["May I have my Butcher back now?"])

    ctx
    |> mes("[F. Harrison]")
    |> mes("Uh? Oh, umm... Heheh...")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("Th-that, huh? Eh... Heheh...")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("Ahahahah! I uh...")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("That thing! BOOM!")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("Bam bam! I was gonna fire it!")
    |> mes("Yeah!")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("But it resisted! So I went 'BAM!' with")
    |> mes("my hand! MUAHAHAHAH!!")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("And it broke...... *sob sob*")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("I call myself 'Dr. Everything' and")
    |> mes("I wanted to fix it myself, but I")
    |> mes("don't seem to have the materials")
    |> mes("to fix it... And the materials are")
    |> mes("so rare too... *sob sob*")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("Umm... I'm sorry for breaking")
    |> mes("it but... Could you get me the")
    |> mes("materials I need for fixing it?")
    |> mes("Bring me those items, and I can")
    |> mes("fix it, plus I'll modify it for")
    |> mes("you! I promise!!")
    |> next()
    |> mes("So please bring me the materials...")
    |> mes("*sob sob sob*")
    |> next()
    |> list_repair_materials()
    |> mes("I think only Lady Celena can")
    |> mes("make those rods......")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("But first, you'll need to talk")
    |> mes("to Lady Celena's assistant, the 'Lab Director',")
    |> mes("and ask for his help.")
    |> mes("That kid's a bit hysterical, but")
    |> mes("she'll be nice help if you talk")
    |> mes("to her nicely...")
    |> next()
    |> mes("[F. Harrison]")
    |> mes("I'm really sorry... Here, I'll")
    |> mes("lend you my prized weapon,")
    |> mes("'Crimson Bolt'. But make sure")
    |> mes("you bring all those materials")
    |> mes("to me once you find them all!")
    |> mes("Promise me!!!")
    |> set_char_var(:gun_na, 101)
    |> give_item(@crimson_bolt, 1)
    |> close()
  end

  defp list_repair_materials(ctx) do
    ctx
    |> mes("[F. Harrison]")
    |> mes("The materials I need are")
    |> mes("10 Steel, 2 Eluniums,")
    |> mes("1 Oridecon, 20 Coal...")
    |> mes("And a Special Metal Rod")
    |> mes("used in the Butcher...")
  end

  defp gunslinger?(ctx), do: Rathena.job_id(base_job(ctx)) == Rathena.job_id(:gunslinger)

  defp holds?(ctx, materials) do
    Enum.all?(materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp take(ctx, materials) do
    Enum.reduce(materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end
end
