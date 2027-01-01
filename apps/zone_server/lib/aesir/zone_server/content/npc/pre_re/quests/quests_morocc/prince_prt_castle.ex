defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.PrincePrtCastle do
  @moduledoc """
  Prince Erich of the Nerius family would rather build locks than rule.

  ## Behavior

  - Introduces himself to the appointed appraiser and completes his interview.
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
        x: 272,
        y: 375,
        dir: 4,
        sprite: 881,
        name: "Prince",
        scope: :pre_renewal
      }
    ]

  @interview_quests 10005..10011

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)
    reappraisal = checkquest(ctx, 10020)

    cond do
      stage > 6 ->
        ctx
        |> mes("-Obssessed with making")
        |> mes("lock and key.-")
        |> close()

      reappraisal == 2 ->
        ctx
        |> mes("[Erich]")
        |> mes("...What bad luck I have!")
        |> mes("But he insists me to be corrupted, knowing how it would be...")
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("[Erich]")
        |> mes("These days, I have bad luck... Only harrassments happen to me...")
        |> close()

      stage < 5 ->
        ctx
        |> mes("[Prince]")
        |> mes("Who are you?")
        |> mes("I don't think you are eligible")
        |> mes("to be entering this room?")
        |> next()
        |> mes("[Prince]")
        |> mes("I order you out of")
        |> mes("my sight.")
        |> close()

      stage == 5 ->
        introduce_himself(ctx)

      true ->
        ctx
        |> mes("[Erich]")
        |> mes("......My conscience!")
        |> mes("It doesn't work well...")
        |> next()
        |> mes("-He seems to be so obssessed to care about anything else.-")
        |> close()
    end
  end

  defp introduce_himself(ctx) do
    {ctx, _} =
      ctx
      |> mes("[Prince]")
      |> mes("Who are you?")
      |> mes(
        "Someone must have been instructed about the presence of the hidden entrance. Unless... Are you the adventurer appraiser?"
      )
      |> next()
      |> select(["Yes, I am."])

    ctx
    |> mes("[Prince]")
    |> mes(
      "Are you?... Do me a favor then. I am a legitimate son from the Nerius family. My name is Erich. You can call me Prince Erich."
    )
    |> next()
    |> mes("[Erich]")
    |> mes("My full name is...")
    |> next()
    |> mes("[Erich]")
    |> mes("That's enough.")
    |> mes("You can ask information about me to my servant. I will take a rest.")
    |> set_char_var(:nk_prince, 6)
    |> completequest(10011)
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
