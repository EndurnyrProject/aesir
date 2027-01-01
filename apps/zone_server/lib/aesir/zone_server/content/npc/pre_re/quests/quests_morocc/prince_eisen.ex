defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceEisen do
  @moduledoc """
  Prince Eigen Ahrum, the Walter family's candidate in the Succession of the Prince quest.

  ## Behavior

  - Turns away anyone who is not yet an appraiser of the princes.
  - Answers an appraiser's questions as often as asked. Ending the interview completes his
    visit, and once all seven princes are visited starts the conversation of the two princes.
  - Follows the quest stage afterwards: talks about Ernst, makes the pact with him, asks about
    the guest from his family, and sends the appraiser out once told of the conspiracy.
  - In the last stages he forces Ernst to honour the pact. His death ends the princes'
    appraisal and the player is moved out of the room.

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
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_castle",
        x: 314,
        y: 373,
        dir: 4,
        sprite: 983,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#eisen"
      }
    ]

  @prince_visits 10_005..10_011

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :nkprince_eisen, 0) do
      3 -> talk_about_ernst(ctx)
      4 -> declare_ambition(ctx)
      5 -> make_pact(ctx)
      6 -> ask_about_guest(ctx)
      7 -> complain_of_boredom(ctx)
      8 -> hear_report(ctx)
      stage when stage in 9..12 -> refuse_company(ctx)
      13 -> force_pact(ctx)
      14 -> say_last_wish(ctx)
      _ -> receive_visitor(ctx)
    end
  end

  defp talk_about_ernst(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("How is Ernst ...?")
    |> mes(
      "He is so serious about everything. He doesn't make trouble or have outbursts... He can be kind of weird."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "We were close friends. Unlike me, he is kind and compassionate; a distinct official of public affairs. When he has to be strict, he turns strict with everyone."
    )
    |> set_char_var(:nkprince_eisen, 4)
    |> close()
  end

  defp declare_ambition(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("I am Eigen Ahrum,")
    |> mes("I will be the light of Rune-Midgarts.")
    |> close()
  end

  defp make_pact(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "Whoever be the king, let's make Rune-Midgarts... the best country in the world, by helping each other."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("We can make it.")
    |> mes("No, we shall make it. For Brother and I together, we shall make it.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "But... If I am to reign, or help you; and if I am corrupted... you kill me... by your hand."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "In the opposite case, I will kill you too, you understand? So don't ever stray, and do not ever forget your determination."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother, you think about hell. It will never happen, so... Don't talk that way.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("It is an assumption.")
    |> mes("Don't take it too seriously.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Alright, alright. Don't")
    |> mes("take it the wrong way.")
    |> mes("I have been acting for Brother and Kingdom, and I will be the same ever after.")
    |> next()
    |> emotion(:surprise)
    |> mes("[Ahrum]")
    |> mes("Ah, the appraiser has come.")
    |> mes("How could you appear so suddenly? Ern and I were in the middle of conversation.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "What's wrong, brother? We were not talking about anything bad. We were just making our resolution firm."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You came here in good timing. We've just decided to kill the other... if one of us is corrupt."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "By all means, be the witness of this agreement. You cannot say no. Because it is a very good thing, in some respects, for your work, isn't it?"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Br...Brother. You are way too suppressive. Our appraiser must have his own position and opinion."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "You still have a weak personality. I am not forcing something so difficult on him! Who cares? I take silence as a positive answer! My bid is successful! And our promise is formed too!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Haah...haha... Appraiser, I deeply apologize for offending you. Sorry, but there is no possibility of fulfilling this promise. So, just don't take this situation seriously... You know... When pigs fly... ~"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Now, let me return to my room. Keep up the good work, appraiser.")
    |> donpcevent("Prince#another_ern::OnDisable")
    |> set_char_var(:nkprince_eisen, 6)
    |> close()
  end

  defp ask_about_guest(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("I heard that one person")
    |> mes("from my family is coming today. But I haven't found him yet.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("I worry about your words...")
    |> mes("What do you want to say this time?...")
    |> mes("Have you seen him, appraiser?")
    |> set_char_var(:nkprince_eisen, 7)
    |> changequest(10_012, 10_016)
    |> close()
  end

  defp complain_of_boredom(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("Aahh...boring, boring.")
    |> mes("I am in real penance right now!")
    |> close()
  end

  defp hear_report(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ahrum]")
      |> mes("You come here so often.")
      |> mes(
        "I know you are a faithful person, engaged in a very important issue for the kingdom, but you come here more than is necessary..."
      )
      |> next()
      |> select([
        "I have something...",
        "Is that so? Then, see you later."
      ])

    case choice do
      1 -> reveal_conspiracy(ctx)
      2 -> ctx |> mes("[Ahrum]") |> mes("Okay, good riddance.") |> close()
      _ -> ctx
    end
  end

  defp reveal_conspiracy(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("I saw a person from the Walter family.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Oh! really?")
    |> mes("why didn't he come to me?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("-I tell Ahrum the story.-")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ahrum]")
    |> mes("What! Are you 100% sure about your story? Ahhhh...")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ahrum]")
    |> mes("I am very sorry, but I want to be left alone. Leave me alone, right now!")
    |> set_char_var(:nkprince_eisen, 9)
    |> send_out()
  end

  defp refuse_company(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("I am very sorry, but I want to be left alone. Leave me alone, right now!")
    |> send_out()
  end

  defp force_pact(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes(
      "I told you that I don't want to be king, and I don't have any intention to change my mind!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother! I don't know why you are suffering so much! Are you this weak a creature?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Suffering? Me?..Aaahhh... It looks so...? Yeahh... Yes, it does. Stressful...Huhuhu...Hahaha!!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother, Ahrum...?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "...Is it only me that gets away... Anyhow, I am a disqualified person ... huhuhu. But, I've made a decision."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ernst.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Yes?... Yes?")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Take this.")
    |> next()
    |> mes("- swish. - ")
    |> next()
    |> mes("- Ahrum casually throws a Bazerald to Ernst.-")
    |> next()
    |> mes("[Ernst]")
    |> mes("Eh?... What's this about?... A Bazerald of Walter family?...Why?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Now this is perfect timing. Even our witness is here! Ern, you remember our promise clearly, right?"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("What? Promise? Witness?...Ahh... Re-really...")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Yes, really. Now is the time.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Nonsense! Do you think I can do that to you?!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Idiot! Being King should be followed by decisive action. I have no chances to be King. Corruption, and living like that, is worse than being killed by you..."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "B-but, you can live as you are! As if nothing happened. You are just needed to return to the way you were before. Brother, let me help you. Tell me everything you hide..."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "This is so moronic! Can you say that you are kingly?! Are you showing me sympathy now? You should be a man of sense! If not, you are not eligible as a king candidate!"
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Bu...but!")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Talking back and forth is of no use! I cannot help it. If you keep insisting instead of trying to be a man of sense, then such a person should not be a king."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ghh?! Brother?!")
    |> next()
    |> mes("(dagger thrusting sound)")
    |> specialeffect(:hit2)
    |> set_char_var(:nkprince_eisen, 14)
    |> donpcevent("Prince#another_ern::OnDisable")
    |> donpcevent("Prince#another_ern1::OnEnable")
    |> close()
  end

  defp say_last_wish(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ernst]")
      |> mes("Bbb... Brother?... You... told me ")
      |> mes("you would kill me... You just wanted to be killed")
      |> mes("by me?... Bbb...brother?...")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Huhu... Not at all. I just wanted to kill you... That's it... Good job, Ern... This is legal self-defense, killing a villain... right?"
      )
      |> next()
      |> mes("[Ernst]")
      |> mes(
        "B..Brother... even now it is not too late! If you go to a medic, you can be restored!"
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "It's too late... Once your vital organs are stabbed... I wonder how could I stay alive... or even how I could come back to life... I don't need to live."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("B..Brother....How...how could you?!")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Goodbye, my brother... Be King, and change this nation. You... You can make it...guk..."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes(
        "...Brother...Brother... Why... Why... How can your face look so satisfied? How...? Brother..."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Huhu...You don't need to know that. By the way, you kept your promise... You should be king... But if you are lost, and stray, I will come kill you at any time... from hell!!"
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("I...I don't know! I don't know what's going on!")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "You don't need to... What you have to know about is that there was a sacrifice from me. To make my death meaningful, you should be a good king. That's my conviction... That's it..guk..! Don't lose my words... gukkuk."
      )
      |> next()
      |> mes("[Ernst]")
      |> mes("Idiot... Moron...")
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Ahh... Appraiser, do you know what you have to do? Be mindful of your words. About what you saw, what you heard... You must not tell all of your experience to the inspector."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "Ern killed a villain here who bullied around.. I had no chance... He showed decisive action, and that will deserve him the right to be king..."
      )
      |> next()
      |> mes("[Ahrum]")
      |> mes(
        "If you react wrongfully to this incident, my death will be worthless...kuk... Do you understand?"
      )
      |> next()
      |> select([
        "... Okay I will follow your will...",
        "......"
      ])

    case choice do
      1 -> ctx |> promise_silence() |> die()
      2 -> ctx |> say_nothing() |> die()
      _ -> ctx
    end
  end

  defp promise_silence(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("... Okay, I will follow your will. Don't worry...")
    |> next()
  end

  defp say_nothing(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("......")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ignorance... is positive... It means... My bid... is successful...")
    |> next()
  end

  defp die(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("Now... I can die... with peace... Thank... you very... much, both... of you.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Brother...")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Then, perpetually... Bye... Sorry ... now I can't go fishing.")
    |> next()
    |> mes("[Ernst]")
    |> mes("B...bro?")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ernst]")
    |> mes("B... bro, brother!")
    |> next()
    |> mes("[Ahrum]")
    |> mes("......")
    |> next()
    |> mes("[Ernst]")
    |> mes("Brotherrrrrrrr!!!")
    |> next()
    |> set_char_var(:nkprince_eisen, 15)
    |> set_char_var(:nk_prince, 7)
    |> donpcevent("Prince#another_ern1::OnDisable")
    |> changequest(10_024, 10_025)
    |> send_out()
  end

  defp send_out(ctx), do: ctx |> close2() |> warp("prt_castle", 318, 273)

  defp receive_visitor(ctx) do
    if get_char_var(ctx, :nk_prince, 0) < 5, do: turn_away(ctx), else: welcome_appraiser(ctx)
  end

  defp turn_away(ctx) do
    ctx
    |> mes("[Prince]")
    |> mes("You are not allowed to be here.")
    |> mes("Hmmm...")
    |> next()
    |> mes("[Prince]")
    |> mes("Get out of my way.")
    |> mes("I don't want to confront you.")
    |> close()
  end

  defp welcome_appraiser(ctx) do
    ctx
    |> mes("[Prince]")
    |> mes(
      "Are you the new adventurer appraiser? I am Eigen Ahrum from the Walter family. You can call me Prince Ahrum, for short, at your convenience."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I hope you ask me short and simple questions. Long questions don't always mean special and good answers."
    )
    |> next()
    |> interview()
  end

  defp interview(ctx) do
    {ctx, topic} =
      ctx
      |> mes("-What shall I ask...-")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("I'd like to ask about...")
      |> next()
      |> select([
        "Your background story...",
        "Your view of the nation...",
        "Your hobbies or interests...",
        "Never mind, I'll come by later."
      ])

    case topic do
      1 -> ctx |> tell_background() |> interview()
      2 -> ctx |> tell_view_of_nation() |> interview()
      3 -> ctx |> tell_hobbies() |> interview()
      4 -> end_interview(ctx)
      _ -> ctx
    end
  end

  defp tell_background(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("You aren't just trying to dissolve your curiosity about the king's family, are you?")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "From my childhood, I liked to experience many things and learn them. As a result, I should bear interference from my family. To them, I was not a decent noble family member."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "But I am not sensitive to that, and I think a good king should neglect those trifles."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Others can say that my behavior makes them embarrased, but if something ends well, they are all satisfied in the end. Am I wrong?"
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Although I've skipped some lessons in life, I can back up missing lessons easily. Who cares who can swear to me as King! This is how I am."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Ern nags me a lot")
    |> mes("about this, but I don't make an issue in any case. Such a fastidious jerk.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Like I said, I've been growing up with his scolds. I feel his words were harsher than others who shut their mouth after I accomplish something."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("He always says that results cannot be everything that matter.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "Before everything else, it is luck and glory for me, that I could be born in Walter, a distinguished noble family."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Of course, my abilities")
    |> mes("are underestimated because of my background. In other respects, I feel sad about it.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "In the coming age, people will talk about me as Eigen Ahrum from the Walter family, not Eigen Ahrum of Walter."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "The Walter family itself has high distinction and fame, but I will make the name shine further, and others will be proud of me."
    )
    |> next()
  end

  defp tell_view_of_nation(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("The nation I organize")
    |> mes("will not be harmonious")
    |> mes("with pastel color of fairy")
    |> mes("tales.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "For sure, losers and depressed people have their own faults, like lesser challenges for their lives."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I have some belief in the benefit of unlimited competition. Frankly, I don't like this king election system from noble families."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("Although all these")
    |> mes("status system fade away")
    |> mes("I will be the king, with my sole capability and aptitude! Hahaha.")
    |> emotion(:smile)
    |> next()
    |> mes("[Ahrum]")
    |> mes("I know quite well about")
    |> mes("other king cadidates, personally.")
    |> mes("But I can't find one distinguished person who can lead this kingdom well.")
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "I'm not saying they aren't outstanding, but considering the current situation of Rune-Midgarts, they don't seem to be astonishing leaders."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "For this reason, I assure you that no candidate is fit for the position among them. If I have to pick someone who can be a match for me, I can say that one is Ernst."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes(
      "He has a soft personality and thinks too long about things, but I admit many merits to him. I can say he is a fairly high-standard candidate."
    )
    |> next()
    |> mes("[Ahrum]")
    |> mes("........")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Hmm, I was too talkative.")
    |> mes("I apologize for my redundant words, hahaha.")
    |> next()
  end

  defp tell_hobbies(ctx) do
    ctx
    |> mes("[Ahrum]")
    |> mes("I enjoy activities.")
    |> mes("I can't stand passive games,")
    |> mes("like card and board games")
    |> mes("I think those games are")
    |> mes("quite fit for the scholar type people.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("My brother Ern can stick to something for a long time, like books or study.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("Once I become king,")
    |> mes("I won't handle documents")
    |> mes("while sitting all day.")
    |> next()
    |> mes("[Ahrum]")
    |> mes("It's very hard for me to do that.")
    |> next()
  end

  defp end_interview(ctx) do
    next_stage = if get_char_var(ctx, :nkprince_eisen, 0) == 2, do: 3, else: 1

    ctx
    |> mes("[Ahrum]")
    |> mes("Okay...")
    |> mes("as you please.")
    |> set_char_var(:nkprince_eisen, next_stage)
    |> completequest(10_005)
    |> start_princes_conversation()
    |> close()
  end

  defp start_princes_conversation(ctx) do
    if Enum.all?(@prince_visits, &(checkquest(ctx, &1) == 2)),
      do: setquest(ctx, 10_012),
      else: ctx
  end
end
