defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.FuzzyFuzz do
  @moduledoc """
  Fuzzy Fuzz, a stuffed animal maker who works for Santa, makes Teddybear Hats for free.

  ## Behavior

  - Explains the recipe, with praise that depends on the character's sex.
  - Trades a Panda Hat, 100 Needle Packets, 100 Spools and 300 Black Bear Skins for a Teddybear
    Hat.
  - Turns away players who cannot carry another item, or who bring the materials with less than
    200 weight free.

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
        map: "xmas",
        x: 175,
        y: 156,
        dir: 3,
        sprite: 712,
        name: "Fuzzy Fuzz",
        scope: :shared,
        unique_name: "Fuzzy Fuzz#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      not has_materials?(ctx) -> explain_teddybear_hat(ctx)
      max_weight(ctx) - weight(ctx) < 2000 -> request_free_weight(ctx)
      true -> make_teddybear_hat(ctx)
    end
  end

  defp overweight(ctx) do
    ctx
    |> mes("- Wait a minute! -")
    |> mes("- Currently you're carrying -")
    |> mes("- too many items with you. -")
    |> mes("- Please try again after -")
    |> mes("- you put some items into Kafra Storage. -")
    |> close()
  end

  defp has_materials?(ctx) do
    count_item(ctx, 5030) >= 1 and count_item(ctx, 7213) >= 100 and
      count_item(ctx, 7217) >= 100 and count_item(ctx, 7161) >= 300
  end

  defp request_free_weight(ctx) do
    ctx
    |> mes("[Fuzzy Fuzz]")
    |> mes(
      "You brought every material I need, but unfortunately you don't have enough space in your inventory. Try and place some of your items into Kafra Storage first."
    )
    |> close()
  end

  defp make_teddybear_hat(ctx) do
    ctx
    |> mes("[Fuzzy Fuzz]")
    |> mes(
      "Excellent! You brought everything! Please make yourself comfortable while I make you your Teddybear Hat."
    )
    |> next()
    |> emotion(:delight)
    |> mes("[Fuzzy Fuzz]")
    |> mes("Hmm Hm Hmm...")
    |> mes("Tear this off...")
    |> mes("Knit this on....")
    |> mes("Okay, it's almost done...")
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> emotion(:fret)
    |> mes(
      "There is an old saying, 'Everything comes to those who wait.' Oh, are you freezing? Why don't you rub your hands together?"
    )
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> emotion(:aha)
    |> mes(
      "It's complete! There you go. I think this one will look really good on you! Please take good care of this hat."
    )
    |> delitem(5030, 1)
    |> delitem(7213, 100)
    |> delitem(7217, 100)
    |> delitem(7161, 300)
    |> give_item(5059, 1)
    |> close()
  end

  defp explain_teddybear_hat(ctx) do
    ctx
    |> emotion(:surprise)
    |> mes("[Fuzzy Fuzz]")
    |> mes("Hello there, young man.")
    |> mes("What brings you to Lutie, town of goodwill and year round Christmas cheer?")
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> mes(
      "I'm a master of creating stuffed animals, which make great presents. As we all know, everyone loves to hug cute and cuddly stuffed animals."
    )
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> mes(
      "My specialty is the 'Teddybear Hat.' When it's worn, it makes you as cute as a teddy bear, and your hugs twice as warm and cuddly."
    )
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> praise_by_sex()
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> mes(
      "Unfortunately, I don't have any material to make the headgear right now. But if you bring the materials, I will make you a 'Teddybear Hat' for free."
    )
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> mes("Let's see...")
    |> mes("I'll need...")
    |> mes("^0000FF1 Panda Hat^000000,")
    |> mes("^0000FF100 Needle Packet^000000,")
    |> mes("^0000FF100 Spool^000000 and")
    |> mes("^0000FF300 Black Bear Skin^000000.")
    |> next()
    |> mes("[Fuzzy Fuzz]")
    |> mes("So, do you think you can get all of them? I will be here waiting for you.")
    |> emotion(:smile)
    |> close()
  end

  defp praise_by_sex(ctx) do
    if sex(ctx) == 1 do
      ctx
      |> mes(
        "The 'Teddybear Hat' can't be worn by just anyone, since it's cuddling powers are easily abused."
      )
      |> next()
      |> mes("[Fuzzy Fuzz]")
      |> mes(
        "But I sense that you are an adventurer with a pure heart and would not use the Teddybear Hat for selfish gain."
      )
      |> next()
      |> mes("[Fuzzy Fuzz]")
      |> mes(
        "You can learn a lot about telling good people from the naughty after working for Santa for a loooong time..."
      )
    else
      ctx
      |> mes(
        "I sense that you are an adventurer with a good heart, and that a sweet girl like you deserves a nice gift."
      )
      |> next()
      |> mes("[Fuzzy Fuzz]")
      |> mes("You know more about such things after working for Santa for so long.")
    end
  end
end
