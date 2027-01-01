defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceErn do
  @moduledoc """
  Prince Ernst, the Gaebolg family's candidate in the Succession of the Prince quest and
  Ahrum's closest friend.

  ## Behavior

  - Only thinks of Ahrum between their quarrel and Ahrum's death, and asks to be left alone
    afterwards.
  - Turns away anyone who is not yet an appraiser of the princes.
  - Answers an appraiser's questions as often as asked. Ending the interview completes his
    visit, and once all seven princes are visited starts the conversation of the two princes.
  - Follows the quest stage afterwards: praises Ahrum, asks about the guest from the Walter
    family, and worries about Ahrum's change, which leads to the interim report.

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
        x: 368,
        y: 312,
        dir: 4,
        sprite: 985,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#ern"
      }
    ]

  @prince_visits 10_005..10_011

  @impl true
  def on_talk(ctx) do
    case checkquest(ctx, 10_024) do
      2 -> ask_for_solitude(ctx)
      state when state in [0, 1] -> call_for_ahrum(ctx)
      _ -> talk_by_stage(ctx)
    end
  end

  defp ask_for_solitude(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("...brother, if you want...")
    |> mes("...Ah, please leave here.")
    |> mes("I don't want to see anyone.")
    |> close()
  end

  defp call_for_ahrum(ctx) do
    ctx |> mes("[Ernst]") |> mes("...Brother Ahrum...") |> close()
  end

  defp talk_by_stage(ctx) do
    case get_char_var(ctx, :nkprince_eisen, 0) do
      3 -> praise_ahrum(ctx)
      5 -> excuse_himself(ctx)
      6 -> ask_about_guest(ctx)
      9 -> worry_about_ahrum(ctx)
      stage when stage in 10..12 -> lament_corruption(ctx)
      15 -> mourn_ahrum(ctx)
      stage when stage > 2 -> greet_appraiser(ctx)
      _ -> receive_visitor(ctx)
    end
  end

  defp praise_ahrum(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Did you meet my brother Ahrum? He is a great man. Really.")
    |> next()
    |> mes(
      "He tries to deal with things too tough that sometimes makes things into a problem. But even at those moments, he is willing to listen to my words; so we seldom seem to be in serious trouble."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("That can only be that way, because we two have been so close to each other.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Brother Ahrum has been blaming me for that, I think unnecessarily too long. But he listens to me and acts as I advise."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Isn't he a great person?")
    |> mes("He is a trustworthy and instructive person.")
    |> close()
  end

  defp excuse_himself(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Ah, now I am going to have a plan with Bro Ahrum")
    |> mes("If you don't have a important issue with me, I shall go. ")
    |> close()
  end

  defp ask_about_guest(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Ah, I heard person from Walter came in here. Have you seen him?")
    |> next()
    |> mes("[Ernst]")
    |> mes("It seems that even brother Ahrum hasn't met with him. Hmm...")
    |> set_char_var(:nkprince_eisen, 7)
    |> changequest(10_012, 10_016)
    |> close()
  end

  defp worry_about_ahrum(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Welcome, judge.")
    |> mes("We meet quite open")
    |> mes("Why don't you slow down your work?")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Hmm...I don't have any more words to say. Moreover, Ahrum seems to be strange these days. I worry about that. I hope it's not a big deal."
    )
    |> set_char_var(:nkprince_eisen, 10)
    |> changequest(10_017, 10_004)
    |> close()
  end

  defp lament_corruption(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Ahrum is getting weird.")
    |> mes("It's not a normal change, but a real corruption. I feel uneasy about it.")
    |> next()
    |> mes("[Ernst]")
    |> mes("This isn't happening.")
    |> mes("I believe Ahrum will be restored as he was. However, I don't feel good.")
    |> close()
  end

  defp mourn_ahrum(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Ah...")
    |> mes("Brother Ahrum...")
    |> mes("Eigen Ahrum...yes, sir.")
    |> next()
    |> mes("[Ernst]")
    |> mes("......")
    |> next()
    |> mes("[Ernst]")
    |> mes("Please leave here. I don't want to see anyone.")
    |> close()
  end

  defp greet_appraiser(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("Welcome, appraiser.")
    |> mes("Thank you for your hard work. It's hard to judge others, isn't it?")
    |> close()
  end

  defp receive_visitor(ctx) do
    if get_char_var(ctx, :nk_prince, 0) < 5, do: turn_away(ctx), else: welcome_appraiser(ctx)
  end

  defp turn_away(ctx) do
    ctx
    |> mes("[Prince]")
    |> mes("You are not a adventurer judge")
    |> mes("I think you shouldn't be here.")
    |> close()
  end

  defp welcome_appraiser(ctx) do
    ctx
    |> mes("[Prince]")
    |> mes("Hi")
    |> mes("you are the judege.")
    |> mes("I am Ernst, prince of Geoborg.")
    |> next()
    |> mes("[Ernst]")
    |> mes("I think it's hard work that judges people's talents. I will do my best to help you.")
    |> next()
    |> mes("[Ernst]")
    |> mes("Well, thank you.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("(He seems to have a polite personality as a candidate for King)")
    |> next()
    |> interview()
  end

  defp interview(ctx) do
    {ctx, topic} =
      ctx
      |> mes("-Well, what questions.-")
      |> next()
      |> select([
        "backgroud first.",
        "I want to know your spirit of nationalism.",
        " Your habbit and tastes.",
        "I will be back."
      ])

    case topic do
      1 -> ctx |> tell_background() |> interview()
      2 -> ctx |> tell_view_of_nation() |> interview()
      3 -> ctx |> tell_habits() |> interview()
      4 -> end_interview(ctx)
      _ -> ctx
    end
  end

  defp tell_background(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes(
      "Since I was young, I have grown up with a royal education. I haven't quarreled with others seriously, but I was not very polite either."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "People thought that I was timid, but that's because I didn't want to be shun from others."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("Of course, we got an exception... Eigen.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Eigen Ahrum can be the exception. He is not polite, but he makes sense from others with exact confirmation."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "I think that is a great ability, and I should learn it. But, it is not only about results, but also a courtesy matter. We should keep something that we have to do."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "For me, the process was more important than the result. Now, I take them as equal virtue. I didn't take results significantly. Ahrum taught me, who used to consider the result as nothing."
    )
  end

  defp tell_view_of_nation(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("The spirit of nationalism when I become King?")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "You might believe the power of a king is unlimited, but as one man, it has a limitation."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Both normal public and prominent people take charge of the society that gathers that wisdom is easier than doing things on your own."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Ahrum will help me to supplement any shortcomings. Not only Ahrum, but all ministers and cabinet members; and the public is my master."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "It is my fortune that I got many masters beside Ahrum. It is also good for my country."
    )
    |> next()
  end

  defp tell_habits(ctx) do
    ctx
    |> mes("[Ernst]")
    |> mes("II don't have special habits. I am just willing to learn and read books.")
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "And I also love to talk with Ahrum. Ahrum is clever enough to generate new ideas that I can follow."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes(
      "Well, to tell the truth, going fishing with Ahrum is better. Although, we are too busy to go fishing because of all these kingdom issues."
    )
    |> next()
    |> mes("[Ernst]")
    |> mes("We promised to go fishing after the taking of the throne... Let's see...")
    |> next()
    |> mes("[Ernst]")
    |> mes("Hmm...is that enough?")
    |> next()
  end

  defp end_interview(ctx) do
    next_stage = if get_char_var(ctx, :nkprince_eisen, 0) == 1, do: 3, else: 2

    ctx
    |> mes("[Ernst]")
    |> mes("Yes, then, see you later.")
    |> set_char_var(:nkprince_eisen, next_stage)
    |> completequest(10_006)
    |> start_princes_conversation()
    |> close()
  end

  defp start_princes_conversation(ctx) do
    if Enum.all?(@prince_visits, &(checkquest(ctx, &1) == 2)),
      do: setquest(ctx, 10_012),
      else: ctx
  end
end
