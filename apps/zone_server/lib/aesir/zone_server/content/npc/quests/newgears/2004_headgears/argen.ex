defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Argen do
  @moduledoc """
  Argen makes hairpins to impress the ladies and shares them with anyone who brings the materials.

  ## Behavior

  - Greets the player according to the character's sex and offers three hairpins.
  - Trades a Stellar and 400 Ectoplasm for an X Hairpin after warning that upgrades are lost.
  - Trades Alcohol and 500 Rotten Bandages for a Band Aid.
  - Trades a Romantic Flower, 10 Steel and 20,000 zeny for a Flower Hairpin and the leftover Stem.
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
        x: 129,
        y: 148,
        dir: 3,
        sprite: 779,
        name: "Argen",
        scope: :shared,
        unique_name: "Argen#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    if checkweight(ctx, [{1201, 1}]) == 0, do: overweight(ctx), else: offer_hairpins(ctx)
  end

  defp overweight(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("Hey~ why are you carrying so many items?")
    |> mes("You mind sharing them with me?")
    |> close()
  end

  defp offer_hairpins(ctx) do
    {ctx, choice} =
      ctx
      |> emotion(:scratch)
      |> mes("[Argen]")
      |> mes("Man, oh man~")
      |> mes("Am I bored~!")
      |> mes(
        "If I only knew more tricks with this yo-yo. Then I could really impress the ladies."
      )
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("Impress the ladies...?")
      |> next()
      |> emotion(:surprise)
      |> greet_by_sex()
      |> next()
      |> emotion(:smile)
      |> select([
        "^3131FFX Hairpin^000000",
        "^3131FFBand Aid^000000",
        "^3131FFFlower Hairpin^000000",
        "No thanks."
      ])

    case choice do
      1 -> x_hairpin(ctx)
      2 -> band_aid(ctx)
      3 -> flower_hairpin(ctx)
      4 -> decline(ctx)
      _ -> ctx
    end
  end

  defp greet_by_sex(ctx) do
    if sex(ctx) == 1 do
      ctx
      |> mes("[Argen]")
      |> mes(
        "Yeah dude. There are two things chicks dig. Small, adorable presents. And suave dudes."
      )
      |> next()
      |> mes("[Argen]")
      |> mes(
        "So, I got the cutesy present junk down. You know, instead of like, spending money on like a real gift, I make these little hairpin thingees."
      )
      |> next()
      |> mes("[Argen]")
      |> mes("As for being suave? Well, I do have this yo-yo...")
      |> next()
      |> mes("[Argen]")
      |> mes(
        "Heh. You look like you don't like wasting cash on girls either. I'm down with that. If you like, I can make you a hairpin that you can give as gifts to the ^FF3333ladies^000000."
      )
      |> next()
      |> mes("[Argen]")
      |> mes(
        "All you gotta do is bring me the stuff to make it. And if that hairpin's for yourself, well, I'm down with that jive too."
      )
    else
      ctx
      |> mes("[Argen]")
      |> mes("Whoa~! A lady...")
      |> mes("Wow, you're really cute! Tell you what...")
      |> next()
      |> mes("[Argen]")
      |> mes(
        "Since you're such a cutie, I'll put together a nice little hairpin for you. All you gotta do is bring me the stuff to make it."
      )
      |> next()
      |> mes("[Argen]")
      |> mes("So go ahead and tell me what kinda hairpin you're interested in.")
    end
  end

  defp x_hairpin(ctx) do
    if count_item(ctx, 2294) >= 1 and count_item(ctx, 7220) >= 400,
      do: confirm_x_hairpin(ctx),
      else: explain_x_hairpin(ctx)
  end

  defp confirm_x_hairpin(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Argen]")
      |> mes("X Hairpin!")
      |> mes("Nice choice~!")
      |> next()
      |> emotion(:surprise)
      |> mes("[Argen]")
      |> mes("Ah... Right.")
      |> mes("About the Stellar...")
      |> mes(
        "^CE3100If you use an upgraded Stellar to make this item, any upgrades will be lost. That okay with you?^000000"
      )
      |> next()
      |> select(["I don't mind.", "I will come back later."])

    case choice do
      1 -> make_x_hairpin(ctx)
      2 -> ctx |> mes("[Argen]") |> mes("No problem, take your time.") |> close()
      _ -> ctx
    end
  end

  defp make_x_hairpin(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("Alright, let's get to work.")
    |> next()
    |> mes("^3131FF * Scrape Scrape * ^000000")
    |> mes("^3131FF * Scrape Scrape * ^000000")
    |> next()
    |> emotion(:best)
    |> mes("[Argen]")
    |> mes("Alright, I'm done!")
    |> mes("So what do you think?")
    |> mes("Pretty cool, eh?")
    |> delitem(2294, 1)
    |> delitem(7220, 400)
    |> give_item(5079, 1)
    |> next()
    |> farewell()
  end

  defp explain_x_hairpin(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("Oh~")
    |> mes("You want a ^3131FFX Hairpin?^000000")
    |> mes("That's easy!")
    |> next()
    |> mes("[Argen]")
    |> mes("I need ^FF00001 Stellar^000000")
    |> mes("and ^FF0000400 Ectoplasm^000000.")
    |> mes("Tell me when you're ready!")
    |> close()
  end

  defp band_aid(ctx) do
    if count_item(ctx, 970) >= 1 and count_item(ctx, 930) >= 500,
      do: make_band_aid(ctx),
      else: explain_band_aid(ctx)
  end

  defp make_band_aid(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("Band Aid, eh?")
    |> mes("Got it! Hold on")
    |> mes("a sec, I'll be")
    |> mes("done in a bit.")
    |> next()
    |> mes("^3131FF * Scrape Scrape * ^000000")
    |> mes("^3131FF * Scrape Scrape * ^000000")
    |> next()
    |> emotion(:best)
    |> mes("[Argen]")
    |> mes("*Whew~!*")
    |> mes("I'm finished!")
    |> mes("Pretty cool, huh?")
    |> delitem(970, 1)
    |> delitem(930, 500)
    |> give_item(5063, 1)
    |> next()
    |> farewell()
  end

  defp explain_band_aid(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("Ah, a ^3131FFBand Aid^000000!")
    |> mes(
      "That stuff is great for faking injuries, or hiding a bald spot. Handy to have when you wanna ditch school."
    )
    |> next()
    |> mes("[Argen]")
    |> mes("Bring me ^FF00001 Alcohol^000000 and")
    |> mes("^FF0000500 Rotten Bandage^000000!")
    |> mes("Tell me when you're ready, yeah?")
    |> close()
  end

  defp flower_hairpin(ctx) do
    if count_item(ctx, 2269) >= 1 and count_item(ctx, 999) >= 10 and zeny(ctx) >= 20_000,
      do: make_flower_hairpin(ctx),
      else: explain_flower_hairpin(ctx)
  end

  defp make_flower_hairpin(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("You wanna a Flower Hairpin~?")
    |> mes("Alright, gimmie a minute, yeah?")
    |> next()
    |> mes("^3131FF - Scrape Scrape - ^000000")
    |> mes("^3131FF - Scrape Scrape - ^000000")
    |> next()
    |> emotion(:best)
    |> mes("[Argen]")
    |> mes("Ah... It's done!")
    |> mes("Hey, that looks pretty smooth! Oh, and uh, you can keep this leftover Stem.")
    |> delitem(2269, 1)
    |> delitem(999, 10)
    |> pay_zeny(20000)
    |> give_item(5061, 1)
    |> give_item(905, 1)
    |> next()
    |> farewell()
  end

  defp explain_flower_hairpin(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("You wanna a ^3131FFFlower Hairpin^000000!")
    |> mes(
      "Yeah, I've noticed cuties just love walking around with flowers in their mouths, and I was always like 'Whaaaat~?' But then I got this great idea!"
    )
    |> next()
    |> mes("[Argen]")
    |> mes(
      "Wouldn't some kinda... ^3131FFFlower Hairpin^000000 be a hit with chicks? So I tried making one, and it seemed to be pretty popular among my lady friends."
    )
    |> next()
    |> mes("[Argen]")
    |> mes(
      "And it's a much better way to use a flower than to put it on Pet Orc Warriors. Man, those things just look gnarly~"
    )
    |> next()
    |> mes("[Argen]")
    |> mes(
      "Well, if you want one, I'll make it. But I want you should pay me some royalties for my services. It's pretty hard to attach a flower to a hairpin, you know?"
    )
    |> next()
    |> mes("[Argen]")
    |> mes("It takes mad skill.")
    |> next()
    |> mes("[Argen]")
    |> mes("So, I want you to bring...")
    |> mes("^FF00001 Romantic Flower^000000,")
    |> mes("^FF000010 Steel^000000")
    |> mes("and ^3131FF20,000 zeny^000000!")
    |> mes("Got it? Cool~")
    |> close()
  end

  defp decline(ctx) do
    ctx
    |> mes("[Argen]")
    |> mes("I'm down with that.")
    |> mes(
      "If you want some kinda hairpin, just come back. I'll just be here, looking ^FF3333suaaave^000000 with this yo-yo."
    )
    |> close()
  end

  defp farewell(ctx) do
    ctx
    |> emotion(:wrap)
    |> mes("[Argen]")
    |> mes(
      "Feel free to come ask me if you want more hairpins. Hey, I know I look lazy, but I do like to make things for the ladies. See ya later~!"
    )
    |> close()
  end
end
