defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Rybio do
  @moduledoc """
  Rybio, an Underground Prison monster who knows how to awaken Phendark's inner demon.

  ## Behavior

  - After the player has whipped Phendark, recommends feeding him 369 Dark Crystal Fragments and
    repeats the advice until he has eaten them.
  - When the crystals do not work, suggests trying reverse psychology on him.
  - Says nothing outside those steps of the Zealotus Mask quest.

  ## Credits

  - Original from rAthena, authors and Contributors
    - MasterOfMuppets
    - ultramage
    - L0ne_W0lf
    - Xantara
    - Muad_Dib
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "gl_prison1",
        x: 100,
        y: 48,
        dir: 5,
        sprite: 1201,
        name: "Rybio",
        scope: :shared,
        unique_name: "Rybio#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :ZLMASKQ, 0) do
      2 -> give_chance_to_run(ctx)
      3 -> repeat_crystal_advice(ctx)
      4 -> suggest_reverse_psychology(ctx)
      5 -> muse_about_phendark(ctx)
      _ -> ctx
    end
  end

  defp give_chance_to_run(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Rybio]")
      |> mes("You know, I usually just")
      |> mes("run up and slash like crazy")
      |> mes("once I see you humans, but")
      |> mes("my heart's not in it today, so")
      |> mes("I'm gonna give you just one")
      |> mes("chance to run for your life.")
      |> next()
      |> select(["Talk about Phendark.", "Run for your life."])

    case choice do
      1 -> recommend_crystals(ctx)
      2 -> chase_away(ctx)
      _ -> ctx
    end
  end

  defp recommend_crystals(ctx) do
    ctx
    |> mes("[Rybio]")
    |> mes("What th--? You know the")
    |> mes("same Phendark I know?")
    |> mes("Dayam, that's weird. But")
    |> mes("yeah, him and Zealotus have")
    |> mes("some kind of... I dunno what")
    |> mes("it is, actually. Um, love?")
    |> next()
    |> mes("[Rybio]")
    |> mes("Anyway, Phendark has")
    |> mes("been acting really weird")
    |> mes("lately. I guess Zealotus")
    |> mes("loved him to the point that")
    |> mes("she abused him to the point")
    |> mes("that he's scared of humans now.")
    |> next()
    |> mes("[Rybio]")
    |> mes("Huh. You know what'd help?")
    |> mes("Dark Crystal Fragments. It's")
    |> mes("worthless to humans, but if")
    |> mes("creatures of darkness eat it,")
    |> mes("it brings out more of their")
    |> mes("inner demon. Scary, huh?")
    |> next()
    |> mes("[Rybio]")
    |> mes("Since Phendark's pretty big, and he's acting like a total wuss, you")
    |> mes("you should probably get him to eat ^3131FF369 Dark Crystal Fragments^000000. Don't")
    |> mes("worry, you should be able to find those all over Midgard.")
    |> next()
    |> mes("[Rybio]")
    |> mes("I dunno why a human")
    |> mes("like you would want to")
    |> mes("help one of us out, though.")
    |> mes("What's in it for you, exactly?")
    |> set_char_var(:ZLMASKQ, 3)
    |> close()
  end

  defp chase_away(ctx) do
    ctx
    |> mes("[Rybio]")
    |> mes("That's right!")
    |> mes("Run, get outta here!")
    |> mes("If you're not fast enough,")
    |> mes("I might eat you, human!")
    |> mes("...Well... Probably not.")
    |> close()
  end

  defp repeat_crystal_advice(ctx) do
    ctx
    |> mes("[Rybio]")
    |> mes("I don't get why someone")
    |> mes("like you, a seemingly heroic")
    |> mes("adventurer, would want to help")
    |> mes("out Phendark? Did Zealotus")
    |> mes("blackmail you or something?")
    |> next()
    |> mes("[Rybio]")
    |> mes("Well, you could")
    |> mes("probably help him")
    |> mes("by getting him to eat")
    |> mes("^3131FF369 Dark Crystal Fragments^000000")
    |> mes("to sort of stir up the demon")
    |> mes("that sleeping within, you know?")
    |> close()
  end

  defp suggest_reverse_psychology(ctx) do
    ctx
    |> mes("[Rybio]")
    |> mes("Feeding him all of those")
    |> mes("Dark Crystal Fragments didn't")
    |> mes("work? But that was supposed")
    |> mes("to be foolproof! Dayam, what")
    |> mes("the hell happened to Phendark's")
    |> mes("inner demon?! Man oh man...")
    |> next()
    |> mes("[Rybio]")
    |> mes("Well, I don't know what")
    |> mes("else you could try. I mean,")
    |> mes("maybe you could try motivating")
    |> mes("him. Reverse psychology?")
    |> mes("It's weird talking about this")
    |> mes("with a human. Hahahaha~")
    |> set_char_var(:ZLMASKQ, 5)
    |> close()
  end

  defp muse_about_phendark(ctx) do
    ctx
    |> mes("[Rybio]")
    |> mes("Phendark sure looks")
    |> mes("tough, but I guess even")
    |> mes("he isn't totally evil. Yeah.")
    |> mes("We monsters aren't all")
    |> mes("bad... Just mostly bad.")
    |> close()
  end
end
