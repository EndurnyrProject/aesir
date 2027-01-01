defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Messenger do
  @moduledoc """
  A royal messenger looks for a reliable adventurer to help choose the next king.

  ## Behavior

  - Starts the succession quest for adventurers who took part in the resurrection of Satan
    Morocc, with a different account of the King's death for those far enough in Arunafeltz.
  - Sends recruited adventurers on to the Prontera Royal Court.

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
        map: "prontera",
        x: 153,
        y: 353,
        dir: 4,
        sprite: 105,
        name: "Messenger",
        scope: :pre_renewal,
        unique_name: "Messenger#prince1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    stage = get_char_var(ctx, :nk_prince, 0)

    cond do
      stage == 0 and get_char_var(ctx, :rebirth_moc_edq, 0) > 1 ->
        recruit(ctx)

      stage == 0 ->
        ctx
        |> mes("[Messenger]")
        |> mes("I am a messenger of Rune-Midgarts.")
        |> mes("Is there something special")
        |> mes("in this country?")
        |> next()
        |> mes("[Messenger]")
        |> mes("Haven't you seen something mysterious? Or heard some gossip?")
        |> close()

      stage == 1 ->
        ctx
        |> mes("[Messenger]")
        |> mes(
          "I want you to go to the Prontera Royal Court to help in the next King's selection."
        )
        |> next()
        |> mes("[Messenger]")
        |> mes(
          "I will stay here to find other adventurers. May your heart bring great glory to Rune-Midgarts!"
        )
        |> close()

      true ->
        ctx
        |> mes("[Messenger]")
        |> mes(
          "I am on a mission now. I think you may be looking for a different location. Ask others."
        )
        |> close()
    end
  end

  defp recruit(ctx) do
    ctx =
      ctx
      |> mes("[Messenger]")
      |> mes(
        "I am a messenger from the Royal court, sent to find a reliable adventurer. This is all about the very important issues of our nation."
      )
      |> next()
      |> mes("[Messenger]")
      |> mes(
        "It might have brought national disorder, but people are all wary about the rebirth of the devil. We are in the perfect times to process this issue without making any additional fuss."
      )
      |> next()

    if get_char_var(ctx, :aru_monas, 0) > 23 do
      hint_at_kings_fate(ctx)
    else
      reveal_kings_death(ctx)
    end
  end

  defp hint_at_kings_fate(ctx) do
    {ctx, guess} =
      ctx
      |> mes("[Messenger]")
      |> mes(
        "Oh, I don't want you to panic too much... Hmm... what I want to say is, Tristan the third, the ruler of Rune-Midgarts..."
      )
      |> next()
      |> select(["Passed away?", "Came for a celebration again?"])

    case guess do
      1 ->
        ctx
        |> emotion(:surprise)
        |> mes("[Messenger]")
        |> mes("You already know about that...")
        |> mes("Then, I don't need to give")
        |> mes("you any further explanation.")
        |> next()
        |> mes("[Messenger]")
        |> mes("The King's position cannot")
        |> mes("be empty for too long.")
        |> mes(
          "Now, the debate over selecting our next King is actively in progress. Please give us a hand with this, for the tomorrow of Rune-Midgarts."
        )
        |> send_to_court()

      2 ->
        ctx
        |> mes("[Messenger]")
        |> mes("...")
        |> next()
        |> mes("[Messenger]")
        |> mes("What are you thinking?")
        |> mes("Do you really think a celebration is momentous for a nation right now?")
        |> next()
        |> mes("[Messenger]")
        |> mes("Yeah...")
        |> mes(
          "It's quite natural for you to expect nothing. I still don't know how to express this to you. Don't be too perplexed."
        )
        |> next()
        |> mes("[Messenger]")
        |> mes("Tristan the 3rd, the ruler of Rune-Midgarts...")
        |> next()
        |> mes("[Messenger]")
        |> mes("...")
        |> mes("has passed away.")
        |> next()
        |> mes("[Messenger]")
        |> mes(
          "To prevent the people's disorder, it won't yet be announced. The Court is focused on selecting the next king right now. They are very busy considering it."
        )
        |> next()
        |> mes("[Messenger]")
        |> mes(
          "You can learn more details in court. My mission is only to deliver this message to a reliable and brave adventurer."
        )
        |> next()
        |> mes("[Messenger]")
        |> mes("Please...Please...")
        |> mes("Lend a hand for the future")
        |> mes("of the Rune-Midgarts kingdom.")
        |> send_to_court()

      _ ->
        ctx
    end
  end

  defp reveal_kings_death(ctx) do
    ctx
    |> mes("[Messenger]")
    |> mes("The King hasn't appeared")
    |> mes("in public for some time.")
    |> mes("Many are curious about the situation.")
    |> next()
    |> mes("[Messenger]")
    |> mes("I hate my duty to deliver")
    |> mes("this sorrowful reality to others.")
    |> mes("I think you already have a clue from my words...")
    |> next()
    |> mes("[Messenger]")
    |> mes("King Tristan...")
    |> next()
    |> mes("[Messenger]")
    |> mes("King Tristan...")
    |> mes("...passed away...")
    |> mes("...after a long time of suffering acutely from illness.")
    |> next()
    |> mes("[Messenger]")
    |> mes(
      "The Royal Court is now in the process of selecting the next king. My mission is to find a devoted adventurer and send them to court."
    )
    |> next()
    |> mes("[Messenger]")
    |> mes("They will let you know what")
    |> mes("you have to do in court.")
    |> mes("I hope you will help bring")
    |> mes("peace to Rune-Midgarts.")
    |> send_to_court()
  end

  defp send_to_court(ctx) do
    ctx
    |> set_char_var(:nk_prince, 1)
    |> setquest(10000)
    |> close()
  end
end
