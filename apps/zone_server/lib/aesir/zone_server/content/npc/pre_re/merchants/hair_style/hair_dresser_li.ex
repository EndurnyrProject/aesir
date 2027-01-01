defmodule Aesir.ZoneServer.Content.Npc.PreRe.Merchants.HairStyle.HairDresserLi do
  @moduledoc """
  Prince Shammi, the hair dresser who runs the Lighthalzen beauty shop.

  ## Behavior

  - Previews and describes the eight hairstyles he offers for the player's sex.
  - Changes the hairstyle of players of base level 60 or higher to one of numbers 20 to 27 for
    99,800 zeny, 3 Counteragents, 3 Mixtures and 100 each of five kinds of hair. He announces
    only numbers 20 to 25.
  - Dyes undyed hair for free in one of eight colors. Dyed hair returns to its default color.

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
    scope: :pre_renewal,
    spawn: [
      %{
        map: "lhz_in02",
        x: 100,
        y: 143,
        dir: 3,
        sprite: 122,
        name: "Hair Dresser",
        scope: :pre_renewal,
        unique_name: "Hair Dresser#li"
      }
    ]

  @fee 99_800

  # Counteragent, Mixture, Daenggie, Short Daenggie, Black, Golden and Glossy Hair.
  @materials [{973, 3}, {974, 3}, {901, 100}, {1094, 100}, {1020, 100}, {1060, 100}, {7152, 100}]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Prince Shammi]")
      |> mes("Welcome to Prince Shammi's")
      |> mes("Beauty Shop, the place to go")
      |> mes("for faaabulous hair. Don't be")
      |> mes("shy, tell me exactly how you")
      |> mes("want me to make you glamorous~")
      |> next()
      |> select(["Check all hairstyles", "Change hairstyle", "Cancel"])

    case choice do
      1 -> browse_styles(ctx)
      2 -> consider_customer(ctx)
      3 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("Humm ? ")
    |> mes("Maybe you don't understand")
    |> mes("my futuristic styles.")
    |> mes("Goodbye! ")
    |> close()
  end

  defp browse_styles(ctx) do
    {ctx, collection} =
      ctx
      |> mes("[Prince Shammi]")
      |> mes("Oh, would you like to")
      |> mes("see all of the trendy new")
      |> mes("hairstyles I offer?")
      |> next()
      |> mes("[Prince Shammi]")
      |> mes("Please, oh please, choose from the following styles and I will show you a preview.")
      |> next()
      |> select(["Old Hairstyles", "New Hairstyles"])

    case {collection, sex(ctx)} do
      {1, 1} -> browse_old_mens_styles(ctx)
      {1, _} -> browse_old_womens_styles(ctx)
      {2, 1} -> browse_new_mens_styles(ctx)
      {2, _} -> browse_new_womens_styles(ctx)
      _ -> ctx
    end
  end

  defp browse_old_mens_styles(ctx) do
    {ctx, choice} =
      select(ctx, [
        "Petite Style",
        "Executioner Style",
        "Prince Style",
        "Deviace Style",
        "Cancel"
      ])

    case choice do
      1 ->
        ctx
        |> cutin("hair_m_20", 4)
        |> mes("[Prince Shammi]")
        |> mes("This is the ^3131FFPetite Style^000000,")
        |> mes("which softens the gentleman's")
        |> mes("appearance with long braids")
        |> mes("for a fluffier appearance.")
        |> end_preview()

      2 ->
        ctx
        |> cutin("hair_m_21", 4)
        |> mes("[Prince Shammi]")
        |> mes("Oh, the ^3131FFExecutioner Style^000000!")
        |> mes("It's a rugged, shaggy style")
        |> mes("for that tough guy look that's")
        |> mes("becoming popular these days.")
        |> mes("And every girl loves a tough")
        |> mes("guy, right? ^333333*Tee hee~*^000000")
        |> end_preview()

      3 ->
        ctx
        |> cutin("hair_m_22", 4)
        |> mes("[Prince Shammi]")
        |> mes("You certainly have an")
        |> mes("eye for fashion! Yes, this")
        |> mes("is the ^3131FFPrince Style^000000, the")
        |> mes("pinnacle of sexiness and")
        |> mes("sophistication. Magnifique, no?")
        |> mes("Yes, choose this one, this one!")
        |> end_preview()

      4 ->
        ctx
        |> cutin("hair_m_23", 4)
        |> mes("[Prince Shammi]")
        |> mes("A-ha~! The ^3131FFDeviace Style^000000!")
        |> mes("This is much like the Prince")
        |> mes("Style, but with shorter hair")
        |> mes("in the back. Yes, this look")
        |> mes("is very neat and dandy.")
        |> end_preview()

      5 ->
        ctx
        |> cutin("hair_f_01", 255)
        |> urge_boldness()
        |> cutin("", 255)

      _ ->
        ctx
    end
  end

  defp browse_old_womens_styles(ctx) do
    {ctx, choice} =
      select(ctx, [
        "Spring Rabbit Style",
        "Harpy Style",
        "Medusa Style",
        "Isis Style",
        "Cancel"
      ])

    case choice do
      1 ->
        ctx
        |> cutin("hair_f_20", 4)
        |> mes("[Prince Shammi]")
        |> mes("Oh yes, this is the ")
        |> mes("^3131FFSpring Rabbit Style^000000.")
        |> mes("The bobbing forelock")
        |> mes("adds an aura of chic,")
        |> mes("cutsiness and playfulness.")
        |> mes("Yes? No? Yes? No? Oh yes!")
        |> end_preview()

      2 ->
        ctx
        |> cutin("hair_f_21", 4)
        |> mes("[Prince Shammi]")
        |> mes("Ooh, are you interested")
        |> mes("in the ^3131FFHarpy Style^000000? The")
        |> mes("natural curl coupled with")
        |> mes("the pony tail results in")
        |> mes("a sophisticated, yet very")
        |> mes("natural and relaxed look~")
        |> end_preview()

      3 ->
        ctx
        |> cutin("hair_f_22", 4)
        |> mes("[Prince Shammi]")
        |> mes("Ahh, the ^3131FFMedusa Style^000000~")
        |> mes("These boldy flowing locks")
        |> mes("scream power and dominance")
        |> mes("and is ideal for the big career")
        |> mes("woman who wishes to be...")
        |> mes("irresistable to men~")
        |> end_preview()

      4 ->
        ctx
        |> cutin("hair_f_23", 4)
        |> mes("[Prince Shammi]")
        |> mes("Ooh, the ^3131FFIsis Style^000000~")
        |> mes("Yes, you'll look very cute")
        |> mes("with your hair in buns on")
        |> mes("on both sides of your head.")
        |> mes("It'll be very darling on you!")
        |> end_preview()

      5 ->
        urge_boldness(ctx)

      _ ->
        ctx
    end
  end

  defp browse_new_mens_styles(ctx) do
    {ctx, choice} =
      select(ctx, [
        "Emergency Heal Perm",
        "Aura Blade Cut",
        "Power Swing",
        "Renovatio Cut",
        "Cancel"
      ])

    case choice do
      1 ->
        ctx
        |> cutin("hair_m_24", 4)
        |> mes("[Prince Shammi]")
        |> mes("This is the ^3131FFEmergency Heal Perm^000000")
        |> mes("It is quite popular among the healing class.")
        |> end_preview()

      2 ->
        ctx
        |> cutin("hair_m_25", 4)
        |> mes("[Prince Shammi]")
        |> mes("You must be after a lady yes?")
        |> mes("The ^3131FFAura Blade Cut^000000")
        |> mes("is known to make the ladies swoon, you tiger you!")
        |> end_preview()

      3 ->
        ctx
        |> cutin("hair_m_26", 4)
        |> mes("[Prince Shammi]")
        |> mes("Oh you brute!")
        |> mes("^3131FFPower Swing Cut^000000")
        |> mes("Flex your style muscles with this hairstyle. This is definitely your look.")
        |> end_preview()

      4 ->
        ctx
        |> cutin("hair_m_27", 4)
        |> mes("[Prince Shammi]")
        |> mes("Ah! I see you're only interested in the latest trends.")
        |> mes("Straight from the runway is the ^3131FFRenovatio Cut^000000.")
        |> end_preview()

      5 ->
        urge_boldness(ctx)

      _ ->
        ctx
    end
  end

  defp browse_new_womens_styles(ctx) do
    {ctx, choice} =
      select(ctx, [
        "Assumptio Perm",
        "Soul Changer Cut",
        "X Tornado Cut",
        "Oratio Cut",
        "Cancel"
      ])

    case choice do
      1 ->
        ctx
        |> cutin("hair_f_24", 4)
        |> mes("[Prince Shammi]")
        |> mes("This is the ^3131FFAssumptio Perm^000000")
        |> mes("It's a shorter style perm that allows for maximum spellcasting.")
        |> end_preview()

      2 ->
        ctx
        |> cutin("hair_f_25", 4)
        |> mes("[Prince Shammi]")
        |> mes("You must be a man killer no?")
        |> mes("The ^3131FFSoul Changer Cut^000000")
        |> mes("will make any man open his wall... er heart to you!")
        |> end_preview()

      3 ->
        ctx
        |> cutin("hair_f_26", 4)
        |> mes("[Prince Shammi]")
        |> mes("This is a bit of a trendy style")
        |> mes("^3131FFX Tornado Cut^000000")
        |> mes("It's for adventurous people who like change.")
        |> end_preview()

      4 ->
        ctx
        |> cutin("hair_f_27", 4)
        |> mes("[Prince Shammi]")
        |> mes("Ah! I see you're only interested in the latest trends.")
        |> mes("Straight from the runway is the ^3131FFOratio Cut^000000.")
        |> mes("You'll be the envy of all of your friends with this hairstyle.")
        |> end_preview()

      5 ->
        urge_boldness(ctx)

      _ ->
        ctx
    end
  end

  defp end_preview(ctx), do: ctx |> close2() |> cutin("", 255)

  defp urge_boldness(ctx) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("No? You didn't want")
    |> mes("to take a look? Please,")
    |> mes("you're an adventurer, I know")
    |> mes("you can be more daring than")
    |> mes("that! Be fashionably adventurous, you fashionable adventurer~")
    |> emotion(:throb)
    |> close()
  end

  defp consider_customer(ctx) do
    cond do
      base_level(ctx) < 60 -> refuse_immature_client(ctx)
      not meets_requirements?(ctx) -> list_requirements(ctx)
      true -> ask_style(ctx)
    end
  end

  defp meets_requirements?(ctx) do
    Enum.all?(@materials, fn {item, amount} -> count_item(ctx, item) >= amount end) and
      zeny(ctx) >= @fee
  end

  defp refuse_immature_client(ctx) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("Oh, I'm so sorry, but")
    |> mes("I can only perform my")
    |> mes("services for clients that have")
    |> mes("matured enough to find their")
    |> mes("true inner beauty. But please")
    |> mes("come back once you do, okay?")
    |> close()
  end

  defp list_requirements(ctx) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("If you've already decided")
    |> mes("what hairstyle you'd like,")
    |> mes("please have my service charge")
    |> mes("ready, as well as the materials")
    |> mes("I will need in performing this")
    |> mes("service, okay? Please bring...")
    |> next()
    |> mes("[Prince Shammi]")
    |> mes("^3355FF3 Counteragent^000000,")
    |> mes("^3355FF3 Mixture^000000,")
    |> mes("^3355FF100 Daenggie^000000,")
    |> mes("^3355FF100 Short Daenggie^000000...")
    |> next()
    |> mes("[Prince Shammi]")
    |> mes("^3355FF100 Black Hair^000000,")
    |> mes("^3355FF100 Golden Hair^000000,")
    |> mes("^3355FF100 Glossy Hair^000000")
    |> mes("and ^3355FF99,800 zeny^000000.")
    |> mes("Once you do that, I'll make")
    |> mes("a miracle out of your hair!")
    |> close()
  end

  defp ask_style(ctx) do
    {ctx, style} =
      ctx
      |> mes("[Prince Shammi]")
      |> mes("Alright, please choose")
      |> mes("which hairstyle you wish")
      |> mes("to have from numbers 20 to 25.")
      |> mes("Here's a list of the style names just in case you need them~")
      |> next()
      |> mes("[Prince Shammi]")
      |> list_styles()
      |> next()
      |> input(:int)

    cond do
      style == 0 ->
        ctx
        |> mes("[Prince Shammi]")
        |> mes("Oh...?")
        |> mes("You decided to cancel?")
        |> mes("Well, you know what's")
        |> mes("best for you, I suppose.")
        |> mes("Still, I'm so disappointed~")
        |> close()

      style not in 20..27 ->
        ctx
        |> mes("[Prince Shammi]")
        |> mes("Dearie, please enter")
        |> mes("a number from ''20'' to")
        |> mes("''25,'' alright? Then I can")
        |> mes("get right to work at making")
        |> mes("you soooooooo beautiful!")
        |> close()

      getlook(ctx, 1) == style ->
        ctx
        |> mes("[Prince Shammi]")
        |> mes("Oh dear me, you're not")
        |> mes("going to waste money for")
        |> mes("the same hairstyle that you")
        |> mes("have now, are you? You can")
        |> mes("have someone else change")
        |> mes("your hair color, you know.")
        |> close()

      true ->
        confirm_style(ctx, style)
    end
  end

  defp list_styles(ctx) do
    if sex(ctx) == 1 do
      ctx
      |> mes("No. 20: Petite Style")
      |> mes("No. 21: Executioner Style")
      |> mes("No. 22: Prince Style")
      |> mes("No. 23: Deviace Style")
      |> mes("No. 24: Emergency Heal Perm")
      |> mes("No. 25: Aura Blade Cut")
      |> mes("No. 26: Power Swing and")
      |> mes("No. 27: Renovatio Cut.")
    else
      ctx
      |> mes("No. 20: Spring Rabbit Style")
      |> mes("No. 21: Harpy Style")
      |> mes("No. 22: Medusa Style")
      |> mes("No. 23: Isis Style")
      |> mes("No. 24: Assumptio Perm")
      |> mes("No. 25: Soul Changer Cut")
      |> mes("No. 26: X Tornado Cut and")
      |> mes("No. 27: Oratio Cut.")
    end
  end

  defp confirm_style(ctx, style) do
    gender = if sex(ctx) == 1, do: "m", else: "f"

    {ctx, choice} =
      ctx
      |> cutin("hair_#{gender}_#{style}.BMP", 4)
      |> mes("[Prince Shammi]")
      |> mes("Oooh! Now, is this the")
      |> mes("hairstyle that you wanted?")
      |> mes("This is No. #{style}, by the way.")
      |> next()
      |> select(["Yes.", "No."])

    case choice do
      1 -> choose_color(ctx, style)
      2 -> suggest_checking_again(ctx)
      _ -> ctx
    end
  end

  defp suggest_checking_again(ctx) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("Oh, did you forget which")
    |> mes("hairstyle goes with which")
    |> mes("number? By all means, please")
    |> mes("check again! Find the one that")
    |> mes("is perfect just for you, okay?")
    |> close()
    |> cutin("", 255)
  end

  # Only undyed hair gets a color; dyed hair goes back to palette 0.
  defp choose_color(ctx, style) do
    if getlook(ctx, 6) == 0,
      do: offer_free_dye(ctx, style),
      else: change_hair(ctx, style, 0)
  end

  defp offer_free_dye(ctx, style) do
    {ctx, choice} =
      ctx
      |> mes("[Prince Shammi]")
      |> mes("Oh, Sweet Christmas,")
      |> mes("I almost forgot! Would")
      |> mes("you like me to dye your")
      |> mes("hair, free of charge? It's")
      |> mes("a part of my service, so")
      |> mes("please choose a color~")
      |> next()
      |> select(["Red", "Yellow", "Purple", "Orange", "Green", "Blue", "White", "Dark Brown"])

    case choice do
      1 -> change_hair(ctx, style, 8)
      color when color in 2..8 -> change_hair(ctx, style, color - 1)
      _ -> ctx
    end
  end

  defp change_hair(ctx, style, palette) do
    ctx
    |> mes("[Prince Shammi]")
    |> mes("Okay, let's get")
    |> mes("started, shall we?")
    |> mes("Keep your head still,")
    |> mes("now. Yes, that's good...")
    |> next()
    |> mes("^3355FF*Snip snip*")
    |> mes("*Rustle rustle*")
    |> mes("*Clip clip clip clip*")
    |> mes("*Bzzzzzzzzzzzzzzzzzzzz*^000000")
    |> next()
    |> pay_zeny(@fee)
    |> take_materials()
    |> setlook(1, style)
    |> setlook(6, palette)
    |> mes("[Prince Shammi]")
    |> mes("Well, we're all finished!")
    |> mes("And my, oh my, you look even")
    |> mes("more fabulous that I thought")
    |> mes("you would! Oh, I can't believe")
    |> praise_new_look()
    |> emotion(:chup)
    |> next()
    |> mes("[Prince Shammi]")
    |> mes("You love your new")
    |> mes("hair, don't you? Feel")
    |> mes("free to come back anytime.")
    |> mes("I'll make you the best looking")
    |> mes("person in the entire world!")
    |> emotion(:best)
    |> close()
    |> cutin("", 255)
  end

  defp take_materials(ctx) do
    Enum.reduce(@materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end

  defp praise_new_look(ctx) do
    if sex(ctx) == 1 do
      ctx
      |> mes("how tough and elegant you are~")
      |> mes("So ruggedly manly and handsome!")
    else
      ctx
      |> mes("how graceful and elegant you")
      |> mes("look! Absolutely gorgeous!")
    end
  end
end
