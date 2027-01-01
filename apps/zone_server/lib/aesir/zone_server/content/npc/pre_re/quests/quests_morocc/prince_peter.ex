defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrincePeter do
  @moduledoc """
  Prince Peter of the Heine family wants to thank a girl in Al De Baran for her letter.

  ## Behavior

  - Answers an appraiser's questions; taking leave completes his interview.
  - Asks the adventurer to bring flowers to the girl. Accepting gives a Bunch of Flowers, and
    the errand starts even when the adventurer declines.
  - Rewards the delivery with a Gift Box, during the interviews or after them.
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
        x: 364,
        y: 375,
        dir: 4,
        sprite: 987,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#peter"
      }
    ]

  @interview_quests 10005..10011

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)
    reappraisal = checkquest(ctx, 10019)

    cond do
      stage > 6 ->
        ask_about_girl(ctx)

      reappraisal == 2 ->
        ctx
        |> mes("[Peter]")
        |> mes("Child... What the heck happened to you?...")
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("[Peter]")
        |> mes("......")
        |> close()

      checkquest(ctx, 10008) == 2 ->
        follow_up_errand(ctx, checkquest(ctx, 10014))

      stage < 4 ->
        ctx
        |> mes("[Prince]")
        |> mes("I think you are not allowed")
        |> mes("to be here.")
        |> close()

      stage > 4 ->
        ctx
        |> mes("[Prince]")
        |> mes("Hello,")
        |> mes("I am Peter, from the family of Heine. I am glad to meet you.")
        |> next()
        |> mes("[Peter]")
        |> mes("Now, where shall we start?")
        |> next()
        |> interview()

      true ->
        ctx
    end
  end

  defp ask_about_girl(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Peter]")
      |> mes("Appraiser.")
      |> mes("Have you met the little girl in Aldebaran?")
      |> next()
      |> select(["Yes, I saw her for you.", "No, I don't want to."])

    case {choice, checkquest(ctx, 10014)} do
      {1, delivery} when delivery in [0, 1] ->
        reward_delivery(ctx)

      {1, _} ->
        ctx
        |> mes("[Peter]")
        |> mes(
          "Thinking about the little girl calms me. I still can't believe my eyes. My prince Ahrum who just passed away...~"
        )
        |> close()

      {2, delivery} when delivery in [0, 1] ->
        ctx
        |> mes("[Peter]")
        |> mes("As you said.")
        |> mes("I've heard that her life is like a flower when I lost it.")
        |> mes("I will go see her on my own.")
        |> next()
        |> mes("[Peter]")
        |> mes("I really feel sorry about bothering you with trifle things. Please take this.")
        |> give_gift_box()

      {2, _} ->
        ctx
        |> mes("[Peter]")
        |> mes("Never mind.")
        |> mes("I still can't believe my eyes. My prince Ahrum who just passed away...~~")
        |> close()

      _ ->
        ctx
    end
  end

  defp follow_up_errand(ctx, 2) do
    ctx
    |> mes("[Peter]")
    |> mes("I really appreciate it.")
    |> mes("You are so kind.")
    |> close()
  end

  defp follow_up_errand(ctx, delivery) when delivery in [0, 1], do: reward_delivery(ctx)

  defp follow_up_errand(ctx, _delivery) do
    ctx
    |> mes("[Peter]")
    |> mes("Do you have any more")
    |> mes("business, appraiser?")
    |> close()
  end

  defp reward_delivery(ctx) do
    ctx
    |> mes("[Peter]")
    |> mes("I am glad that the girl liked it. Once I got cured, I wanted to go meet with her.")
    |> next()
    |> mes("[Peter]")
    |> mes(
      "Anyhow, thanks for your good work. I really feel sorry about bothering you with trifle things. This is my sense of gratitude. Don't feel so much burden and take this."
    )
    |> give_gift_box()
  end

  defp give_gift_box(ctx) do
    ctx
    |> completequest(10014)
    |> give_item(644, 1)
    |> close()
  end

  defp interview(ctx) do
    {ctx, topic} =
      select(ctx, [
        "Your background story...",
        "Your view of the nation...",
        "Hobbies and interests...",
        "I will come by later."
      ])

    case topic do
      1 ->
        ctx
        |> mes("[Peter]")
        |> mes(
          "My family was not that influential. My childhood was not that abundant; I had to seek jobs and make money from part-time jobs."
        )
        |> next()
        |> mes("[Peter]")
        |> mes(
          "But it helped me to check people's lives; the full particulars. That's my good side."
        )
        |> next()
        |> mes("[Peter]")
        |> mes("Was it enough for your question?")
        |> next()
        |> interview()

      2 ->
        ctx
        |> mes("[Peter]")
        |> mes(
          "I guess the important thing is if people fulfill themselves in their field, then only supplements of support is needed from the nation's side."
        )
        |> mes(
          "What I want to say, in short, is the nation does not reign. People need to keep peace with people."
        )
        |> next()
        |> mes("[Peter]")
        |> mes(
          "Accordingly, I will take benefits away from the difference of classes. It is not an equality issue, but for the ascension of national power."
        )
        |> next()
        |> interview()

      3 ->
        ctx
        |> mes("[Peter]")
        |> mes(
          "I only like reading books as a hobby. I think men should go forward; they need to have a striving attitude."
        )
        |> next()
        |> interview()

      4 ->
        offer_errand(ctx)

      _ ->
        ctx
    end
  end

  defp offer_errand(ctx) do
    {ctx, answer} =
      ctx
      |> mes("[Peter]")
      |> mes("Ah, is that it?")
      |> next()
      |> mes("[Peter]")
      |> mes("Then I have a favor to ask of you... Can you listen to my story?")
      |> next()
      |> mes("[Peter]")
      |> mes(
        "Originally, I didn't like growing a beard... but I had one opportunity to change... My thoughts recently are that someone has offered me the chance."
      )
      |> next()
      |> mes("[Peter]")
      |> mes("It is because of an unknown girl's letter...")
      |> next()
      |> mes("[Peter]")
      |> mes(
        "What she told me in the letter was that my image was too sharp, and if I grew my beard, the contour of my face would be quite hidden; and it would look far better."
      )
      |> next()
      |> mes("[Peter]")
      |> mes("I want to repay her.")
      |> mes(
        "Because her words helped me much. Nothing special, but maybe a small bunch of flowers."
      )
      |> next()
      |> mes("[Peter]")
      |> mes(
        "Would you take these flowers and give thanks to that girl somewhere in Al de Baran?"
      )
      |> completequest(10008)
      |> next()
      |> select(["Okay, no problem.", "Please ask it of another."])

    case answer do
      1 ->
        ctx
        |> mes("[Peter]")
        |> mes("Yeah, thank you very much.")
        |> mes("Please take care.")
        |> give_item(744, 1)
        |> setquest(10013)
        |> finish_interview()

      2 ->
        ctx
        |> mes("[Peter]")
        |> mes("I understand you...")
        |> mes("I know you have your")
        |> mes("own business.")
        |> setquest(10013)
        |> finish_interview()

      _ ->
        ctx
    end
  end

  defp finish_interview(ctx) do
    if Enum.all?(@interview_quests, &(checkquest(ctx, &1) == 2)) do
      ctx |> setquest(10012) |> close()
    else
      close(ctx)
    end
  end
end
