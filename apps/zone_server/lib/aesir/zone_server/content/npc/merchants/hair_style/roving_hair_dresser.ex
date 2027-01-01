defmodule Aesir.ZoneServer.Content.Npc.Merchants.HairStyle.RovingHairDresser do
  @moduledoc """
  Rui Vishop, the self-styled hair sculptor of Alberta and rival of the hair dresser Veronica.

  ## Behavior

  - Gives players of base level 60 or higher a random hairstyle from 1 to 19 and a random hair
    color for 199,800 zeny. The player does not choose either.
  - Complains about Veronica's salon, where customers pick their own hairstyle.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Muad_Dib
    - Samuray22
    - Kisuka
    - L0ne_W0lf
    - JohnnyPlayy
    - Dr.Evil
    - Nexon
    - Silent

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alberta",
        x: 33,
        y: 141,
        dir: 7,
        sprite: 87,
        name: "Roving Hair Dresser",
        scope: :shared
      }
    ]

  @fee 199_800

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Rui Vishop]")
      |> mes("That Veronica...")
      |> mes("Hah! Best hair dresser my ass.")
      |> mes("She's not the best hair dresser...")
      |> mes("...")
      |> mes("I am!")
      |> next()
      |> mes("[Rui Vishop]")
      |> mes("I, Rui Vishop, the man to whom")
      |> mes("all scalps are canvases")
      |> mes("waiting to be transformed into")
      |> mes("works of magnificent art~!")
      |> next()
      |> select(["What are you?", "Do my hair, please!", "....."])

    case choice do
      1 -> denounce_veronica(ctx)
      2 -> consider_customer(ctx)
      3 -> lament_ignorance(ctx)
      _ -> ctx
    end
  end

  defp denounce_veronica(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("Do you not know that I, Rui")
    |> mes("Vishop, maestro of the shears")
    |> mes("and sculptor of hair, am an")
    |> mes("artist far ahead of his time?!")
    |> mes("Well, I suppose an adventurer")
    |> mes("like yourself wouldn't know...")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("As a hair sculptor, I find joy")
    |> mes("in bestowing upon others the")
    |> mes("supreme favour of doing their")
    |> mes("hairstyle at a reasonable price.")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Recently, however, I happened to")
    |> mes("overhear that some tyro has had")
    |> mes("the audacity to call herself a")
    |> mes("hair dresser.")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("So one day I went there,")
    |> mes("pretending to be a customer.")
    |> mes("I was apalled to see the boring,")
    |> mes("lifeless hairstyles that she was")
    |> mes("giving all of her clients...")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("It wasn't hard to notice that her")
    |> mes("skills, or lack thereof, are a")
    |> mes("joke. She brings shame to the")
    |> mes("great and honorable")
    |> mes("profession of hair dressing.")
    |> mes("A complete and utter disgrace!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("But the worst part was...")
    |> mes("she forced her customers to")
    |> mes("choose a hairstyle before she")
    |> mes("styled their hair!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("That's not how talented hair")
    |> mes("dressers do their job! She")
    |> mes("should know what hair style will")
    |> mes("fit a customer without ever")
    |> mes("asking them!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("If by any chance you decide to")
    |> mes("do your hair, don't even think")
    |> mes("about giving her patronage.")
    |> mes("Instead, you may ask for my")
    |> mes("services. I assure you, I am")
    |> mes("faaaar better than her.")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Do you understand? I mean, don't")
    |> mes("let her ruin your hair needlessly!")
    |> mes("You could get a Swordman to hack")
    |> mes("away at your hair if you want a")
    |> mes("hairstyle that horrible~!")
    |> close()
  end

  defp lament_ignorance(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("What? What a shame!")
    |> mes("Will you let that...that")
    |> mes("charlatan of a hair dresser ruin")
    |> mes("your hairstyle!? I'm sure the")
    |> mes("heavens are crying tears of")
    |> mes("pity at mankind's ignorance...")
    |> close()
  end

  defp consider_customer(ctx) do
    cond do
      base_level(ctx) < 60 -> praise_current_style(ctx)
      zeny(ctx) < @fee -> quote_fee(ctx)
      true -> confirm_service(ctx)
    end
  end

  defp praise_current_style(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("Hmm, I must say, your current")
    |> mes("style fits you best. Trust me, I know what I am saying.")
    |> close()
  end

  defp quote_fee(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("Ah, I see that that you can")
    |> mes("recognize genius when it is")
    |> mes("right before you. In light")
    |> mes("of your good taste, I will")
    |> mes("only require money for my")
    |> mes("services.")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Simply pay me the small")
    |> mes("fee of 199,800 zeny. You must")
    |> mes("know that I am doing you a")
    |> mes("huge favor by charging you")
    |> mes("such a small amount. My")
    |> mes("art is priceless, after all.")
    |> close()
  end

  defp confirm_service(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Rui Vishop]")
      |> mes("Alright, I will be taking my")
      |> mes("199,800 zeny service charge now.")
      |> next()
      |> mes("[Rui Vishop]")
      |> mes("If you don't wish to do")
      |> mes("this right now, though I can't")
      |> mes("imagine why, you may ask that")
      |> mes("stupid hair dresser to")
      |> mes("do her clumsy work on you...")
      |> next()
      |> select(["No, please do my hair.", "Umm, I changed my mind."])

    case choice do
      1 -> sculpt_hair(ctx)
      _ -> scorn_refusal(ctx)
    end
  end

  defp sculpt_hair(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("O~k~a~y!")
    |> mes("Now, let us begin~!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Wooooo~oooohhhh!! Toohhhhh~oooohhhh!!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Woooooo~aaaaaaahhhhh!!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Voila!")
    |> next()
    |> mes("[Rui Vishop]")
    |> mes("Oh, great~ it's awesome!")
    |> mes("Another Vishop masterpiece~")
    |> mes("Once more I've outdone myself.")
    |> mes("It's such a unique and talented")
    |> mes("style! Yes, I am the best! Wooohahahahahaha!")
    |> pay_zeny(@fee)
    |> setlook(1, Enum.random(1..19))
    |> setlook(6, Enum.random(1..8))
    |> close()
  end

  defp scorn_refusal(ctx) do
    ctx
    |> mes("[Rui Vishop]")
    |> mes("Bah! Alright! It's your decision.")
    |> mes("But don't blame me later!")
    |> mes("One day you'll wake up, realize")
    |> mes("you're ugly and regret not")
    |> mes("having my genius shape every lock")
    |> mes("of hair on your head.")
    |> close()
  end
end
