defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2006Headgears.Npc do
  @moduledoc """
  A fugitive hiding in Rachel who makes a Censor Bar for fellow runaways.

  ## Behavior

  - Explains the materials: 1 Black Dyestuffs, 100 Slick Paper, 99 Sticky Mucus and 100,000 Zeny
  - Takes them from a player who carries everything and hands over the mask at once

  ## Credits

  - Original from rAthena, authors and Contributors
    - DiviniaRO members
    - reddozen
    - Lupus
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{map: "rachel", x: 91, y: 273, dir: 8, sprite: 930, name: "?", scope: :shared}]

  @impl true
  def on_talk(ctx) do
    if count_item(ctx, 983) >= 1 and count_item(ctx, 7111) >= 100 and count_item(ctx, 938) >= 99 and
         zeny(ctx) >= 100_000 do
      make_mask(ctx)
    else
      explain_materials(ctx)
    end
  end

  defp make_mask(ctx) do
    ctx
    |> mes("[?]")
    |> mes("Giggle giggle...isn't it my partner, eh?")
    |> mes("So, did you bring everything that I asked?")
    |> mes("Great, now I can make the item which will help you")
    |> mes("to cover your identity! Giggle giggle...")
    |> next()
    |> mes("- Bzzz Bzzz Click Click -")
    |> mes("- Fumble Fumble Fumble Fumble -")
    |> mes("- Bzzz Bzzz Click Click -")
    |> mes("- Fumble Fumble Fumble Fumble -")
    |> next()
    |> mes("[?]")
    |> mes("...Hey, don't look over my shoulder.")
    |> mes("I don't want to share")
    |> mes("my business secret with you, you know?")
    |> next()
    |> mes("- Bzzz Bzzz Click Click -")
    |> mes("- Fumble Fumble Fumble Fumble -")
    |> mes("- Bzzz Bzzz Click Click -")
    |> mes("- Fumble Fumble Fumble Fumble -")
    |> next()
    |> delitem(983, 1)
    |> delitem(7111, 100)
    |> delitem(938, 99)
    |> pay_zeny(100_000)
    |> give_item(5175, 1)
    |> mes("[?]")
    |> mes("Phew...it's done. Well, it was not that difficult to make, but...")
    |> mes("Giggle giggle, what is important is that")
    |> mes("now you can hide your identity. Now, take this.")
    |> mes("Hopefully, this mask will help you")
    |> mes("to avoid encountering your enemies. Ahahaha!")
    |> close()
  end

  defp explain_materials(ctx) do
    ctx
    |> mes("[?]")
    |> mes("...No way! Don't you dare to find out about me!")
    |> mes("Don't you even speak to me!")
    |> mes("Shushhh! Don't let my enemy know where I am!")
    |> next()
    |> mes("[?]")
    |> mes("Err? You are a my kind person.")
    |> mes("So, you are running away from something,")
    |> mes("and you want to hide your identity, am I right?")
    |> mes("Yeah...I guess that I am right... Giggle giggle.")
    |> next()
    |> mes("[?]")
    |> mes("Well, I should be kind to my comrade.")
    |> mes("Although I can't reveal my identity to you,")
    |> mes("I can help you to safely hide from your enemies.")
    |> next()
    |> mes("[?]")
    |> mes("Bring me ^FF00001 Black Dyestuffs^000000,")
    |> mes("^FF0000100 Slick Paper^000000, ^FF000099 Sticky Mucus^000000,")
    |> mes("and ^FF0000100,000 zeny^000000.")
    |> mes("Then I will help you, giggle giggle.")
    |> next()
    |> mes("[?]")
    |> mes("You may leave now.")
    |> mes("Somehow we can be so helpful to each other.")
    |> mes("Once you finish gathering all the material,")
    |> mes("come back without anyone knowning. Giggle giggle.")
    |> close()
  end
end
