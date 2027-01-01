defmodule Aesir.ZoneServer.Content.Npc.Other.Books.BlacksmithGuide do
  @moduledoc """
  A beginner’s guide to blacksmithing.

  ## Behavior

  - Readers can choose between ore refining and weapon crafting instructions.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/books.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_in",
        x: 168,
        y: 68,
        dir: 4,
        sprite: 111,
        name: "Blacksmith Guide",
        scope: :shared,
        unique_name: "Blacksmith Guide#pront"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, topic} =
      ctx
      |> mes("^FF0000[Blacksmith Guide for Dummies]^000000")
      |> mes("This is a useful guide detailing")
      |> mes("the process of Ore Refining and")
      |> mes("Weapon Crafting for Blacksmith job")
      |> mes("class characters.")
      |> next()
      |> select(["Ore Refining.", "Weapon Craft", "Cancel."])

    case topic do
      1 -> refine_ore(ctx)
      2 -> craft_weapons(ctx)
      3 -> close(ctx)
      _ -> ctx
    end
  end

  defp refine_ore(ctx) do
    ctx
    |> mes("^FF0000[Ore Refining for Dummies]^000000")
    |> mes("Rough ores, like Iron Ore, and")
    |> mes("rough enchanted stones can be")
    |> mes("refined to create a higher quality")
    |> mes("metal or stone. Refining rough")
    |> mes("materials requires a ^0099FFMini Furnace^000000.")
    |> next()
    |> mes("^FF0000[Ore Refining for Dummies]^000000")
    |> mes("Several rough ores are also needed")
    |> mes("to create just one of a higher")
    |> mes("quality. When you think you have")
    |> mes("enough rough ores or stones of the")
    |> mes("same kind, double-click the Mini")
    |> mes("Furnace item in the Inventory")
    |> mes("window.")
    |> next()
    |> mes("^FF0000[Ore Refining for Dummies]^000000")
    |> mes("If you have the available materials")
    |> mes("and creation skills, a list of")
    |> mes("enchanted stones or metals that you")
    |> mes("can create will appear in a new")
    |> mes("window labeled ^0099FFItem List you can^000000")
    |> mes("^0099FFcraft^000000.")
    |> next()
    |> mes("^FF0000[Ore Refining for Dummies]^000000")
    |> mes("However, if you don't have the")
    |> mes("necessary skills or materials, you")
    |> mes("will receive a message stating '^0099FFYou^000000")
    |> mes("^0099FFcan't Create Items yet^000000'.")
    |> next()
    |> mes("^FF0000[Ore Refining for Dummies]^000000")
    |> mes("Remember that there is a")
    |> mes("possibility that the refining")
    |> mes("process may fail. Also, be aware")
    |> mes("that a Mini Furnace will be used")
    |> mes("each time you double-click it,")
    |> mes("regardless of the end result.")
    |> close()
  end

  defp craft_weapons(ctx) do
    ctx
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("To create weapons, you must first")
    |> mes("learn the appropriate smithing")
    |> mes("skills, depending on the weapon you")
    |> mes("wish to create. The following is a")
    |> mes("list of Blacksmith weapon creation")
    |> mes("skills.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("^0099FFSmith Dagger^000000")
    |> mes("^0099FFSmith Sword^000000")
    |> mes("^0099FFSmith Two-handed Sword^000000")
    |> mes("^0099FFSmith Axe^000000")
    |> mes("^0099FFSmith Mace^000000")
    |> mes("^0099FFSmith Spear^000000")
    |> mes("^0099FFSmith Knucklebrace^000000")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("Every Weapon requires ^0099FFSteel^000000 and the")
    |> mes("consumption of one ^0099FFHammer^000000.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("When you double-click on a Hammer")
    |> mes("item in the Inventory Window, a new")
    |> mes("window labeled ^0099FFItem List you can^000000")
    |> mes("^0099FFcraft^000000 will appear.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("A list of weapons that you are")
    |> mes("currently able to craft will")
    |> mes("appear. Clicking a Weapon in that")
    |> mes("list will show the items required")
    |> mes("for creation.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("In that list window, there are 3")
    |> mes("sockets into which you can insert")
    |> mes("additional items, such as Enchanted")
    |> mes("Stones or Star Crumbs, which enable")
    |> mes("you to enhance the smithed weapon.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("Afterwards, cick the 'OK' button")
    |> mes("to confirm that you want to create")
    |> mes("the selected item. The materials")
    |> mes("required to create the weapon will")
    |> mes("be automatically consumed from your")
    |> mes("inventory.")
    |> next()
    |> mes("^FF0000[Weapon Craft for Dummies]^000000")
    |> mes("The chance of smithing success will")
    |> mes("depend on your character stats and")
    |> mes("skills, and other factors. If the")
    |> mes("smithing fails, any items used to")
    |> mes("create the new weapon will still be")
    |> mes("consumed. Good luck!")
    |> close()
  end
end
