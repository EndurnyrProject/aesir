defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Servant do
  @moduledoc """
  Hans serves Prince Erich and worries about his master's obsession with locks.

  ## Behavior

  - Describes Erich to an appraiser whom the prince has sent to him.
  - Apologizes nervously while the candidates are being appraised again.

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
        x: 274,
        y: 372,
        dir: 4,
        sprite: 48,
        name: "Servant",
        scope: :pre_renewal,
        unique_name: "Servant#hans"
      }
    ]

  @impl true
  def on_talk(ctx) do
    reappraisal = checkquest(ctx, 10020)

    cond do
      reappraisal == 2 ->
        ctx
        |> mes("[Hans]")
        |> mes("Ahh... mmm... I...")
        |> mes("I... am so, sorry!")
        |> mes("I... think I made a big mistake with the appraiser!")
        |> next()
        |> mes("[Hans]")
        |> mes(
          "My prince didn't do anything wrong but, anyways, I apologize for anything to you!"
        )
        |> close()

      reappraisal in [0, 1] ->
        ctx
        |> mes("Incessantly...-")
        |> mes("-He has jitters whenever I react to him. His actions give me a feeling of pity.-")
        |> close()

      get_char_var(ctx, :nk_prince, 0) == 6 ->
        welcome_appraiser(ctx)

      true ->
        ctx
        |> mes("[Hans]")
        |> mes("Hello?")
        |> mes("Are you the new adventurer appraiser??")
        |> close()
    end
  end

  defp welcome_appraiser(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Hans]")
      |> mes("How are you doing, sir?")
      |> mes("My name is Hans, servant of Prince Erich.")
      |> next()
      |> mes("[Hans]")
      |> mes("What can I do for you?")
      |> next()
      |> select(["Prince Erich told me to meet you.", "Nothing much."])

    case choice do
      1 ->
        describe_erich(ctx)

      2 ->
        ctx
        |> mes("[Hans]")
        |> mes("Did you meet the other princes?")
        |> next()
        |> mes("[Hans]")
        |> mes("Although you may ask something, you will not hear anything special from him now.")
        |> close()

      _ ->
        ctx
    end
  end

  defp describe_erich(ctx) do
    {ctx, _} =
      ctx
      |> mes("[Hans]")
      |> mes("Did Prince Erich...?")
      |> next()
      |> select(["I want to listen to a story of him."])

    ctx
    |> mes("[Hans]")
    |> mes("Ahh, I see.")
    |> mes("Frankly, Prince Erich is not interested in regime that much.")
    |> next()
    |> mes("[Hans]")
    |> mes(
      "He writes in his journal daily. On his wedding day, he jotted down: 'Like, nothing special happened today'. He doesn't care about current events or human relationships."
    )
    |> next()
    |> mes("[Hans]")
    |> mes("What he likes is making locks.")
    |> mes("He is eccentric, isn't he?")
    |> mes("He is a kind of jester.")
    |> next()
    |> mes("[Hans]")
    |> mes(
      "He doesn't like classy costumes either. He didn't even bring a dress suit here. And as soon as he got here, he was immersed in making a lock and key, like that."
    )
    |> next()
    |> mes("[Hans]")
    |> mes(
      "I don't think I have the proper expression for you... I don't think I have something special to say about him to you. You can just appraise him as you see him..."
    )
    |> next()
    |> mes("[Hans]")
    |> mes("That's all I can say about this.")
    |> mes("Huh...~")
    |> next()
    |> emotion(:surprise)
    |> mes("[Hans]")
    |> mes("Ah, Prince!")
    |> mes("You can cut your finger!")
    |> next()
    |> mes("[Erich]")
    |> mes(".........")
    |> next()
    |> mes("[Hans]")
    |> mes("...Hmm he cannot even hear...")
    |> mes("Oooooh...")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("......")
    |> close()
  end
end
