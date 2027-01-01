defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrincePoe do
  @moduledoc """
  Prince Poe of the Richard family is a gambler who tests an appraiser's intuition first.

  ## Behavior

  - Plays a card guessing game: two right guesses earn an interview, a 7 is a draw that keeps
    the score, and a wrong guess ends the conversation.
  - Answers an appraiser's questions; his interview counts once all three topics were heard.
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
        x: 391,
        y: 205,
        dir: 3,
        sprite: 993,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#poe"
      }
    ]

  @interview_quests 10005..10011

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)
    reappraisal = checkquest(ctx, 10018)

    cond do
      stage > 6 ->
        ctx
        |> mes("[Poe]")
        |> mes("Whatever the condition is, he is just a loser in the match of life.")
        |> close()

      reappraisal == 2 ->
        ctx
        |> mes("[Poe]")
        |> mes(
          "He gave up without any challenge. That's not what the man has to do. He is not as good as me. But okay. I am disappointed in him. Eigen Ahrum."
        )
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("[Poe]")
        |> mes("......")
        |> close()

      stage < 5 ->
        ctx
        |> mes("[Prince]")
        |> mes("Hi, how are you?")
        |> mes("I don't think you deserve")
        |> mes("to be here.")
        |> mes("What about setting straight your genealogy first and then come?")
        |> close()

      true ->
        ctx
        |> mes("[Prince]")
        |> mes("Come here.")
        |> mes("You are the adventurer!")
        |> mes(
          "I love the challenge of hard trips too. Talkative old men and their adventures... You can't make me stop adventuring..."
        )
        |> next()
        |> mes("[Prince]")
        |> mes("My name is Poe.")
        |> mes("I am the prince of the Richard family. Remember me, and be my supporter...")
        |> next()
        |> mes("[Poe]")
        |> mes("Above all, I want to")
        |> mes(
          "test your ability as an adventurer. The ability test is not so serious. I just want to know how accurate your intuition is... That's all."
        )
        |> next()
        |> mes("[Poe]")
        |> mes("I don't want to talk with")
        |> mes("a person of low intuition.")
        |> mes("Let me explain briefly,")
        |> mes("and test your own intuition.")
        |> next()
        |> mes("[Poe]")
        |> mes(
          "My card has numbers from 1 to 13. You give me an answer about the card number I pick, whether it's a lesser or higher number."
        )
        |> next()
        |> mes("[Poe]")
        |> mes(
          "Ah, of course, 7 is the middle number. 7 means no success or no failure. The goal of this game is to give the right answer 2 times in a row. Let's begin!"
        )
        |> next()
        |> play_round(0)
    end
  end

  defp play_round(ctx, wins) do
    card = Enum.random(1..13)

    {ctx, guess} =
      ctx
      |> mes("[Poe]")
      |> mes("Yes, now choose one")
      |> mes("from higher and lower.")
      |> mes("Just one.")
      |> next()
      |> select(["Higher", "Lower"])

    case guess do
      1 ->
        ctx
        |> mes("[Poe]")
        |> mes("Hmm... higher?...")
        |> mes("I now pick a card!")
        |> next()
        |> show_card(card)
        |> settle_round(judge(:higher, card), wins)

      2 ->
        ctx
        |> mes("[Poe]")
        |> mes("Eh, lower?...")
        |> mes("Look at my card!")
        |> next()
        |> show_card(card)
        |> settle_round(judge(:lower, card), wins)

      _ ->
        ctx
    end
  end

  defp show_card(ctx, card) do
    ctx
    |> mes("[Poe]")
    |> mes("It is...#{card}!!")
    |> next()
  end

  defp judge(_guess, 7), do: :draw
  defp judge(:higher, card) when card > 7, do: :right
  defp judge(:lower, card) when card < 7, do: :right
  defp judge(_guess, _card), do: :wrong

  defp settle_round(ctx, :right, 0) do
    ctx
    |> mes("[Poe]")
    |> mes("Whooah, you gave the right answer!")
    |> mes("But you just gave the correct answer 1 time, as of yet.")
    |> next()
    |> play_round(1)
  end

  defp settle_round(ctx, :right, 1) do
    ctx
    |> mes("[Poe]")
    |> mes("Whooah, you gave the right answer!")
    |> mes("You won 2 times in a row right?...")
    |> next()
    |> mes("[Poe]")
    |> mes(
      "Good, it's natural for me to disclose my words to such a high-intuitive person that likes pulling out all the cards."
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "I could know about you with shown cards, very well, but let me share my hidden card this time! Ask me whatever you want to know."
    )
    |> next()
    |> mes("[Poe]")
    |> mes("So... What do you want to know?!")
    |> next()
    |> interview(MapSet.new())
  end

  defp settle_round(ctx, :draw, wins) do
    ctx
    |> mes("[Poe]")
    |> mes("This game is a draw.")
    |> mes("Do better next time.")
    |> next()
    |> play_round(wins)
  end

  defp settle_round(ctx, :wrong, _wins) do
    ctx
    |> mes("[Poe]")
    |> mes("Wrong...")
    |> mes("Visit Hollgrehenn and ask him to refine your luck.")
    |> close()
  end

  defp interview(ctx, heard) do
    {ctx, topic} =
      select(ctx, [
        "Your background story...",
        "Your view of the nation...",
        "Hobbies and interests...",
        "I will come by later."
      ])

    case topic do
      topic when topic in 1..3 ->
        ctx |> answer_topic(topic) |> interview(MapSet.put(heard, topic))

      4 ->
        ctx
        |> mes("[Poe]")
        |> mes("Alright,")
        |> mes("let's meet next at some more exciting and dangerous spot.")
        |> complete_if_all_heard(heard)
        |> finish_interview()

      _ ->
        ctx
    end
  end

  defp answer_topic(ctx, 1) do
    ctx
    |> mes("[Poe]")
    |> mes("My background...")
    |> mes("Past stories.")
    |> mes("I don't give it importance at all, so I can't remember it clearly...")
    |> next()
    |> mes("[Poe]")
    |> mes(
      "Can I just say I am a survivor from many matches and battles. That is quite fit for me. Hahahahaha!"
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "I've had to cope with many accidents and challenges... from which I have survived, and have been pursuing new things. Life means..."
    )
    |> next()
    |> mes("[Poe]")
    |> mes("Never let yourself down with given cards, and aim at deadly strokes!")
    |> next()
    |> mes("[Poe]")
    |> mes("......")
    |> next()
    |> mes("[Poe]")
    |> mes("Hey it's cool, huh?")
    |> mes("We have same tastes, haven't we?")
    |> next()
  end

  defp answer_topic(ctx, 2) do
    ctx
    |> mes("[Poe]")
    |> mes(
      "My opinion is a nation should provide the minimum guard for people, to guarantee respective freedom.."
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "Men should challenge the stuff that they can be passionate about, so the free action of people should not be obstructed by their nation."
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "If I were King, all the restrictions would be removed and liberal life would be allowed to everyone in an invulnerable range."
    )
    |> next()
    |> mes("[Poe]")
    |> mes("Coming to think of my family, my people are so conservative and not flexible.")
    |> next()
    |> mes("[Poe]")
    |> mes(
      "They keep saying to not do this and that, that is dangerous and this is natural... The nagging has been endless all throughout my life..."
    )
    |> next()
    |> mes("[Poe]")
    |> mes("Ah, those last words")
    |> mes("are off-the-record.")
    |> mes("I don't want to be bothered by my family.")
    |> next()
  end

  defp answer_topic(ctx, 3) do
    ctx
    |> mes("[Poe]")
    |> mes("Experiencing anything new!")
    |> mes("I don't care what it is!")
    |> next()
    |> mes("[Poe]")
    |> mes(
      "If our time is the exploring age, I possibly am the captain of an exploring group! Unexplored, pathfinding, investigating... Those are my middle names. How about you??"
    )
    |> next()
    |> mes("[Poe]")
    |> mes(
      "But many say, about my character, that I am addicted to gambling. I am just full of a challenging spirit and I like raking in money! I am a free-spirited normal man."
    )
    |> next()
  end

  defp complete_if_all_heard(ctx, heard) do
    if MapSet.size(heard) == 3, do: completequest(ctx, 10007), else: ctx
  end

  defp finish_interview(ctx) do
    if Enum.all?(@interview_quests, &(checkquest(ctx, &1) == 2)) do
      ctx |> setquest(10012) |> close()
    else
      close(ctx)
    end
  end
end
