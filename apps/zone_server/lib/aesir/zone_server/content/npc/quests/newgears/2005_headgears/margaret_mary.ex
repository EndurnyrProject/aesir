defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.MargaretMary do
  @moduledoc """
  Margaret Mary, a Lighthalzen rose lover who makes Mystic Roses.

  ## Behavior

  - Without the materials, she asks for 10 2 Carat Diamonds, 3 Witherless Roses, 1 White Dyestuffs
    and 50,000 zeny.
  - With all of them, she offers to turn them into a Mystic Rose.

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
        map: "lhz_in02",
        x: 91,
        y: 38,
        dir: 5,
        sprite: 90,
        name: "Margaret Mary",
        scope: :shared,
        unique_name: "Margaret Mary#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Margaret Mary]")
      |> mes("The white rose, in its")
      |> mes("purity and simplicity, is")
      |> mes("like a woman who doesn't")
      |> mes("need jewels or fancy dresses")
      |> mes("to look noble and beautiful. It's the perfect gift for a lady.")
      |> next()
      |> select(["Make a Mystic Rose.", "End Conversation."])

    case choice do
      1 -> discuss_mystic_rose(ctx)
      2 -> dread_thorns(ctx)
      _ -> ctx
    end
  end

  defp discuss_mystic_rose(ctx) do
    if carrying_rose_materials?(ctx), do: ask_for_materials(ctx), else: describe_mystic_rose(ctx)
  end

  defp carrying_rose_materials?(ctx) do
    count_item(ctx, 731) >= 10 and count_item(ctx, 748) >= 3 and count_item(ctx, 982) > 0 and
      zeny(ctx) >= 50_000
  end

  defp ask_for_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Margaret Mary]")
      |> mes("Ah, I see that you've brought")
      |> mes("what I need to bleach the blood")
      |> mes("red hue from these Witherless")
      |> mes("Roses and adorn these flowers")
      |> mes("with eternal elegance. May I use these items to make a Mystic Rose?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 -> make_mystic_rose(ctx)
      2 -> dread_thorns(ctx)
      _ -> ctx
    end
  end

  defp make_mystic_rose(ctx) do
    ctx
    |> mes("[Margaret Mary]")
    |> mes("Thank you. Please")
    |> mes("next; a moment while")
    |> mes("I concentrate in order to")
    |> mes("preserve the natural beauty")
    |> mes("of these gorgeous flowers...")
    |> next()
    |> mes("[Margaret Mary]")
    |> mes("The rose truly is the")
    |> mes("undisputed queen of all")
    |> mes("flowers. All other flora must")
    |> mes("humbly bow to its regal beauty.")
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("...")
    |> mes("......")
    |> mes(".........")
    |> next()
    |> mes("[Margaret Mary]")
    |> mes("There, it is finished.")
    |> mes("Please remember to wear")
    |> mes("your hair in an elegant and")
    |> mes("refined manner when wearing")
    |> mes("the Mystic Rose so as not to disgrace these beautiful flowers.")
    |> delitem(731, 10)
    |> delitem(748, 3)
    |> delitem(982, 1)
    |> pay_zeny(50_000)
    |> give_item(5117, 1)
    |> close()
  end

  defp describe_mystic_rose(ctx) do
    ctx
    |> mes("[Margaret Mary]")
    |> mes("I love roses, but it makes")
    |> mes("me sad that their beauty")
    |> mes("fades far too soon. And so,")
    |> mes("I've found a way to preserve")
    |> mes("the beauty of the roses, so")
    |> mes("that it lasts for all eternity.")
    |> next()
    |> mes("[Margaret Mary]")
    |> mes("Do you love roses as well?")
    |> mes("If you like, I can make a")
    |> mes("^3131FFMystic Rose^000000 that you can wear")
    |> mes("upon your crown. It's not easy")
    |> mes("for me to create, but I believe that you would enjoy it greatly.")
    |> next()
    |> mes("[Margaret Mary]")
    |> mes("Please bring me")
    |> mes("^3131FF10 2 Carat Diamonds^000000,")
    |> mes("^3131FF3 Witherless Roses^000000,")
    |> mes("^3131FF1 White Dyestuffs^000000 and")
    |> mes("^3131FF50,000 zeny^000000 if you would")
    |> mes("like to have a Mystic Rose.")
    |> close()
  end

  defp dread_thorns(ctx) do
    ctx
    |> mes("[Margaret Mary]")
    |> mes("White roses with thorns")
    |> mes("makes my heart beat with")
    |> mes("unceasing trepidation. What")
    |> mes("if I prick my finger and shed")
    |> mes("blood on its snow white petals?")
    |> close()
  end
end
