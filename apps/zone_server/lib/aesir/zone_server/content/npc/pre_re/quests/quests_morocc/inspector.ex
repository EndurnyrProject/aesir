defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Inspector do
  @moduledoc """
  The Inspector of the Prontera Royal Court appoints adventurers to appraise the next king.

  ## Behavior

  - Gives adventurers above base level 89 a personality test at once; weaker ones must first
    bring 2 Reins from Glastheim.
  - Describes the character shown by the twelve answers. Every result qualifies.
  - Explains the appraiser's duties, then opens the interviews with the seven princes.
  - Takes the report on the princes and asks for a second appraisal of all but two of them.
  - Rewards base experience by level for the news about Ahrum and Ernst.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Euphy
    - Capuche
    - zackdreaver

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  - Fixed the renewal experience tier `BaseLevel > 99`, which dropped level 99 to the lowest
    reward; it now reads `BaseLevel >= 99`, as the classic tiers do
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_castle",
        x: 117,
        y: 163,
        dir: 5,
        sprite: 755,
        name: "Inspector",
        scope: :pre_renewal,
        unique_name: "Inspector#prince"
      }
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @interview_quests 10005..10011

  @personality_test [
    {[
       "What do you think is the",
       "most important thing to consider",
       "as a leader of a hunt party?"
     ],
     [
       {"Strength and characteristics of the monster.", :reason},
       {"Efficiency of the hunt.", :stability},
       {"What we can get from the hunt.", :bravery}
     ]},
    {["What if we lose a party member", "during battle?"],
     [
       {"Keep fighting until we can do it.", :bravery},
       {"Find a new place and try differently.", :reason},
       {"Stop hunting and replenish.", :stability}
     ]},
    {["What you get as a result of the hunt..."],
     [
       {"Share it as agreed prior.", :reason},
       {"I don't want to care for sharing.", :stability},
       {"Give it to the member that needs it.", :bravery}
     ]},
    {["What type of job class member", "has to be cured while the enemy still lives?"],
     [
       {"Priest, healer class.", :reason},
       {"Hunter, damage dealer.", :bravery},
       {"Lord Knight, tanker.", :stability}
     ]},
    {["Whom do you want to befriend the most?"],
     [
       {"A strong person.", :bravery},
       {"An experienced person.", :reason},
       {"A kind person.", :stability}
     ]},
    {["What was your ability that helped", "you the most during your training?"],
     [
       {"Relationships with people.", :stability},
       {"Plenty of information gathering.", :reason},
       {"Discernment and driving force.", :bravery}
     ]},
    {["How do you give encouragement to others, usually?"],
     [
       {"Refer to a past failure.", :reason},
       {"Hesitating is the worst thing.", :bravery},
       {"You are not alone.", :stability}
     ]},
    {["What is an ultimate virtue", "in your life?"],
     [
       {"Growth of oneself.", :bravery},
       {"World peace.", :stability},
       {"The pursuit of truth.", :reason}
     ]},
    {["What would you want to keep", "the most if you were on a ", "deserted island?"],
     [{"Map", :reason}, {"Flint", :stability}, {"Weapon", :bravery}]},
    {["What type of story do you like the most?"],
     [
       {"Love story.", :stability},
       {"Heroic epic.", :bravery},
       {"Religious tale.", :reason}
     ]},
    {["You've come to engage the", "new monster in a new area.", "What do you do?"],
     [
       {"Attack first.", :bravery},
       {"Observe from a distance.", :reason},
       {"Flee away.", :stability}
     ]},
    {["What has to be done first when", "ruling the Rune-Midgarts kingdom?"],
     [
       {"Dominate countries by reinforcing militia.", :bravery},
       {"Advancement of economy and technology.", :reason},
       {"Keep public security firm.", :stability}
     ]}
  ]

  @impl true
  def on_talk(ctx) do
    if checkquest(ctx, 10004) in [0, 1] do
      receive_report(ctx)
    else
      continue_quest(ctx, get_char_var(ctx, :nk_prince, 0))
    end
  end

  defp receive_report(ctx) do
    ctx
    |> mes("[Inspector]")
    |> mes("Judge!")
    |> mes("How goes it? I don't think it is easy to meet seven candidates and appraise them.")
    |> next()
    |> mes("[Inspector]")
    |> mes("Ha. Are you done?")
    |> mes("You are a fast worker, getting the job done!")
    |> next()
    |> mes("[Inspector]")
    |> mes("Let me have the scoop on the candidates~")
    |> next()
    |> mes("-I talked about my impression")
    |> mes("of the candidates for prince,")
    |> mes("to the Inspector, right away.")
    |> mes("I'm sure, I only give clear")
    |> mes("and concise facts to him.-")
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "Hmm... is that so? What you've said has helped me a lot. Thank you for your hard work."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes("By the way, I happened")
    |> mes("to hear a rumor about")
    |> mes(
      "Prince Eigen Ahrum of the Walter family. Could you appraise all the candidates, one more time? I need this done urgently."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "Now the whole picture may change... Others must probably be the same. But I worry about Eigen Ahrum because I can't neglect any rumors about any candidate."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes("Okay, so... please go in there one more time.")
    |> completequest(10004)
    |> setquest(10018)
    |> setquest(10019)
    |> setquest(10020)
    |> setquest(10021)
    |> setquest(10022)
    |> close()
  end

  defp continue_quest(ctx, stage) when stage < 2, do: question_visitor(ctx, stage)

  defp continue_quest(ctx, 2) do
    ctx =
      ctx
      |> mes("[Inspector]")
      |> mes("Ahh, you came to meet me before huh? I guess you've already been to Glastheim.")
      |> next()
      |> mes("[Inspector]")
      |> mes("Do you have the 2 reins I mentioned?")
      |> next()

    if count_item(ctx, 1064) > 1 do
      ctx
      |> mes("[Inspector]")
      |> mes("Ooh!")
      |> mes("Frankly, I didn't expect you to bring them. You are great.")
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "Alright, good. You proved your strength for yourself. Now you passed one exam. All but one."
      )
      |> delitem(1064, 2)
      |> set_char_var(:nk_prince, 3)
      |> changequest(10001, 10002)
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "The judge to appraise princes should build up his character too. Strength cannot cover everything. Personality should come along with it"
      )
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "In a sense, the next examination is to test your character. It is just a series of simple questions, but relax first, and be prepared mentally... then come and talk to me again."
      )
      |> close()
    else
      ctx
      |> mes("[Inspector]")
      |> mes(
        "You've never even taken such a dangerous mission before! How dare you think you could come to this place? I don't think you can take the job of evaluating princes."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("Now, you can come back later.")
      |> close()
    end
  end

  defp continue_quest(ctx, 3) do
    ctx
    |> mes("[Inspector]")
    |> mes("Now are you ready?")
    |> mes("This test is not that hard though...")
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "This is done to know your attitude and behavior in certain situations. Listen carefully to my questions, and answer frankly in regards to the episodes of your trip."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes("Now, let me begin.")
    |> next()
    |> take_personality_test(10002)
  end

  defp continue_quest(ctx, 4) do
    ctx
    |> mes("[Inspector]")
    |> mes("Welcome...")
    |> mes("I will give you some")
    |> mes("instructions on what to do,")
    |> mes("and what one has to be careful with, when dealing with princes. Pay attention to me.")
    |> next()
    |> mes("[Inspector]")
    |> mes("I will answer your questions first.")
    |> next()
    |> answer_questions(:uninstructed)
  end

  defp continue_quest(ctx, 7) do
    ctx =
      ctx
      |> mes("[Inspector]")
      |> mes("How is it going?")
      |> mes(
        "Grading someone is not a piece of cake. It's real hard work indeed. You do the hard work for our country."
      )
      |> next()

    if get_char_var(ctx, :nkprince_eisen, 0) == 15 and checkquest(ctx, 10025) in [0, 1] do
      hear_final_report(ctx)
    else
      ctx
      |> mes("[Inspector]")
      |> mes("Then, let me hit the road..")
      |> close()
    end
  end

  defp continue_quest(ctx, stage) when stage in [8, 9] do
    ctx
    |> mes("[Inspector]")
    |> mes("All for the glory")
    |> mes("of Rune-Midgarts!")
    |> close()
  end

  defp continue_quest(ctx, _stage) do
    ctx =
      ctx
      |> mes("[Inspector]")
      |> mes("Hello, appraiser.")
      |> mes(
        "I hope you are able to finish your mission perfectly. Have you met with all the princes, like I told you to?"
      )

    if get_char_var(ctx, :nkprince_eisen, 0) == 10 do
      confirm_interviews(ctx)
    else
      close(ctx)
    end
  end

  defp question_visitor(ctx, stage) do
    {ctx, choice} =
      ctx
      |> mes("[Inspector]")
      |> mes("What's wrong with you?")
      |> mes("This is not an open area!")
      |> next()
      |> select(["Alright, Alright.", "The Messenger directed me here."])

    case choice do
      1 ->
        ctx
        |> mes("[Inspector]")
        |> mes("If you know it, why are you here? Get out of here!")
        |> close2()
        |> warp("prontera", 155, 353)

      2 when stage == 0 ->
        ctx
        |> mes("[Inspector]")
        |> mes("I don't think")
        |> mes("that he is an experienced appraiser...")
        |> close()

      2 ->
        ctx
        |> mes("[Inspector]")
        |> mes("......")
        |> next()
        |> check_strength()

      _ ->
        ctx
    end
  end

  defp check_strength(ctx) do
    if base_level(ctx) > 89 do
      ctx
      |> mes("[Inspector]")
      |> mes(
        "The Messenger checked only for your physical aptitude, and simply sent a warrior to Court. That's what his duty is all about."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("Checking your qualification is a matter that concerns me.")
      |> next()
      |> mes("[Inspector]")
      |> mes("Hmm...")
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "You are an experienced traveler. You have enough strength, but... The Court doesn't choose a person based only on his or her great strength and battle experience."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("To check someone's quality")
      |> mes("you have to have enough")
      |> mes("personality about you.")
      |> next()
      |> mes("[Inspector]")
      |> mes("In that sense, I want to do a simple experiment.")
      |> mes("Let's test you.")
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "This won't be complicated. You are just needed to give a quick answer, frankly please, after each given situation."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("kay, let's start. Get ready. Listen carefully and answer.")
      |> next()
      |> take_personality_test(10000)
    else
      ctx
      |> mes("[Inspector]")
      |> mes("I don't think you are")
      |> mes("an experienced adventurer...")
      |> mes(
        "And this is an important issue for the nation. I can't give this job to anyone like you."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "But, if you prove yourself a strong adventurer, then I will let you pass the first qualification test."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "Have you heard of Glastheim? In that area, there are monsters named Knights of Abyss."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("After beating the knights of abyss")
      |> mes("bring 2 ^ff0000Reins^000000.")
      |> mes("If you can do this mission,")
      |> mes("I will respect your strength.")
      |> set_char_var(:nk_prince, 2)
      |> changequest(10000, 10001)
      |> next()
      |> mes("[Inspector]")
      |> mes("Let's continue our talk")
      |> mes("after getting the 2 Reins.")
      |> mes("Ciao...")
      |> close()
    end
  end

  defp take_personality_test(ctx, current_quest) do
    ask_questions(ctx, @personality_test, %{bravery: 0, reason: 0, stability: 0}, current_quest)
  end

  defp ask_questions(ctx, [], scores, current_quest) do
    ctx
    |> mes("[Inspector]")
    |> mes("Your humanity test is done.")
    |> mes("You have been living...")
    |> next()
    |> describe_character(scores)
    |> appoint_appraiser(current_quest)
  end

  defp ask_questions(ctx, [{question, answers} | rest], scores, current_quest) do
    {labels, traits} = Enum.unzip(answers)

    {ctx, choice} =
      question
      |> Enum.reduce(mes(ctx, "[Inspector]"), &mes(&2, &1))
      |> next()
      |> select(labels)

    case Enum.at(traits, choice - 1) do
      nil -> ctx
      trait -> ask_questions(ctx, rest, Map.update!(scores, trait, &(&1 + 10)), current_quest)
    end
  end

  defp describe_character(ctx, %{bravery: bravery, reason: reason, stability: stability}) do
    cond do
      bravery > 50 and reason > 30 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with strong conviction,")
        |> mes("and reasonable judgement,")
        |> mes("so far.")
        |> next()

      (bravery > 50 and stability > 30) or (stability > 50 and bravery > 30) ->
        ctx
        |> mes("[Inspector]")
        |> mes("with strong bravery,")
        |> mes("but also you've had a")
        |> mes("temperate life.")
        |> next()

      bravery > 50 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with a decisive mind.")
        |> mes("You could overcome hardships with it.")
        |> next()

      reason > 50 and bravery > 30 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with firmness,")
        |> mes("and reasonable judgement,")
        |> mes("so far.")
        |> next()

      reason > 50 and stability > 30 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with reasonable judgement")
        |> mes("and a harmonic sensibility,")
        |> mes("so far.")
        |> next()

      reason > 50 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with a calm and prudent decision.")
        |> mes("I think you could also have had many good experiences.")
        |> next()

      stability > 50 and reason > 30 ->
        ctx
        |> mes("[Inspector]")
        |> mes("with reasonable judgement")
        |> mes("and peaceful sensibility,")
        |> mes("so far.")
        |> next()

      stability > 50 ->
        ctx
        |> mes("[Inspector]")
        |> mes("...Erm, actually...")
        |> mes("You didn't distort to either way...")
        |> mes("and stability and harmony were")
        |> mes("an important virtue in your life.")
        |> next()

      true ->
        ctx
    end
  end

  defp appoint_appraiser(ctx, current_quest) do
    ctx
    |> mes("[Inspector]")
    |> mes("I think you are")
    |> mes(
      "qualified enough to evaluate others. I apologize for my rude behavior to you in the beginning."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes("So, I ask you to do us a favor. You have become a regular adventurer appraiser.")
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "Ah, you've spent a long time with me. You must be very tired. Before starting work, if you need some preparation, take off now and come back to me later. I will be waiting here for you."
    )
    |> next()
    |> set_char_var(:nk_prince, 4)
    |> changequest(current_quest, 10003)
    |> close()
  end

  defp answer_questions(ctx, briefing) do
    {ctx, choice} =
      select(ctx, [
        "What should I do, exactly?",
        "The King died because of his illness?",
        "Is my mission confidential??",
        "I have no more questions."
      ])

    case choice do
      1 ->
        ctx
        |> mes("[Inspector]")
        |> mes(
          "We have seven candidates from seven families. One per each family. The candidates are all in the same place, where I will introduce them to you."
        )
        |> next()
        |> mes("[Inspector]")
        |> mes(
          "You have to meet the candidates one by one, and ask some questions about their quality; or observe their actions, then come back to me and explain all that you observed in detail."
        )
        |> next()
        |> mes("[Inspector]")
        |> mes(
          "The original rule is that the quality of princes has to be appraised by royal families for a long time, and one has to be elected by internal ordinance."
        )
        |> next()
        |> mes("[Inspector]")
        |> mes(
          "Because of the resurrection of the devil Satan Morocc, people are too uneasy to follow regular announcements, and the atmosphere of the kingdom is not stable."
        )
        |> next()
        |> mes("[Inspector]")
        |> mes("Each kingdom is busy preventing the interference of Satan Morocc too.")
        |> next()
        |> mes("[Inspector]")
        |> mes(
          "So this time, the Court decided to change its ways, giving the opportunity to appraise the candidates to famous and devoted adventurers like yourself. That's why you are here."
        )
        |> next()
        |> answer_questions(:instructed)

      2 ->
        ctx
        |> mes("[Inspector]")
        |> mes(
          "How absurd that you ask that!! I already told you clearly that King Tristan died of illness, didn't I?"
        )
        |> next()
        |> mes("[Inspector]")
        |> mes("Don't you have anything else to be curious about?")
        |> next()
        |> answer_questions(briefing)

      3 ->
        ctx
        |> mes("[Inspector]")
        |> mes("Sure...")
        |> mes(
          "It's natural to announce the death of the King. But the atmosphere of the nation is not ripe for it. This is our only alternative for now."
        )
        |> next()
        |> mes("[Inspector]")
        |> mes(
          "Princes cannot go outside on their own will. People cannot go to the place where the princes are."
        )
        |> next()
        |> answer_questions(briefing)

      4 ->
        end_briefing(ctx, briefing)

      _ ->
        ctx
    end
  end

  defp end_briefing(ctx, :instructed) do
    ctx =
      ctx
      |> mes("[Inspector]")
      |> mes("I think this is enough")
      |> mes("instruction for this.")
      |> mes("Now I will let you know")
      |> mes("where you can meet the princes.")
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "When you get to the medic officer's room, a soldier will be standing on a strange spot. You can find that there isn't a door there."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "Behind the soldier, you can find a secret door. If you talk to the soldier, the soldier will allow you to get in."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes(
        "As I have expressed, this is a very important issue for the Rune-Midgarts kingdom. Although I've stressed this point repeateadly, I cannot stress it enough."
      )
      |> next()
      |> mes("[Inspector]")
      |> mes("Please behave accordingly.")
      |> mes("Thanks for your effort.")
      |> set_char_var(:nk_prince, 5)
      |> completequest(10003)

    @interview_quests
    |> Enum.reduce(ctx, &setquest(&2, &1))
    |> close()
  end

  defp end_briefing(ctx, :uninstructed) do
    ctx
    |> mes("[Inspector]")
    |> mes(
      "You got instructions as to what you should do, didn't you? This issue is not that worthless that you can take it with ease! Pay attention to this!"
    )
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "If you are not motivated to do it, I will find another adventurer. You can go back to your business, if you want to."
    )
    |> next()
    |> answer_questions(:uninstructed)
  end

  defp confirm_interviews(ctx) do
    {ctx, choice} = ctx |> next() |> select(["Yes.", "No."])
    all_interviewed? = Enum.all?(@interview_quests, &(checkquest(ctx, &1) == 2))

    case choice do
      1 when all_interviewed? ->
        ctx
        |> mes("[Inspector]")
        |> mes("Very well.")
        |> mes("I like hearing about the princes.")
        |> open_report()

      1 ->
        ctx
        |> mes("[Inspector]")
        |> mes("Are you sure?")
        |> mes("Please check on all the princes.")
        |> close()

      2 when all_interviewed? ->
        ctx
        |> mes("[Inspector]")
        |> mes("Don't be coy. I'm sure you have done it already.")
        |> open_report()

      2 ->
        ctx
        |> mes("[Inspector]")
        |> mes("My investigations on all the princes are done.")
        |> close()

      _ ->
        ctx
    end
  end

  defp open_report(ctx) do
    ctx
    |> completequest(10004)
    |> setquest(10004)
    |> close()
  end

  defp hear_final_report(ctx) do
    ctx
    |> mes("-I tell him about the Ahrum and Ernst accident.-")
    |> next()
    |> mes("[Inspector]")
    |> mes("What!? I can't believe it!")
    |> mes("Wha-, that's so...")
    |> next()
    |> mes("[Inspector]")
    |> mes("By Ernst's hand...?")
    |> mes("Yes...?")
    |> next()
    |> mes("[Inspector]")
    |> mes("You've fulfilled the job as")
    |> mes("adventurer appraiser fully.")
    |> mes(
      "I really appreciate your assistance thus far. Due to your help, the future of the kingdom is indebted to you."
    )
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes(
      "(He doesn't seem to be suprised too much.. Could there be a reason? Now I am suspicious...)"
    )
    |> next()
    |> mes("[Inspector]")
    |> mes(
      "Hey, the things you experienced here cannot be disclosed to others. You understand that this situation is fully confidential."
    )
    |> next()
    |> mes("[Inspector]")
    |> mes("So, keep up the good work.")
    |> mes("For the Kingdom of Rune-Midgarts!")
    |> reward_appraiser()
    |> set_char_var(:nk_prince, 8)
    |> completequest(10025)
    |> close()
  end

  defp reward_appraiser(ctx) do
    exp = appraisal_exp(base_level(ctx))

    if Rathena.truthy?(checkre(ctx, 3)) do
      getexp(ctx, div(exp, 10), 0)
    else
      getexp(ctx, exp, 0)
    end
  end

  defp appraisal_exp(level) when level in 81..85, do: 400_000
  defp appraisal_exp(level) when level in 86..90, do: 450_000
  defp appraisal_exp(level) when level in 91..95, do: 500_000
  defp appraisal_exp(level) when level in 96..98, do: 550_000
  defp appraisal_exp(level) when level >= 99, do: 1_100_000
  defp appraisal_exp(_level), do: 300_000
end
