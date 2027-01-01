defmodule Aesir.ZoneServer.Content.Npc.PreRe.Merchants.HairStyle.HairDresserAlbertaIn do
  @moduledoc """
  Veronica, the hair dresser who runs the Alberta hair salon.

  ## Behavior

  - Previews any of the 19 hairstyles for the player's sex. An unavailable number leads into the
    hairstyle change instead of back to the preview.
  - Changes the hairstyle of players of base level 60 or higher for 99,800 zeny, 3
    Counteragents, 3 Mixtures and 100 each of five kinds of hair. Takes off their equipment first.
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
        map: "alberta_in",
        x: 55,
        y: 142,
        dir: 7,
        sprite: 91,
        name: "Hair Dresser",
        scope: :pre_renewal
      }
    ]

  @fee 99_800

  # Counteragent, Mixture, Daenggie, Short Daenggie, Black, Golden and Glossy Hair.
  @materials [{973, 3}, {974, 3}, {901, 100}, {1094, 100}, {1020, 100}, {1060, 100}, {7152, 100}]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Veronica]")
      |> mes("Welcome to Veronica's hair salon.")
      |> mes("How can I help you?")
      |> next()
      |> select(["See available hair styles.", "Change hair style.", "End conversation."])

    case choice do
      1 -> browse_styles(ctx)
      2 -> consider_customer(ctx)
      3 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Veronica]")
    |> mes("Everybody deserves the right to")
    |> mes("pursue beauty. I hope that you")
    |> mes("will find the right hairstyle")
    |> mes("one of these days.")
    |> close()
  end

  defp browse_styles(ctx) do
    {ctx, style} =
      ctx
      |> mes("[Veronica]")
      |> mes("We have a total of 19 styles, available from no.1 to no.19.")
      |> mes("Which one do you want to see?")
      |> mes("If you wish to cancel,")
      |> mes("please enter 0.")
      |> next()
      |> input(:int)

    case style do
      0 ->
        ctx
        |> mes("[Veronica]")
        |> mes("So, how do you like the style?")
        |> mes("Feel free to ask me about any")
        |> mes("available hairstyle. It will")
        |> mes("be my pleasure to style your")
        |> mes("hair.")
        |> close()

      style when style in 1..19 ->
        preview_style(ctx, style)

      _ ->
        ctx
        |> mes("[Veronica]")
        |> mes("Oops, I'm sorry, but that")
        |> mes("style is not available.")
        |> mes("Remember to enter a number")
        |> mes("from 1 to 19.")
        |> next()
        |> consider_customer()
    end
  end

  defp preview_style(ctx, style) do
    description = if sex(ctx) == 1, do: mens_style(style), else: womens_style(style)

    ctx
    |> show_style(style)
    |> mes("[Veronica]")
    |> then(&Enum.reduce(description, &1, fn line, ctx -> mes(ctx, line) end))
    |> close2()
    |> cutin("", 255)
  end

  defp show_style(ctx, style) do
    gender = if sex(ctx) == 1, do: "m", else: "f"
    number = String.pad_leading("#{style}", 2, "0")

    cutin(ctx, "hair_#{gender}_#{number}", 4)
  end

  defp consider_customer(ctx) do
    cond do
      base_level(ctx) < 60 -> suggest_accessory(ctx)
      not meets_requirements?(ctx) -> list_requirements(ctx)
      true -> ask_style(ctx)
    end
  end

  defp meets_requirements?(ctx) do
    Enum.all?(@materials, fn {item, amount} -> count_item(ctx, item) >= amount end) and
      zeny(ctx) >= @fee
  end

  defp suggest_accessory(ctx) do
    ctx
    |> mes("[Veronica]")
    |> mes("Oh, dear, you're looking fabulous with")
    |> mes("your current hairstyle. Why don't you")
    |> mes("try a new hair accessory rather than changing your look?")
    |> close()
  end

  defp list_requirements(ctx) do
    ctx
    |> mes("[Veronica]")
    |> mes("If you wish to change your")
    |> mes("hairstyle, you should meet some")
    |> mes("requirements. I suggest that you")
    |> mes("write down all the items that")
    |> mes("you will need.")
    |> next()
    |> mes("[Veronica]")
    |> mes("3 Counteragent,")
    |> mes("3 Mixture,")
    |> mes("100 Danggie,")
    |> mes("100 Short Danggie,")
    |> mes("100 Black Hair,")
    |> mes("100 Golden Hair,")
    |> mes("100 Glossy Hair, and lastly...")
    |> next()
    |> mes("[Veronica]")
    |> mes("You will need 99,800 zeny.")
    |> mes("Please come back when you're")
    |> mes("ready. I will make you look")
    |> mes("fabulous. Hohohohoho~")
    |> close()
  end

  defp ask_style(ctx) do
    {ctx, style} =
      ctx
      |> mes("[Veronica]")
      |> mes("Okay now, please choose the style")
      |> mes("you desire from styles no.1 to")
      |> mes("no.19.  I will do my best to")
      |> mes("make you look your very best.")
      |> next()
      |> input(:int)

    cond do
      style == 0 ->
        ctx
        |> mes("[Veronica]")
        |> mes("You have canceled your request.")
        |> close()

      style not in 1..19 ->
        ctx
        |> mes("[Veronica]")
        |> mes("I am sorry, you chose an unavailable style.")
        |> mes("Make sure you enter the correct number.")
        |> close()

      getlook(ctx, 1) == style ->
        ctx
        |> mes("[Veronica]")
        |> mes("I am sorry, but you are already")
        |> mes("wearing the style you have")
        |> mes("requested. Would you please")
        |> mes("choose a different style?")
        |> close()

      true ->
        confirm_style(ctx, style)
    end
  end

  defp confirm_style(ctx, style) do
    {ctx, choice} =
      ctx
      |> show_style(style)
      |> mes("[Veronica]")
      |> mes("You have chosen style no. (#{style}).")
      |> mes("I shall proceed with your request.")
      |> mes("Would you mind?")
      |> next()
      |> select(["No, I don't mind.", "Yes, let me choose another one."])

    case choice do
      1 -> choose_color(ctx, style)
      _ -> invite_another_choice(ctx)
    end
  end

  defp invite_another_choice(ctx) do
    ctx
    |> mes("[Veronica]")
    |> mes("Okay then, please choose one")
    |> mes("a hairstyle again. I believe")
    |> mes("you will find the look that's best for you.")
    |> close()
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
      |> mes("[Veronica]")
      |> mes("Oh, my, you haven't dyed your hair")
      |> mes("at all. You would look even more")
      |> mes("fabulous if you dyed your hair...")
      |> mes("Oh well, I will do it for free.")
      |> mes("So what kind of color would you like?")
      |> next()
      |> select([
        "Red.",
        "Yellow.",
        "Purple.",
        "Orange.",
        "Green.",
        "Blue.",
        "White.",
        "Dark Brown.",
        "Cancel."
      ])

    case choice do
      1 -> change_hair(ctx, style, 8)
      color when color in 2..8 -> change_hair(ctx, style, color - 1)
      9 -> accept_dye_refusal(ctx)
      _ -> ctx
    end
  end

  defp accept_dye_refusal(ctx) do
    ctx
    |> mes("[Veronica]")
    |> mes("Oh, I was gonna do it for free.")
    |> mes("Well, if you change your mind, please come again.")
    |> mes("The color of your hair enhances your look.")
    |> close()
  end

  defp change_hair(ctx, style, palette) do
    ctx
    |> nude()
    |> mes("[Veronica]")
    |> mes("Now, let's get started. Try to")
    |> mes("stay still, dear. If you move,")
    |> mes("it might ruin the perfect look")
    |> mes("I intend to give you. Trust me,")
    |> mes("I will make you look fabulous~")
    |> next()
    |> mes("[Veronica]")
    |> mes("- *snip snip snip snip* -")
    |> mes("- *bzzzzzzz bzzzzzzz bzzzzzzz bzzzzzzz* -")
    |> mes("- *snip snip snip snip* -")
    |> mes("- *bzzzzzzz bzzzzzzz bzzzzzzz bzzzzzzz* -")
    |> next()
    |> pay_zeny(@fee)
    |> take_materials()
    |> setlook(1, style)
    |> setlook(6, palette)
    |> cutin("", 255)
    |> mes("[Veronica]")
    |> mes("Alright, it's done~")
    |> mes("I hope you like")
    |> mes("this style no.(#{style}).")
    |> mes("Feel free to come back anytime")
    |> mes("when you want a new hairstyle. Hohohohohoho~")
    |> setlook(1, style)
    |> setlook(6, palette)
    |> close()
  end

  defp take_materials(ctx) do
    Enum.reduce(@materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end

  defp mens_style(1) do
    [
      "Oh, that's 'Play Dead' style!",
      "It's a nice, basic haircut.",
      "I notice that usually the",
      "cute, conversative types seem",
      "to prefer this style."
    ]
  end

  defp mens_style(2) do
    [
      "Oh, that's the 'Two Handed Sword",
      "Mastery' style! It's perfect for",
      "for Swordmen who might muss their",
      "hair while swinging their swords",
      "all day long."
    ]
  end

  defp mens_style(3) do
    [
      "Oh, that's 'Napalm Beat' style!",
      "It's a unique look with a hint",
      "of eccentricity that's offset",
      "with a helping of elegance."
    ]
  end

  defp mens_style(4) do
    [
      "Oh, that's the 'Double Strafe'",
      "style! The arrangement of the",
      "hair conducts ambient static",
      "electricity, naturally clearing",
      "the mind. At least, that's what",
      "I was taught in fashion school."
    ]
  end

  defp mens_style(5) do
    [
      "Oh, that's 'Angelus' style!",
      "It's for calm and devout people,",
      "as well as those bashful,",
      "mild-mannered types."
    ]
  end

  defp mens_style(6) do
    [
      "Oh, that's 'Push Cart' style!",
      "It was based on the design of a",
      "cart...at least, that's what",
      "I learned in beautician school."
    ]
  end

  defp mens_style(7) do
    [
      "Ooh, that's 'Envenom' style!",
      "It looks great on Thieves and",
      "and Assassins when they're",
      "out poisoning people and animals.",
      "It's fashion for the aggressive",
      "and eclectic~!"
    ]
  end

  defp mens_style(8) do
    [
      "Oh, that's 'Bowling Bash' style!",
      "A popular style for Knights, its",
      "manly, rugged look tends to",
      "attract all of the ladies,",
      "and looks great on men with",
      "strong chins."
    ]
  end

  defp mens_style(9) do
    [
      "Oh, that's 'Venom Dust' style!",
      "Definitely a look for rebels,",
      "the sweeping, yet decidedly",
      "luxorious locks seems to enchant",
      "girls with a fatal attraction."
    ]
  end

  defp mens_style(10) do
    [
      "Oh, that's 'Turn Undead' style!",
      "This is popular among Priests",
      "that want a serious, yet a bit",
      "of a wild, agressive look.",
      "Definitely more attractive",
      "than the 'Holy Light' mullet."
    ]
  end

  defp mens_style(11) do
    [
      "Oh, that's 'Dragonology' style!",
      "It's neat and clean cut, perfect",
      "for studious people and looks",
      "great with eyeglasses. This",
      "is a fashion well suited to",
      "intellectual types."
    ]
  end

  defp mens_style(12) do
    [
      "Oh, that's 'Mace Mastery' style!",
      "A lot of care goes into making",
      "that tussled hair say, 'I don't",
      "care how I look at all.'"
    ]
  end

  defp mens_style(13) do
    [
      "Oh, that's 'Thunder Storm' style!",
      "This hot, flamboyant hairstyle",
      "flares out wildly like thunder.",
      "...And you will too with this new look."
    ]
  end

  defp mens_style(14) do
    [
      "Oh, that's 'Encore' style!",
      "The elegant, flowing locks",
      "fit well with Bards, or men who",
      "appreciate the value of male",
      "beauty."
    ]
  end

  defp mens_style(15) do
    [
      "Oh, that's 'Grimtooth' style!",
      "Spiky and unkempt, this style",
      "is a popular counterculture",
      "street fashion. You might",
      "not want to wear your hair",
      "this way at a wedding, though."
    ]
  end

  defp mens_style(16) do
    [
      "Oh, that's 'Blitz Beat' style!",
      "A funky and lively fashion,",
      "this style was developed for a",
      "Hunter who liked really long",
      "bangs and wanted to see",
      "through them at the same time."
    ]
  end

  defp mens_style(17) do
    [
      "Oh, that's 'Find Ore' style!",
      "It's a practical, economical look",
      "that is popular among Blacksmiths.",
      "Some swear that this fashion helps",
      "them in finding ores, but where's",
      "the science in that??"
    ]
  end

  defp mens_style(18) do
    [
      "Oh, that's 'Fire Pillar' style!",
      "It's a trendy look, in which",
      "you cover one eye for that",
      "intrigue effect. The element",
      "of mystery is always in",
      "fashion, don't you think?"
    ]
  end

  defp mens_style(19) do
    [
      "Oh, that's 'Guillotine Fist'",
      "style! The smooth, slicked back",
      "pompadour shows that you're",
      "serious about your passion",
      "for brawling... or just your passion."
    ]
  end

  defp womens_style(1) do
    [
      "Oh, that's 'First Aid' style!",
      "The shoulder length tresses",
      "are straightened for those",
      "no nonsense adventurers. It",
      "seems to be the style of",
      "choice for Novices."
    ]
  end

  defp womens_style(2) do
    [
      "Oh, that's 'Bash' style!",
      "For the powerful woman that's",
      "not afraid to get a little",
      "blood on her hands, but knows",
      "how great her hair will look",
      "while wildly flailing a sword."
    ]
  end

  defp womens_style(3) do
    [
      "Oh, that's 'Frost Diver' style!",
      "The pigtails lend an innocent,",
      "demure look for those Mages",
      "and Wizards that usually scare",
      "off the boys with their spells."
    ]
  end

  defp womens_style(4) do
    [
      "Oh, that's 'Arrow Shower' style!",
      "For the Bowswoman who doesn't",
      "want fashion to interfere with",
      "her depth perception. Much more",
      "attractive than those horrid",
      "granny-style hairbuns."
    ]
  end

  defp womens_style(5) do
    [
      "Oh, that's 'Heal' style!",
      "This is in trend among",
      "Priests and Acolytes since",
      "this style is appropriate",
      "for formal situations, but",
      "is also practical in battle."
    ]
  end

  defp womens_style(6) do
    [
      "Ooh, that's 'Vending' style!",
      "It's the hairdo of money",
      "makers...and if I may say so,",
      "it's also economical."
    ]
  end

  defp womens_style(7) do
    [
      "Oh, that's 'Double Attack' style!",
      "The adorable pigtail, paired with",
      "those provacative bangs are sure",
      "to help you steal the heart of",
      "some cute guy."
    ]
  end

  defp womens_style(8) do
    [
      "Oh, that's 'Gloria' style!",
      "It's very elegant and looks",
      "great on holy Priests. This",
      "style is most attractive to",
      "ladies who aren't that used",
      "to fighting with their hands."
    ]
  end

  defp womens_style(9) do
    [
      "Oh, that's 'SP Recovery' style!",
      "To add more body to the special",
      "style of these bangs, I use a",
      "special conditioner that makes",
      "you feel like you're regaining SP",
      "...Although, it acutally doesn't."
    ]
  end

  defp womens_style(10) do
    [
      "Oh, that's 'Prepare Potion' style!",
      "The flared out tresses are chosen",
      "by beginning Alchemists, since",
      "early, explosive experiments would",
      "make their hair to stick out anyway."
    ]
  end

  defp womens_style(11) do
    [
      "Oh, that's 'Grand Cross' style!",
      "It's in style among those pious",
      "Crusaders that need hair that",
      "won't muss during fighting, yet",
      "is respectable enough to attend",
      "religious services."
    ]
  end

  defp womens_style(12) do
    [
      "Oh, that's 'Intimidate' style!",
      "The Rogue women seem to like",
      "this style...although I imagine",
      "that more of them would prefer",
      "something wilder to match those",
      "stockings..."
    ]
  end

  defp womens_style(13) do
    [
      "Oh, that's 'Spiritual Sphere",
      "Absorption' style! There's a",
      "charismatic quality to this",
      "fashion: it's tough, slightly",
      "tomboyish, but not so much",
      "that it can't be cute."
    ]
  end

  defp womens_style(14) do
    [
      "Oh, that's 'Gypsy's Kiss' style!",
      "Dancers seem to like this style,",
      "although personally, I think",
      "this fashion fits very well",
      "with glasses."
    ]
  end

  defp womens_style(15) do
    [
      "Oh, that's 'Counter Attack' style!",
      "This is an intimidating look for",
      "girls that want to say 'You hit",
      "me, I'll hit you back!' It really",
      "emphasizes strong looking",
      "foreheads and cheekbones."
    ]
  end

  defp womens_style(16) do
    [
      "Oh, that's 'Anke Snare' style!",
      "The style style is specially",
      "made for Hunters that don't like",
      "to get their hair tangled...",
      "After all, what kind of Hunter",
      "lets their hair get trapped?"
    ]
  end

  defp womens_style(17) do
    [
      "Oh, that's 'Hammer Fall' style!",
      "For the woman that doesn't want",
      "her hair to get in the way when",
      "she's savagely swinging heavy",
      "objects. Of course, this is a",
      "Blacksmith favorite."
    ]
  end

  defp womens_style(18) do
    [
      "Oh, that's 'Jupitel Thunder'",
      "style! A look that strikes",
      "like lightening, without",
      "any of that annoying static",
      "cling or muss. This fashion",
      "looks great with Mage Hats."
    ]
  end

  defp womens_style(19) do
    [
      "Oh, that's 'Whirlwind' style!",
      "A favorite among the studious",
      "Sages, the hair is tied back",
      "in a stylish braid so that",
      "it doesn't fly around after",
      "casting those windy spells."
    ]
  end
end
