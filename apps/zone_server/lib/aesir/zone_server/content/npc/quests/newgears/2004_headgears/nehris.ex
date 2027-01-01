defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Nehris do
  @moduledoc """
  Nehris of the Monster Museum makes accessories modelled on those worn by monsters.

  ## Behavior

  - Makes a Decorative Golden Bell from a Golden Bell, an Emperium, 3 Gold and 20,000 zeny.
  - Makes a Crown of Ancient Queen from a Queen's Hair Ornament, an Emperium, 3 Gold and
    20,000 zeny.
  - Makes a Crown of Mistress from a Coronet, an Emperium, 3 Gold and 40,000 zeny, after warning
    that the Coronet loses its upgrades.
  - Lists the materials when something is missing.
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
        map: "yuno_in03",
        x: 20,
        y: 18,
        dir: 6,
        sprite: 726,
        name: "Nehris",
        scope: :shared,
        unique_name: "Nehris#1"
      }
    ]

  @golden_bell_materials [{10016, 1}, {714, 1}, {969, 3}]
  @queen_crown_materials [{10006, 1}, {714, 1}, {969, 3}]
  @mistress_crown_materials [{2249, 1}, {714, 1}, {969, 3}]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    if checkweight(ctx, [{1201, 1}]) == 0, do: overweight(ctx), else: present_accessories(ctx)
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

  defp present_accessories(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nehris]")
      |> mes("The Monster Museum has prepared a special event for your support~!")
      |> next()
      |> mes("[Nehris]")
      |> mes("Accessories typically worn by monsters are now available for adventurers to wear!")
      |> next()
      |> mes("[Nehris]")
      |> mes(
        "Of course, since we're on a trial period, we can only provide 3 monster accessories to our fans. However, according to your response, we may add more monster accessories in the future."
      )
      |> next()
      |> mes("[Nehris]")
      |> mes(
        "Simply bring the required materials, and pay a small fee, and we will provide you with the monsters accessory of your choice."
      )
      |> next()
      |> mes("[Nehris]")
      |> mes("Please choose the")
      |> mes("accessory you are")
      |> mes("interested in.")
      |> next()
      |> select(["Decorative Golden Bell", "Crown of Ancient Queen", "Crown of Mistress"])

    case choice do
      1 -> golden_bell(ctx)
      2 -> queen_crown(ctx)
      3 -> mistress_crown(ctx)
      _ -> ctx
    end
  end

  defp golden_bell(ctx) do
    ctx =
      ctx
      |> mes("[Nehris]")
      |> mes(
        "This Golden Bell is fashioned after the one worn by the 'Sohee' monster. It's a cute accessory I personally recommend for us ladies. A little oversized, but I believe you'll like it a lot."
      )
      |> next()

    if has_materials?(ctx, @golden_bell_materials, 20_000) do
      ctx
      |> accept_order()
      |> take_payment(@golden_bell_materials, 20_000)
      |> give_item(5091, 1)
      |> mes("[Nehris]")
      |> mes("Yoohoo~")
      |> mes(
        "There you go. Here's your beautiful Golden Bell. I doubt it will jingle if you shake your head, though."
      )
      |> next()
      |> mes("[Nehris]")
      |> mes("Oh, one more thing, don't confuse yourself with Sohee and commit suicide!")
      |> next()
      |> invite_back()
    else
      ctx
      |> mes("[Nehris]")
      |> mes("The required materials for the Decorative Golden Bell are...")
      |> mes("^3355FF1 Golden Bell, 1 Emperium, 3 Gold^000000 and")
      |> mes("20,000 zeny.")
      |> next()
      |> await_materials()
    end
  end

  defp queen_crown(ctx) do
    ctx =
      ctx
      |> mes("[Nehris]")
      |> mes(
        "This crown is inspired by the one worn by the 'Isis' monster. It has an elegant look fitting for ancient royalty."
      )
      |> next()

    if has_materials?(ctx, @queen_crown_materials, 20_000) do
      ctx
      |> accept_order()
      |> take_payment(@queen_crown_materials, 20_000)
      |> give_item(5080, 1)
      |> mes("[Nehris]")
      |> mes("Tah dah!")
      |> mes(
        "Here's your Crown of Ancient Queen! I don't know if you can get anyone to bow before you while wearing this, but at least you'll look elegant."
      )
      |> next()
      |> invite_back()
    else
      ctx
      |> mes("[Nehris]")
      |> mes("The required materials for the Crown of Ancient Queen are...")
      |> mes("^3355FF1 Queen's Hair Ornament, 1 Emperium, 3 Gold^000000 and")
      |> mes("20,000 zeny.")
      |> next()
      |> await_materials()
    end
  end

  defp mistress_crown(ctx) do
    ctx =
      ctx
      |> mes("[Nehris]")
      |> mes(
        "This crown is an imitation of the one worn by the 'Mistress' monster. Wearing this will give you a look of brusque authority."
      )
      |> next()

    if has_materials?(ctx, @mistress_crown_materials, 40_000) do
      confirm_mistress_crown(ctx)
    else
      ctx
      |> mes("[Nehris]")
      |> mes("The required materials for the Crown of Mistress are...")
      |> mes("^3355FF1 Coronet, 1 Emperium, 3 Gold^000000 and")
      |> mes("40,000 zeny.")
      |> next()
      |> await_materials()
    end
  end

  defp confirm_mistress_crown(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nehris]")
      |> mes("Thank you for")
      |> mes("bringing everything.")
      |> next()
      |> mes("[Nehris]")
      |> mes("^FF0000By the way, if you use an upgraded")
      |> mes("Coronet for making this item,")
      |> mes("the item you create out of the Coronet")
      |> mes("will not have its upgraded status.^000000")
      |> next()
      |> mes("[Nehris]")
      |> mes(
        "^FF0000Also, please only have one Coronet in your inventory to make the Crown of Mistress. We are not responsible for any loss."
      )
      |> next()
      |> mes("[Nehris]")
      |> mes("Are you sure you want to create the Crown of Mistress?")
      |> next()
      |> select(["Yes", "Wait a minute...!"])

    if choice == 1 do
      make_mistress_crown(ctx)
    else
      ctx
      |> mes("[Nehris]")
      |> mes("No problem, just be sure to understand our precautions well, okay?")
      |> close()
    end
  end

  defp make_mistress_crown(ctx) do
    ctx
    |> mes("[Nehris]")
    |> mes("Please wait one moment.")
    |> next()
    |> forge()
    |> take_payment(@mistress_crown_materials, 40_000)
    |> give_item(5081, 1)
    |> mes("[Nehris]")
    |> mes("Yay! You've got a great looking crown!")
    |> next()
    |> mes("[Nehris]")
    |> mes(
      "I don't know if everyone will obey your commands while wearing this, but at least you can feel beautifully regal."
    )
    |> next()
    |> mes("[Nehris]")
    |> mes(
      "Why don't you go take a picture with Mistress? That would be funny to see if she wasn't too busy trying to maul you."
    )
    |> next()
    |> mes("[Nehris]")
    |> mes(
      "If you'd like me to make you another one, please come again. Thank you for visiting the Monster Museum."
    )
    |> close()
  end

  defp has_materials?(ctx, materials, price) do
    Enum.all?(materials, fn {id, amount} -> count_item(ctx, id) >= amount end) and
      zeny(ctx) >= price
  end

  defp take_payment(ctx, materials, price) do
    materials
    |> Enum.reduce(ctx, fn {id, amount}, ctx -> delitem(ctx, id, amount) end)
    |> pay_zeny(price)
  end

  defp accept_order(ctx) do
    ctx
    |> mes("[Nehris]")
    |> mes("Thank you for")
    |> mes("bringing everything.")
    |> mes("Please wait one moment.")
    |> next()
    |> forge()
  end

  defp forge(ctx) do
    ctx
    |> mes("^3355FF* Clang Clang! Scrape Scrape! Jingle Jingle! *^000000")
    |> next()
  end

  defp invite_back(ctx) do
    ctx
    |> mes("[Nehris]")
    |> mes(
      "If you'd like me to make another one, please come again. Thank you for visiting the Monster Museum."
    )
    |> close()
  end

  defp await_materials(ctx) do
    ctx
    |> mes("[Nehris]")
    |> mes("Just come ask me")
    |> mes("when you're ready.")
    |> mes("Thank you.")
    |> close()
  end
end
