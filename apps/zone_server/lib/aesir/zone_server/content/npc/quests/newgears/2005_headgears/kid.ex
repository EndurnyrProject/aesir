defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.Kid do
  @moduledoc """
  A poor child in Lighthalzen who begs for food for his sick mother and makes Baby Pacifiers.

  ## Behavior

  - Takes one Royal Jelly as a gift, then asks for a Nursing Bottle, a Nose Ring, a Pacifier and
    one more Royal Jelly.
  - With all four items in hand, he makes a Baby Pacifier right away, even for a player who never
    gave him the first Royal Jelly.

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
        map: "lighthalzen",
        x: 360,
        y: 313,
        dir: 3,
        sprite: 706,
        name: "Kid",
        scope: :shared,
        unique_name: "Kid#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx =
      ctx
      |> mes("[Kid]")
      |> mes(greeting(sex(ctx)))
      |> mes("Um, would you do")
      |> mes("me a favor, please?")
      |> next()

    if carrying_pacifier_materials?(ctx), do: make_pacifier(ctx), else: ask_favor(ctx)
  end

  defp greeting(1), do: "Hello, mister!"
  defp greeting(_female), do: "Hello, ma'am!"

  defp carrying_pacifier_materials?(ctx) do
    count_item(ctx, 526) > 0 and count_item(ctx, 7270) > 0 and count_item(ctx, 941) > 0 and
      count_item(ctx, 10004) > 0
  end

  defp make_pacifier(ctx) do
    ctx
    |> mes("[Kid]")
    |> mes("Oh! You brought me")
    |> mes("some Royal Jelly to")
    |> mes("eat, as well as everything")
    |> mes("I need to make a Baby Pacifier.")
    |> mes("Okay, let me get started on that right away. Just a moment...")
    |> next()
    |> mes("...")
    |> mes("......")
    |> next()
    |> mes("[Kid]")
    |> mes("Damn.")
    |> mes("That Royal Jelly")
    |> mes("was frickin' delicious!")
    |> mes("Now I can make your")
    |> mes("Baby Pacifier. Let's see")
    |> mes("here. Ah, here we go...")
    |> next()
    |> mes("[Kid]")
    |> mes("It's done!")
    |> mes("Now, you're the")
    |> mes("proud owner of your")
    |> mes("very own Baby Pacifier!")
    |> mes("I hope you're happy with")
    |> mes("yourself. Travel safe, okay?")
    |> delitem(526, 1)
    |> delitem(7270, 1)
    |> delitem(941, 1)
    |> delitem(10004, 1)
    |> give_item(5110, 1)
    |> close()
  end

  defp ask_favor(ctx) do
    {ctx, choice} = select(ctx, ["What do you need?", "Sorry, kid..."])

    case choice do
      1 -> beg_for_food(ctx)
      2 -> accept_brush_off(ctx)
      _ -> ctx
    end
  end

  defp beg_for_food(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Kid]")
      |> mes("Well, my mom has been")
      |> mes("sick recently, so both of")
      |> mes("us haven't been able to eat")
      |> mes("for the past few days. But")
      |> mes("if she doesn't eat, how does")
      |> mes("she expect to get better?")
      |> emotion(:cry)
      |> next()
      |> mes("[Kid]")
      |> mes("So I guess what I'm")
      |> mes("asking is, would you be")
      |> mes("able to spare some food?")
      |> next()
      |> select(["Help him.", "Refuse to help."])

    case choice do
      1 -> receive_help(ctx)
      2 -> accept_refusal(ctx)
      _ -> ctx
    end
  end

  defp receive_help(ctx) do
    if count_item(ctx, 526) > 0, do: take_royal_jelly(ctx), else: ask_for_royal_jelly(ctx)
  end

  defp ask_for_royal_jelly(ctx) do
    ctx
    |> mes("[Kid]")
    |> mes("If you would, do you think")
    |> mes("you can get some Royal Jelly")
    |> mes("that I can give to my mom? The old lady next door says that it's")
    |> mes("really nutritious and helps you get better faster if you're sick.")
    |> next()
    |> mes("[Kid]")
    |> mes("My mom would be mad")
    |> mes("at me if she found out")
    |> mes("I was begging for it, but")
    |> mes("Royal Jelly is too expensive")
    |> mes("for me to get without any help!")
    |> close()
  end

  defp take_royal_jelly(ctx) do
    ctx
    |> mes("[Kid]")
    |> mes("Oh, would it be alright")
    |> mes("if I have this Royal Jelly?")
    |> mes("It would really help my mom")
    |> mes("feel better. Thanks so much~")
    |> delitem(526, 1)
    |> next()
    |> mes("[Kid]")
    |> mes("Hey, to pay you back, why")
    |> mes("don't I make a Baby Pacifier")
    |> mes("for you? I learned how to make")
    |> mes("one when my baby brother was")
    |> mes("born. But first, I'll need some")
    |> mes("materials to put it together...")
    |> next()
    |> mes("[Kid]")
    |> mes("Would you")
    |> mes("please bring")
    |> mes("^3131FF1 Nursing Bottle^000000,")
    |> mes("^3131FF1 Nose Ring^000000 and")
    |> mes("^3131FF1 Pacifier^000000? Oh, and one")
    |> mes("more ^3131FFRoyal Jelly^000000 for me~")
    |> close()
  end

  defp accept_refusal(ctx) do
    ctx
    |> mes("[Kid]")
    |> mes("Oh... Um, that's")
    |> mes("alright. Maybe I was")
    |> mes("asking too much from")
    |> mes("you. I mean, it's true")
    |> mes("that you barely know me...")
    |> emotion(:cry)
    |> close()
  end

  defp accept_brush_off(ctx) do
    ctx
    |> mes("[Kid]")
    |> mes("Th-that's okay.")
    |> mes("I guess you must")
    |> mes("be so busy that you")
    |> mes("don't even have the")
    |> mes("time to listen to some")
    |> mes("little boy's problems...")
    |> emotion(:cry)
    |> close()
  end
end
