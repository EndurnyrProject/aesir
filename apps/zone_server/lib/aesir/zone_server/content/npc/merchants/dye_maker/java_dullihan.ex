defmodule Aesir.ZoneServer.Content.Npc.Merchants.DyeMaker.JavaDullihan do
  @moduledoc """
  Java Dullihan, who makes the eight colored Dyestuffs from herbs.

  ## Behavior

  - Turns away players who are overloaded.
  - Names the materials and the fee of the chosen color, then trades them for the dyestuff.
  - Tells how he came to carry on his father's work.

  ## Credits

  - Original from rAthena, authors and contributors:
    - rAthena Dev Team
    - kobra_k88
    - Nexon
    - L0ne_W0lf
    - ultramage

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "morocc_in",
        x: 146,
        y: 99,
        dir: 3,
        sprite: 58,
        name: "Java Dullihan",
        scope: :shared
      }
    ]

  @red_herb 507
  @yellow_herb 508
  @white_herb 509
  @blue_herb 510
  @green_herb 511
  @empty_bottle 713
  @counteragent 973
  @mixture 974

  @prepared "Okay! I believe you would have everything prepared. Would you like to start the process?"

  @recipes [
    %{
      label: "Scarlet Dyestuffs",
      dyestuff: 975,
      fee: 3000,
      materials: [{@red_herb, 30}, {@counteragent, 1}, {@empty_bottle, 1}],
      request:
        "Mmm... I need 30 Red Herbs, 1 Counteragent, and 1 Empty Bottle to make Red Dyestuffs. The fee is only 3000 zeny to make it.",
      confirmation:
        "Ah! I think you would have everything ready. Would you like to start the process?"
    },
    %{
      label: "Lemon Dyestuffs",
      dyestuff: 976,
      fee: 3000,
      materials: [{@yellow_herb, 30}, {@counteragent, 1}, {@empty_bottle, 1}],
      request:
        "Mmm... I need 30 Yellow Herbs, 1 Couneragent, and 1 Empty Bottle to make Lemon Dyestuffs. The fee is only 3000 zeny to make it.",
      confirmation:
        "Ah! I think you would have everything ready. Would you like to start the process?"
    },
    %{
      label: "Cobaltblue Dyestuffs",
      dyestuff: 978,
      fee: 3500,
      materials: [{@blue_herb, 20}, {@counteragent, 1}, {@empty_bottle, 1}],
      request:
        "Mmm... I need 20 Blue Herbs, 1 Counteragent, and 1 Empty Bottle to make Cobaltblue Dyestuff. It's hard to use the Blue Herb, so the fee is going to be 3500 zeny.",
      confirmation:
        "Okay! I believe you would have everything ready. Would you like to start the process?"
    },
    %{
      label: "Darkgreen Dyestuffs",
      dyestuff: 979,
      fee: 5000,
      materials: [
        {@blue_herb, 5},
        {@green_herb, 20},
        {@yellow_herb, 20},
        {@mixture, 1},
        {@counteragent, 1},
        {@empty_bottle, 1}
      ],
      request:
        "Mmm... I need 5 Blue Herbs, 20 Green Herbs, 20 Yellow Herbs, 1 Counteragent, 1 Mixture, and 1 Empty Bottle to make Darkgreen Dyestuffs. Don't get all of the materials confused. The fee is only 5000 zeny.",
      confirmation: "Okay! I believe you would have everything ready. Shall we begin the process?"
    },
    %{
      label: "Orange Dyestuffs",
      dyestuff: 980,
      fee: 5000,
      materials: [
        {@red_herb, 20},
        {@yellow_herb, 20},
        {@mixture, 1},
        {@counteragent, 1},
        {@empty_bottle, 1}
      ],
      request:
        "Mmm... I need 20 Red Herbs, 20 Yellow Herbs, 1 Counteragent, 1 Mixture, and 1 Empty Bottle to make Orange Dyestuff. The fee is going to be 5000 zeny.",
      confirmation: @prepared
    },
    %{
      label: "Violet Dyestuffs",
      dyestuff: 981,
      fee: 5000,
      materials: [
        {@blue_herb, 10},
        {@red_herb, 30},
        {@mixture, 1},
        {@counteragent, 1},
        {@empty_bottle, 1}
      ],
      request:
        "Mmm... I need 10 Blue Herbs, 30 Red Herbs, 1 Counteragent, 1 Mixture, and 1 Empty Bottle to make Violet Dyestuffs. The fee will be 5000 zeny.",
      confirmation: @prepared
    },
    %{
      label: "White Dyestuffs",
      dyestuff: 982,
      fee: 3000,
      materials: [{@white_herb, 30}, {@counteragent, 1}, {@empty_bottle, 1}],
      request:
        "Mmm... I need 30 White Herbs, 1 Counteragent, and 1 Empty bottle to make White Dyestuffs. The fee will be 3000 zeny.",
      confirmation: @prepared
    },
    %{
      label: "Black Dyestuffs",
      dyestuff: 983,
      fee: 7000,
      materials: [
        {@red_herb, 30},
        {@yellow_herb, 30},
        {@green_herb, 30},
        {@blue_herb, 5},
        {@mixture, 1},
        {@counteragent, 1},
        {@empty_bottle, 1}
      ],
      request:
        "Mmm... I need 30 of each Red, Yellow, and Green Herb, 5 Blue Herbs, 1 Counteragent, 1 Mixture, and 1 Empty Bottle. The process takes longer and more effort than the others, so it is going to be 7000 zeny.",
      confirmation: @prepared
    }
  ]

  @impl true
  def on_talk(ctx) do
    if max_weight(ctx) - weight(ctx) < 200 or checkweight(ctx, [{1201, 1}]) == 0 do
      ctx
      |> mes("- Wait a moment! -")
      |> mes("- Currently you're carrying -")
      |> mes("- too many items with you. -")
      |> mes("- Please come back later -")
      |> mes("- after you put some items into kafra storage. -")
      |> close()
    else
      greet(ctx)
    end
  end

  defp greet(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("Wow...")
      |> mes("Such a nice day. Days like this are perfect to make dyes.")
      |> next()
      |> select(["Talk", "Make Dyestuffs", "Cancel"])

    case choice do
      1 -> offer_story(ctx)
      2 -> offer_dyes(ctx)
      3 -> advertise(ctx)
      _ -> ctx
    end
  end

  defp offer_story(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(
        "Erm, I don't really have much to say to you. But, if you would like me to tell you about my life, I can do that. It's a little long and boring, but would you like to listen?"
      )
      |> next()
      |> select(["Listen", "Don't Listen"])

    if choice == 1 do
      tell_story(ctx)
    else
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("Ahahahaha...")
      |> mes(
        "Well, I guess no one would want to listen to a measly dyemaker's story anyway. Hahaha...."
      )
      |> close()
    end
  end

  defp tell_story(ctx) do
    ctx
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "As long as I can remember, my father has been making dyes. He used to spend countless hours making dyes of different colors. Even when my mother passed away, he never stopped."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "At one point in my life, I became rebellious and ran away from home. I didn't want to be stuck to the family business and wanted to try other things."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes("Anyways...")
    |> mes(
      "I eventually wound up back home to carry on the family tradition, making dyes for 15 years already. I guess it was really in my blood."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "Something I realized these days is that now I can understand my father. Why my father devoted everything to making dyes..."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "In the middle of all that tedious and hard work, he probably felt the magic of those colors passing on so many dreams for other people."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "It was probably for those dreams that he tried so hard to make dyes for his customers..."
    )
    |> next()
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "Heh... How do I know this? Well, that's the way I feel right now. Since a couple years ago, I've been able to hear what the colors were saying..."
    )
    |> next()
    |> mes("[Dye Maker Java Dullian]")
    |> mes(
      "Just watch. Someday, I'm going to succeed in making the color my father wanted to, but never got the chance to make."
    )
    |> close()
  end

  defp offer_dyes(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(
        "Great! If you want it, I'll make it for you. I promise I'll make you the color you want. But what color dye would you like to make? The fee is different depending on the color."
      )
      |> next()
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(
        "Why, do you ask? Just remember that there are colors that are easy to make, and those that require more effort and work. Please don't think the fee is too expensive."
      )
      |> next()
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("The color of the dye is special, made with all my heart and soul.")
      |> next()
      |> select(Enum.map(@recipes, & &1.label) ++ ["Cancel"])

    case choice do
      choice when choice in 1..8 ->
        offer_recipe(ctx, Enum.at(@recipes, choice - 1))

      9 ->
        ctx
        |> mes("[Dye Maker Java Dullihan]")
        |> mes("Eeeehhhh!! What's this? You change your mind now!? So disappointing...")
        |> close()

      _ ->
        ctx
    end
  end

  defp offer_recipe(ctx, recipe) do
    {ctx, choice} =
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(recipe.request)
      |> next()
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(recipe.confirmation)
      |> next()
      |> select(["Make Dyestuffs", "Cancel"])

    if choice == 1 do
      make_dye(ctx, recipe)
    else
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("Eeeehhhh!! What's this?")
      |> mes("You change your mind now!? So disappointing...")
      |> advertise()
    end
  end

  defp make_dye(ctx, recipe) do
    if affordable?(ctx, recipe) do
      recipe.materials
      |> Enum.reduce(ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
      |> pay_zeny(recipe.fee)
      |> give_item(recipe.dyestuff, 1)
      |> mes("[Dye Maker Java Dullihan]")
      |> mes(
        "Hmm... It came out pretty well. A very rich color. Of course I'll be trying harder to make a more charming color..."
      )
      |> next()
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("Well, then. Stop by whenever you need more dyes.")
      |> close()
    else
      ctx
      |> mes("[Dye Maker Java Dullihan]")
      |> mes("Hmmm. Not enough...")
      |> mes(
        "I don't think I'll be able to make the color you want with those materials. Why don't you go get some more materials...?"
      )
      |> close()
    end
  end

  defp affordable?(ctx, recipe) do
    zeny(ctx) >= recipe.fee and
      Enum.all?(recipe.materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp advertise(ctx) do
    ctx
    |> mes("[Dye Maker Java Dullihan]")
    |> mes(
      "I'm not bragging or anything. But I have the skills to make dyestuff. If you ever need dyestuff, please come to me. I'll make them for you at a reasonable price."
    )
    |> close()
  end
end
