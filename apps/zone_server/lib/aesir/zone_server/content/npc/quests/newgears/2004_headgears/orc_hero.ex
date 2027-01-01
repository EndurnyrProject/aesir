defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.OrcHero do
  @moduledoc """
  The Orc Hero who replaces a broken horned helm with a helm of his own rank.

  ## Behavior

  - Sends away players who have not earned hero status from the Orc Warrior.
  - Recognizes heroes who have exactly one Heroic Emblem and carry or wear the Orcish Sword.
  - Occasionally notices the helm granted to Orc Warriors and offers to return it to the Orc
    Lord, giving an Orc Hero Helm marked with the player's name.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
    - Qwadrat
    - Lupus
    - Evera
    - KarLaeda
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "in_orcs01",
        x: 162,
        y: 33,
        dir: 1,
        sprite: 1087,
        name: "Orc Hero",
        scope: :shared,
        unique_name: "Orc Hero#1",
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_event("OnTouch_", ctx), do: talk(ctx)

  @impl true
  def on_talk(ctx), do: talk(ctx)

  defp talk(ctx) do
    if checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("- Wait a minute !! -")
      |> mes("- Currently you're carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please try again -")
      |> mes("- after you lose some weight. -")
      |> close()
    else
      converse(ctx, get_char_var(ctx, :orcs_hero_hat, 0))
    end
  end

  defp converse(ctx, stage) when stage < 16 do
    ctx
    |> mes("[Orc Hero]")
    |> mes("Stop bugging me")
    |> mes("and get outta here!")
    |> next()
    |> mes("[Orc Hero]")
    |> mes(
      "If you wish to challenge me, wait inside the forest at the west. I'm not in the mood to deal with humans right now."
    )
    |> next()
    |> mes("[Orc Hero]")
    |> mes("Now, hurry")
    |> mes("up and scram!!")
    |> close()
  end

  defp converse(ctx, 16) do
    if count_item(ctx, 968) == 1 and (count_item(ctx, 1124) > 0 or is_equipped(ctx, 1124) == 1),
      do: welcome_hero(ctx),
      else: doubt_hero(ctx)
  end

  defp converse(ctx, 17) do
    ctx
    |> mes("[Orc Hero]")
    |> mes("Muhahahaha~")
    |> mes("You're the")
    |> mes("strangest human")
    |> mes("I've ever met.")
    |> mes("Hahahahaha...")
    |> next()
    |> mes("[Orc Hero]")
    |> mes("I like you,")
    |> mes("human, I like you.")
    |> close()
  end

  defp converse(ctx, _stage) do
    ctx
    |> mes("[Orc Hero]")
    |> mes("....................")
    |> close()
  end

  defp welcome_hero(ctx) do
    if Enum.random(1..10) == 1 do
      ctx =
        ctx
        |> mes("[Orc Hero]")
        |> mes("Hm, are you the human who was granted status as an Orc Hero?")
        |> next()
        |> mes("[Orc Hero]")
        |> mes(
          "I hope you know the meaning of returning my Emblem. I expect that we will meet again on the battlefield."
        )

      if count_item(ctx, 2299) > 0, do: ask_for_helm(ctx), else: close(ctx)
    else
      ctx
      |> mes("[Orc Hero]")
      |> mes("Hm, are you the human who was granted status as an Orc Hero?")
      |> next()
      |> mes("[Orc Hero]")
      |> mes(
        " I hope you know the meaning of returning my Emblem. I expect that we will meet again on the battlefield."
      )
      |> close()
    end
  end

  defp ask_for_helm(ctx) do
    {ctx, choice} =
      ctx
      |> next()
      |> mes("[Orc Hero]")
      |> mes("Wait...")
      |> mes("Isn't that an Orc Warrior's Helm...?")
      |> next()
      |> mes("[Orc Hero]")
      |> mes("Wait a second...")
      |> mes("It's not! Ha...!")
      |> mes("Interesting!")
      |> mes("That's very")
      |> mes("interesting.")
      |> next()
      |> mes("[Orc Hero]")
      |> mes("I guess you don't know what's so special about this particular helm...")
      |> next()
      |> mes("[Orc Hero]")
      |> mes(
        "It actually belonged to one of our Orc Lords who was defeated by a human. He was so furious about losing that he broke the middle horn and threw it away!"
      )
      |> next()
      |> mes("[Orc Hero]")
      |> mes(
        "I was told that it somehow ended in the hands of a human, but I didn't know it was you, the human Orc Hero."
      )
      |> next()
      |> mes("[Orc Hero]")
      |> mes(
        "Alright, that belongs to the Orc Lord. I mean, even though it's now yours, it was given to you by mistake."
      )
      |> next()
      |> mes("[Orc Hero]")
      |> mes("Would you mind giving the item back to its owner, my human Orc Hero?")
      |> next()
      |> select(["Yes, I mind.", "No, I don't mind."])

    if choice == 1 do
      ctx
      |> mes("[Orc Hero]")
      |> mes(
        "Wow, you're so stubborn! Just treat the helm with care, and wear it with respect. Recognize that it has a long history..."
      )
      |> close()
    else
      exchange_helm(ctx)
    end
  end

  defp exchange_helm(ctx) do
    ctx
    |> mes("[Orc Hero]")
    |> mes(
      "Good, that's a good decision. I will give this back to him. Muhahahahaha... I didn't expect to see this thing again."
    )
    |> next()
    |> mes("[Orc Hero]")
    |> mes("Okay...")
    |> mes("Let me give you")
    |> mes("something useful!")
    |> next()
    |> mes("[Orc Hero]")
    |> mes(
      "Although you're a human, you're an Orc Hero amongst us now, so you should have a helm suitable for your position..."
    )
    |> next()
    |> delitem(2299, 1)
    |> set_char_var(:orcs_hero_hat, 17)
    |> get_named_item(5094, char_name(ctx, 0))
    |> mes("[Orc Hero]")
    |> mes(
      "There you go. I marked a small indication on it. So wear this helm from now on. Do you understand? My human Orc Hero."
    )
    |> close()
  end

  defp doubt_hero(ctx) do
    ctx
    |> mes("[Orc Hero]")
    |> mes("Hm, are you the human that was granted status as an Orc Hero?")
    |> next()
    |> mes("[Orc Hero]")
    |> mes(
      "Hmpf, I'm not convinced. Are you really the one who gave us our Emblems back? I don't think I can trust you..."
    )
    |> next()
    |> mes("[Orc Hero]")
    |> mes(
      "Yeh, you would think I'd remember getting whupped by an ugly human, but I tend not to remember faces when I'm too busy getting whomped on."
    )
    |> next()
    |> mes("[Orc Hero]")
    |> mes("I refuse to")
    |> mes("acknowledge someone")
    |> mes("like you who forgets")
    |> mes("our most basic customs!")
    |> next()
    |> mes("[Orc Hero]")
    |> mes("Grrrr...")
    |> mes("Come on!")
    |> mes("Let's meet outside west of the forest, and I'll test your strength again!")
    |> close()
  end
end
