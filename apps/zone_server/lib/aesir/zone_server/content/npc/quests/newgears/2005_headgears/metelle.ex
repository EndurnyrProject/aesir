defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Metelle do
  @moduledoc """
  Metelle, an Einbech girl who dreams of flying and makes Winter Hats.

  ## Behavior

  - Without the materials, she asks for 1 Black Dyestuffs, 999 Tiger Panties, 1 Frozen Rose and
    50,000 zeny.
  - With all of them, she offers to take them in exchange for a Winter Hat.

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
        map: "einbech",
        x: 70,
        y: 222,
        dir: 5,
        sprite: 91,
        name: "Metelle",
        scope: :shared,
        unique_name: "Metelle#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    if carrying_hat_materials?(ctx), do: ask_for_materials(ctx), else: describe_winter_hat(ctx)
  end

  defp carrying_hat_materials?(ctx) do
    count_item(ctx, 983) > 0 and count_item(ctx, 7267) >= 999 and count_item(ctx, 749) > 0 and
      zeny(ctx) >= 50_000
  end

  defp ask_for_materials(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Metelle]")
      |> mes("Oh, hello, what's this?")
      |> mes("You're carrying 1 Black")
      |> mes("Dyestuffs, 1 Frozen Rose,")
      |> mes("999 Tiger Panties and even")
      |> mes("50,000 zeny with you. That's")
      |> mes("enough to make a Winter Hat...")
      |> next()
      |> mes("[Metelle]")
      |> mes("Um, would you mind letting")
      |> mes("me have those items so that")
      |> mes("I can make a Winter Hat?")
      |> mes("I'd never be able to gather")
      |> mes("those things on my own...")
      |> next()
      |> select(["Let her have the items.", "Don't give her the items."])

    case choice do
      1 -> make_winter_hat(ctx)
      2 -> accept_refusal(ctx)
      _ -> ctx
    end
  end

  defp make_winter_hat(ctx) do
    ctx
    |> mes("[Metelle]")
    |> mes("Oh, thank you so much!")
    |> mes("I've always wanted to make")
    |> mes("this hat and try it on, even")
    |> mes("if it's just once. But don't")
    |> mes("worry, I'll give it to you~")
    |> mes("Now please next; a moment...")
    |> next()
    |> mes("[Metelle]")
    |> mes("Let's see...")
    |> mes("I've got to fold")
    |> mes("the rose like this...")
    |> mes("Be careful with the dye...")
    |> mes("Where did I put all those")
    |> mes("pan--Oh, here we are.")
    |> next()
    |> mes("[Metelle]")
    |> mes("^333333*Whew!*^000000")
    |> mes("Finally, it's done!")
    |> mes("Now, if you don't mind,")
    |> mes("let me try this hat on")
    |> mes("for just a little while.")
    |> delitem(983, 1)
    |> delitem(7267, 999)
    |> delitem(749, 1)
    |> pay_zeny(50_000)
    |> give_item(5115, 1)
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("[Metelle]")
    |> mes("Ahhhhhh~")
    |> mes("It just feels...")
    |> mes("I felt so free~")
    |> mes("It was everything")
    |> mes("I imagined it to be.")
    |> next()
    |> mes("[Metelle]")
    |> mes("Here, please take")
    |> mes("this Winter Hat. I really")
    |> mes("hope that you'll enjoy it")
    |> mes("as much as I do. Well then,")
    |> mes("be safe in your travels, okay?")
    |> close()
  end

  defp accept_refusal(ctx) do
    ctx
    |> mes("[Metelle]")
    |> mes("I'm sorry, I know that")
    |> mes("I was asking a pretty big")
    |> mes("favor from someone I just")
    |> mes("met. I hope you understand")
    |> mes("how much I really want to")
    |> mes("make that Winter Hat...")
    |> close()
  end

  defp describe_winter_hat(ctx) do
    ctx
    |> mes("[Metelle]")
    |> mes("Look at that blue")
    |> mes("sky. Don't you wish")
    |> mes("you could just soar")
    |> mes("through the heavens")
    |> mes("with your own wings?")
    |> next()
    |> mes("[Metelle]")
    |> mes("Of course, it's an")
    |> mes("impossible dream,")
    |> mes("but with this Winter Hat,")
    |> mes("you can at least enjoy the")
    |> mes("sensation of freedom that")
    |> mes("a bird in flight must feel.")
    |> next()
    |> mes("[Metelle]")
    |> mes("If you would like")
    |> mes("a hat like this, I would")
    |> mes("need to have some items")
    |> mes("that I don't think I can ever")
    |> mes("obtain on my very own.")
    |> next()
    |> mes("[Metelle]")
    |> mes("^FF00001 Black Dyestuffs^000000,")
    |> mes("^FF0000999 Tiger Panties^000000,")
    |> mes("^FF00001 Frozen Rose^000000 and")
    |> mes("^FF000050,000 zeny^000000. If you can")
    |> mes("bring those to me, I shall")
    |> mes("make you a Winter Hat.")
    |> close()
  end
end
