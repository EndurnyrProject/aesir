defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceUrgen do
  @moduledoc """
  Prince Urugen of the Wigner family is in love with his own beauty.

  ## Behavior

  - Answers an appraiser's questions; his interview counts once all three topics were heard.
  - Leaving the interview also completes the quest for interviewing Prince Erich.
  - Opens the report to the Inspector once all seven candidates have been interviewed.
  - Reacts to the rumors about Eigen Ahrum later in the quest.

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
        x: 339,
        y: 202,
        dir: 3,
        sprite: 989,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#urgen"
      }
    ]

  @interview_quests 10005..10011

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)
    reappraisal = checkquest(ctx, 10021)

    cond do
      stage > 6 ->
        ctx
        |> mes("[Urugen]")
        |> mes("...It is not beautiful.")
        |> mes("It discomforts me...")
        |> close()

      reappraisal == 2 ->
        ctx
        |> mes("[Urugen]")
        |> mes(" feel very much displeased. Hey, what are you looking at? Get out!")
        |> next()
        |> mes("[Urugen]")
        |> mes(
          "My beautiful body isn't in perfect condition right now. I don't want to show it to anyone today."
        )
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("[Urugen]")
        |> mes("...What? What did you...")
        |> mes("just say to me?... Huh?")
        |> close()

      stage < 5 ->
        ctx
        |> mes("[Prince]")
        |> mes("Huuuuuuu")
        |> mes("The position is not suitable for you.")
        |> next()
        |> mes("[Prince]")
        |> mes("Get away from me, as soon as you can.")
        |> close()

      true ->
        ctx
        |> mes("[Prince]")
        |> mes("La~ lalalala~ lalala~")
        |> mes("Are you the person, supposed to look me over and appraise my quality?")
        |> next()
        |> mes("[Prince]")
        |> mes("The daffodil you are gazing at is called Urugen. It bloomed at Wigner family.")
        |> next()
        |> mes("[Urugen]")
        |> mes(
          "I usually don't let anyone hear my beautiful voice, but this time, I will give a special service for you."
        )
        |> next()
        |> mes("[Urugen]")
        |> mes("listen...")
        |> mes("Let me answer with my")
        |> mes("unforgettable, clear and beautiful voice.")
        |> next()
        |> interview(MapSet.new())
    end
  end

  defp interview(ctx, heard) do
    {ctx, topic} =
      select(ctx, [
        "I want to know your background.",
        "Let me know your view of the nation.",
        "What are your hobbies or tastes?",
        "Let me leave."
      ])

    case topic do
      topic when topic in 1..3 ->
        ctx |> answer_topic(topic) |> interview(MapSet.put(heard, topic))

      4 ->
        ctx
        |> mes("[Urugen]")
        |> mes(
          "Your spirit must be so strong. Looking over my beauty so long a time, you haven't lost your spirit yet."
        )
        |> complete_if_all_heard(heard)
        |> completequest(10011)
        |> finish_interview()

      _ ->
        ctx
    end
  end

  defp answer_topic(ctx, 1) do
    ctx
    |> mes("[Urugen]")
    |> mes("My dashing face from")
    |> mes(
      "childhood brought envy and jealousy from men, and endless proposals from women. I felt sick with it, so I came to be away from people."
    )
    |> next()
    |> mes("[Urugen]")
    |> mes("My beautiful person")
    |> mes("shouldn't bear stuff like that sometimes.")
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "I became timid, gradually, in phases. I feel awe from men and women both, regardless of sexuality."
    )
    |> next()
  end

  defp answer_topic(ctx, 2) do
    ctx
    |> mes("[Urugen]")
    |> mes(
      "People should do what they are supposed to do. That's the source of drive for a nation. For me, my existence will be enough, for the nation."
    )
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "The presence of such a gorgeous king like me will be the light for people and the hope and reason for their lives."
    )
    |> next()
  end

  defp answer_topic(ctx, 3) do
    ctx
    |> mes("[Urugen]")
    |> mes(
      "For sure, taking care of my body. Humans should pursue beauty. It's quite natural, isn't it?"
    )
    |> next()
    |> mes("[Urugen]")
    |> mes(
      "In every case, there is an exception, like you in this court. Can you stand away from me a bit more? Because of your odor, I can hardly breathe."
    )
    |> next()
  end

  defp complete_if_all_heard(ctx, heard) do
    if MapSet.size(heard) == 3, do: completequest(ctx, 10009), else: ctx
  end

  defp finish_interview(ctx) do
    if Enum.all?(@interview_quests, &(checkquest(ctx, &1) == 2)) do
      ctx |> setquest(10012) |> close()
    else
      close(ctx)
    end
  end
end
