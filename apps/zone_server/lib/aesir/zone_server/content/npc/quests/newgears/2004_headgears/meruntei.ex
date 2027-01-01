defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Meruntei do
  @moduledoc """
  Meruntei of the Comodo Indians makes Indian Headbands to spread his tribe's spirit.

  ## Behavior

  - Explains the recipe until the player carries an Indian Fillet, a Striped Hairband, 10 PecoPeco
    Feathers and 10,000 zeny.
  - Trades the materials and zeny for an Indian Headband.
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
        map: "comodo",
        x: 237,
        y: 217,
        dir: 5,
        sprite: 732,
        name: "Meruntei",
        scope: :shared,
        unique_name: "Meruntei#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      has_materials?(ctx) -> make_headband(ctx)
      true -> explain_headband(ctx)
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
    count_item(ctx, 5010) >= 1 and count_item(ctx, 5049) >= 1 and count_item(ctx, 7101) >= 10 and
      zeny(ctx) >= 10_000
  end

  defp make_headband(ctx) do
    ctx
    |> mes("[Meruntei]")
    |> mes(
      "Oh! You brought all of them! Now I shall make you an Indian Headband of your very own."
    )
    |> next()
    |> mes("[Meruntei]")
    |> mes(
      "Take this! The items you have brought will be very useful for continuing my work in spreading headbands around Midgard."
    )
    |> delitem(5010, 1)
    |> delitem(5049, 1)
    |> delitem(7101, 10)
    |> pay_zeny(10000)
    |> give_item(5071, 1)
    |> next()
    |> mes("[Meruntei]")
    |> mes("iiiyiyiyiyiyiyiiiiii~~!")
    |> close()
  end

  defp explain_headband(ctx) do
    ctx
    |> mes("[Meruntei]")
    |> mes("iiiyiyiyiyiyiyiiiiii~~!")
    |> mes(" ")
    |> mes("Indian spirit, forever~!")
    |> mes("On behalf of the Comodo Indians, I give reverence to all Indian Tribes!")
    |> next()
    |> mes("[Meruntei]")
    |> mes(
      "Would you like to have an Indian Headband? You wouldn't become an official member of my tribe, but wearing it would show your respect if you happen to encounter tribal Indians in your adventures."
    )
    |> next()
    |> mes("[Meruntei]")
    |> mes("You could just bring...")
    |> mes("1 ^FF0000Indian Fillet^000000,")
    |> mes("1 ^FF0000Striped Hairband^000000,")
    |> mes("10 ^FF0000PecoPeco Feather^000000")
    |> mes("and ^FF000010,000 zeny!")
    |> next()
    |> mes("[Meruntei]")
    |> mes(
      "I will be using the items you've given me so I can continue my work in spreading Indian Headbands, and paying homage to the tribes of Midgard."
    )
    |> next()
    |> mes("[Meruntei]")
    |> mes(
      "^FF0000For your information, if you bring me any item that has a card inserted, or has been upgraded, the additional abilities of the item will disappear after I have used them. So please keep that in mind.^000000"
    )
    |> next()
    |> mes("[Meruntei]")
    |> mes("iiiyiyiyiyiyiyiiiiii~~!")
    |> close()
  end
end
