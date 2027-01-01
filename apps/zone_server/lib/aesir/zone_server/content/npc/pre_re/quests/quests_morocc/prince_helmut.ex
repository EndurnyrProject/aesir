defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrinceHelmut do
  @moduledoc """
  Prince Helmut of Roewenburg loves battle, festivals and beer, and hates being questioned.

  ## Behavior

  - Gives the same blunt answer to every interview question and completes his interview.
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
        x: 289,
        y: 201,
        dir: 3,
        sprite: 991,
        name: "Prince",
        scope: :pre_renewal,
        unique_name: "Prince#helmut"
      }
    ]

  @interview_quests 10005..10011

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)
    reappraisal = checkquest(ctx, 10022)

    cond do
      stage > 6 ->
        ctx
        |> mes("[Helmut]")
        |> mes("Such an idiot. I should have killed him earlier. Now I feel relieved.")
        |> close()

      reappraisal == 2 ->
        ctx
        |> mes("[Helmut]")
        |> mes("Damn... Damn it!")
        |> mes("Novice of Walter!!")
        |> mes("How can I deal with this stress? Damn! Hell!")
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("-He is so blushed,")
        |> mes("evidently shown on his face.-")
        |> close()

      stage < 5 ->
        ctx
        |> mes("[Helmut]")
        |> mes("You are not supposed to be here!")
        |> mes("Can't you keep away from me!")
        |> close()

      true ->
        interview(ctx)
    end
  end

  defp interview(ctx) do
    {ctx, topic} =
      ctx
      |> mes("[Helmut]")
      |> mes(
        "Are you the new appraiser? I am fed up with the many visitors! Let's take up the main subject!"
      )
      |> next()
      |> mes("-What subject should I start with?-")
      |> next()
      |> select([
        "Your background...",
        "Your ambition...",
        "Your view of the nation...",
        "I want to meet others first."
      ])

    case topic do
      topic when topic in 1..3 ->
        rant(ctx)

      4 ->
        ctx
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("No, Prince,")
        |> mes("I will be back later.")
        |> next()
        |> mes("[Helmut]")
        |> mes("Alright, up to you.")
        |> mes("Hey! Hey Calbern!")
        |> mes("Move your ass here with beer!")
        |> mes("Do you want to be beaten down?")
        |> close()

      _ ->
        ctx
    end
  end

  defp rant(ctx) do
    ctx
    |> mes("[Helmut]")
    |> mes(
      "I don't know how others react but, I feel very uptight with your question. I shouldn't, but, I don't have a different view!"
    )
    |> next()
    |> mes("[Helmut]")
    |> mes(
      "I am the prince; if you grumble, you become prince! I feel tiresome with this kind of questioning."
    )
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("............")
    |> mes("Yes, I understand. Go ahead...")
    |> next()
    |> mes("[Helmut]")
    |> mes("I am Helmut from Roewenburg.")
    |> mes("What I like is smelling blood in the battlefield, and I enjoy festivals too.")
    |> next()
    |> mes("[Helmut]")
    |> mes(
      "What I hate is sticking to formality, and talking much. As for ambition? What am I going to do when I become... king...?? I am asked this question many times."
    )
    |> next()
    |> mes("[Helmut]")
    |> mes(
      "When I become king, I will reinforce our troops and conquer continent after unification of continent; I will eradicate all the monsters that are harmful to my people!"
    )
    |> next()
    |> mes("[Helmut]")
    |> mes(
      "~Kuffkuff~! I have a sore throat! It's been a while since I've used my throat. ~Kuffkuff~!"
    )
    |> next()
    |> mes("[Helmut]")
    |> mes("Hey Calbern!")
    |> mes("Bring beer! Beer!")
    |> next()
    |> mes("[Helmut]")
    |> mes("Why are you still standing there? I have nothing else to say to you! Stand back!")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("......")
    |> completequest(10010)
    |> finish_interview()
  end

  defp finish_interview(ctx) do
    if Enum.all?(@interview_quests, &(checkquest(ctx, &1) == 2)) do
      ctx |> setquest(10012) |> close()
    else
      close(ctx)
    end
  end
end
