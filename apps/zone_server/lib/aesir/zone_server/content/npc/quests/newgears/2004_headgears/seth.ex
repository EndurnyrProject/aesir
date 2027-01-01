defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Seth do
  @moduledoc """
  Seth is a little boy who folds a Tulip Hairpin for players who bring him the materials.

  ## Behavior

  - Explains what he needs, or cries when the player refuses to help.
  - Trades a Mr. Smile and Scarlet Dyestuffs for a Tulip Hairpin, and hands the leftovers (a
    Shell) to Novices and Super Novices.
  - Turns away players who cannot carry another item.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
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
        map: "geffen",
        x: 83,
        y: 189,
        dir: 5,
        sprite: 716,
        name: "Seth",
        scope: :shared,
        unique_name: "Seth#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    if checkweight(ctx, [{1201, 1}]) == 0, do: overweight(ctx), else: show_origami(ctx)
  end

  defp overweight(ctx) do
    ctx
    |> mes(" [Seth]")
    |> mes("Whoa, why are you carrying so many items with you?")
    |> mes(
      "You look so heavy...! Maybe you can walk more easily if you put some of your stuff away?"
    )
    |> close()
  end

  defp show_origami(ctx) do
    ctx =
      ctx
      |> mes(" [Seth]")
      |> mes("Hello, my name is Seth!")
      |> mes(
        "I like folding paper and making origami. I made my mommy a big paper boat, and she gave me a big smile and patted my head!"
      )
      |> emotion(:smile)
      |> next()
      |> mes("[Seth]")
      |> mes(
        "Today at school, I learned how to make a paper flower! The flower was sort of hard, but now I can do it! Then I made a tiny tiny flower and put in on my head~"
      )
      |> emotion(:throb)
      |> next()

    if count_item(ctx, 2278) > 0 and count_item(ctx, 975) > 0,
      do: offer_paper_flower(ctx),
      else: lack_materials(ctx)
  end

  defp offer_paper_flower(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Seth]")
      |> mes("Hey~!")
      |> mes(
        "You have a Mr. Smile and Scarlet Dyestuffs! Yaaay~! I could use those and make you a paper flower. C'mon, lemme show you!"
      )
      |> emotion(:profusely_sweat)
      |> next()
      |> mes("[Seth]")
      |> mes("Lemme make")
      |> mes("one for you,")
      |> mes("pwease pwease?")
      |> emotion(:profusely_sweat)
      |> next()
      |> select(["Alright!", "No thanks kid.", "Boys aren't supposed to make flowers."])

    case choice do
      1 -> fold_paper_flower(ctx)
      2 -> disappoint(ctx)
      3 -> tease(ctx)
      _ -> ctx
    end
  end

  defp fold_paper_flower(ctx) do
    ctx
    |> emotion(:smile)
    |> mes("[Seth]")
    |> mes("Yay~")
    |> mes("You're the best!")
    |> next()
    |> mes("[Seth]")
    |> mes("Let's see...")
    |> mes("I cut Mr. Smile this way~.")
    |> mes("*Snip Snip Snip~~*")
    |> mes("*Snip...Snip...*")
    |> mes("Yyyyyaaaeeep...")
    |> emotion(:delight)
    |> next()
    |> mes("[Seth]")
    |> mes("Tah dah~!")
    |> next()
    |> delitem(2278, 1)
    |> delitem(975, 1)
    |> give_item(5077, 1)
    |> mes("[Seth]")
    |> mes("Heheheh~!")
    |> mes("I'm done!")
    |> mes("I did a good job, didn't I?")
    |> next()
    |> give_leftovers()
    |> mes("[Seth]")
    |> mes("I'm a good boy!")
    |> mes("I'm gonna make one for my little sister~! And everybody I love!")
    |> next()
    |> mes("[Seth]")
    |> mes(
      "If you want to see me make another one, just bring more Scarlet Dyestuffs and Mr.Smile, okay? Bye bye~!"
    )
    |> close()
  end

  defp give_leftovers(ctx) do
    if base_job(ctx) in [:novice, :super_novice] do
      ctx
      |> mes("[Seth]")
      |> mes("Oh, here's the leftovers. Mommy says that we should always save things. Heh heh~")
      |> give_item(935, 1)
      |> next()
    else
      ctx
    end
  end

  defp disappoint(ctx) do
    ctx
    |> mes("[Seth]")
    |> mes("*Sniff sniff*")
    |> mes("O-okay...")
    |> mes("But I just wanted to show you how good I am...")
    |> emotion(:cry)
    |> close()
  end

  defp tease(ctx) do
    ctx
    |> player_title()
    |> mes("Hey.")
    |> next()
    |> player_title()
    |> mes("Boys aren't supposed to make flowers.")
    |> next()
    |> mes("[Seth]")
    |> mes("Waaaaaaah~!")
    |> mes("But flowers are so nice and pweety!!!")
    |> emotion(:cry)
    |> close()
  end

  defp lack_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Seth]")
      |> mes("You want me to show you? Huh?")
      |> mes("I can do it you want!")
      |> next()
      |> mes("[Seth]")
      |> mes("Uh oh...")
      |> mes("But I don't have anything to make paper flowers out of.")
      |> next()
      |> select(["I'll get what you need.", "Too bad!"])

    if choice == 1 do
      ctx
      |> mes("[Seth]")
      |> mes("Okay okay...")
      |> mes("I neeeeed...")
      |> mes("^3131FF1 Mr. Smile^000000 and")
      |> mes("^3131FF1 Scarlet Dyestuffs^000000.")
      |> mes("Then I can make you a tiiiiny little flower.")
      |> next()
      |> mes("[Seth]")
      |> mes("Seth will wait for you here. Promise me you'll come back?")
      |> close()
    else
      ctx |> emotion(:cry) |> mes("[Seth]") |> mes("Wah~~~~~!") |> close()
    end
  end

  defp player_title(ctx), do: mes(ctx, "[#{char_name(ctx, 0)}]")
end
