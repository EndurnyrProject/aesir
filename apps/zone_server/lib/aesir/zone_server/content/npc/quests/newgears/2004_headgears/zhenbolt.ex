defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Zhenbolt do
  @moduledoc """
  Zhenbolt, a self-proclaimed hero of justice, gives kindred spirits a Hot-blooded Headband.

  ## Behavior

  - Gives one of two speeches, depending on how the player greets him, and lists the materials.
  - Trades 300 Red Mufflers, 300 Burning Hearts, a Bandana and White Dyestuffs for the headband.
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
        map: "yuno",
        x: 300,
        y: 188,
        dir: 5,
        sprite: 753,
        name: "Zhenbolt",
        scope: :shared,
        unique_name: "Zhenbolt#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      has_materials?(ctx) -> award_headband(ctx)
      true -> introduce(ctx)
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
    count_item(ctx, 7216) >= 300 and count_item(ctx, 7097) >= 300 and count_item(ctx, 2211) >= 1 and
      count_item(ctx, 982) >= 1
  end

  defp award_headband(ctx) do
    ctx
    |> mes("[Zhenbolt]")
    |> mes("What's this?!")
    |> mes(
      "You've already brought everything I've asked! Good job, hero~! Let me get to work right away..."
    )
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("...")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("......")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("......*Cling*")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Take this...")
    |> mes(
      "It's known as the ^FF0000Hot-blooded Headband^000000, my personal symbol of fighting spirit! With this on your head, nothing can stop you!"
    )
    |> delitem(7216, 300)
    |> delitem(7097, 300)
    |> delitem(2211, 1)
    |> delitem(982, 1)
    |> give_item(5070, 1)
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Now, go!")
    |> mes("Unleash your fighting spirit upon the villains of the world!")
    |> close()
  end

  defp introduce(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Zhenbolt]")
      |> mes("I...")
      |> mes("am called ^FF0000Zhenbolt^000000!!")
      |> next()
      |> select(["THE Zhenbolt!?", "Oh my gosh, it's Zhenbolt!"])

    if choice == 1, do: recruit_skeptic(ctx), else: recruit_fan(ctx)
  end

  defp recruit_skeptic(ctx) do
    ctx
    |> mes("[Zhenbolt]")
    |> mes(
      "Yes, it is I, the man who has pummelled over a trillion foes and rising. Raging Hurricane Hero of Justice: Zhenbolt!"
    )
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("I see in your eyes that you also fight with a heart of purity, a heart of passion!")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes(
      "It is decided! If you bring me the following items, I will give you the famous symbol of battle by which villains fear Zhenbolt."
    )
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Bring me...")
    |> mes("300 ^FF0000Red Muffler^000000,")
    |> mes("300 ^FF0000Burning Heart^000000,")
    |> mes("1 ^FF0000Bandana^000000 and 1 ^FF0000White Dyestuffs^000000.")
    |> mes("That's all I need.")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Come back soon, adventurer!")
    |> mes("I expect great things of you!")
    |> close()
  end

  defp recruit_fan(ctx) do
    ctx
    |> mes("[Zhenbolt]")
    |> mes("Yes.")
    |> mes("It is I, Zhenbolt.")
    |> mes("Warrior of Might!")
    |> mes("Whirling Tempest")
    |> mes("of Raging Passion!")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes(
      "I see in your eyes that you have seen many a skirmish. To have survived this long, you must know the secret to victory..."
    )
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Pure, unbridled rage!")
    |> mes("Battles are won with vigor and passion!")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes(
      "Seeing as you understand this fundamental, I recognize you as an ally in the eternal struggle for justice! I shall bestow upon you the very symbol with which I have struck fear into evil hearts..."
    )
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Bring me")
    |> mes("300 ^FF0000Red Muffler^000000,")
    |> mes("300 ^FF0000Burning Heart^000000,")
    |> mes("1 ^FF0000Bandana^000000 and 1 ^FF0000White Dyestuffs^000000.")
    |> mes("That's all I need.")
    |> next()
    |> mes("[Zhenbolt]")
    |> mes("Bring me those items...")
    |> mes("And you too can become a fighting legend...")
    |> close()
  end
end
