defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.NekoNeko do
  @moduledoc """
  Neko Neko makes Black Cat Ears for adventurers who bring her the materials.

  ## Behavior

  - Explains the recipe until the player carries a Kitty Band, Black Dyestuffs, 200 Fluff and
    10,000 zeny.
  - Trades the materials and zeny for Black Cat Ears.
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
        map: "payon",
        x: 115,
        y: 131,
        dir: 3,
        sprite: 725,
        name: "Neko Neko",
        scope: :shared,
        unique_name: "Neko Neko#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      has_materials?(ctx) -> make_cat_ears(ctx)
      true -> explain_cat_ears(ctx)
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
    count_item(ctx, 2213) >= 1 and count_item(ctx, 983) >= 1 and count_item(ctx, 914) >= 200 and
      zeny(ctx) >= 10_000
  end

  defp make_cat_ears(ctx) do
    ctx
    |> mes("[Neko Neko]")
    |> mes("Heh? You brought all the items~")
    |> mes("Okay, give me some time.")
    |> next()
    |> mes("[Neko Neko]")
    |> mes("*Squish Squish Bang Bang Bang Tap Tap Scrape Scrape*")
    |> mes("*Scratch Scratch Tap Tap Tap Tap*")
    |> next()
    |> mes("[Neko Neko]")
    |> mes("*Squish Squish Bang Bang Bang Tap Tap Scrape Scrape*")
    |> mes("*Scratch Scratch Tap Tap Tap Tap*")
    |> next()
    |> mes("[Neko Neko]")
    |> mes("Phew! There you go.")
    |> mes("Now you can wear")
    |> mes("Black Cat Ears")
    |> mes("of your very own~")
    |> delitem(2213, 1)
    |> delitem(983, 1)
    |> delitem(914, 200)
    |> pay_zeny(10000)
    |> give_item(5057, 1)
    |> next()
    |> mes("[Neko Neko]")
    |> mes("Thank you for using my service~!")
    |> close()
  end

  defp explain_cat_ears(ctx) do
    ctx
    |> mes("[Neko Neko]")
    |> mes("Umm...?")
    |> mes("Excuse me?")
    |> mes("Do I know you?...")
    |> mes("Oh, I know why you")
    |> mes("want to talk to me.")
    |> mes("Heh heh~!")
    |> next()
    |> mes("[Neko Neko]")
    |> mes(
      "You want to know where I got these tiny little cute black cat ears on my head, don't you? I knew it! Hahaha~!"
    )
    |> next()
    |> mes("[Neko Neko]")
    |> mes("Well, I made these myself.")
    |> mes("If you want, I can make one for you too for a small price.")
    |> mes("Heh heh heh~")
    |> next()
    |> mes("[Neko Neko]")
    |> mes("Just bring me")
    |> mes("1 ^FF0000Kitty Band^000000,")
    |> mes("1 ^FF0000Black Dyestuffs^000000,")
    |> mes("200 ^FF0000Fluff^000000 and")
    |> mes("^FF000010,000 zeny^000000!")
    |> next()
    |> mes("[Neko Neko]")
    |> mes(
      "^FF0000Just remember, if you bring me any item that has a card inserted, or has been upgraded, the additional abilities of the item will disappear after I have used them. So please keep that in mind."
    )
    |> close()
  end
end
