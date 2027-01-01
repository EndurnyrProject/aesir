defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Nanhyang do
  @moduledoc """
  Nanhyang of the Handsome Charm Modeling School makes and takes apart Model Training Hats.

  ## Behavior

  - Trades an Apple of Archer and a Book for a Model Training Hat and the leftover Arrow.
  - Takes a Model Training Hat and an Arrow apart into the Apple of Archer and the Book. This
    offer comes first when the player carries both sets.
  - Otherwise explains the recipe to players who want to become a model.
  - Turns away players who cannot carry another item or have less than 243 weight free.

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
        map: "payon_in03",
        x: 8,
        y: 193,
        dir: 4,
        sprite: 77,
        name: "Nanhyang",
        scope: :shared,
        unique_name: "Nanhyang#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      max_weight(ctx) - weight(ctx) < 2430 -> request_free_weight(ctx)
      count_item(ctx, 5073) > 0 and count_item(ctx, 1750) > 0 -> offer_to_disassemble(ctx)
      count_item(ctx, 2285) > 0 and count_item(ctx, 1550) > 0 -> offer_to_create(ctx)
      true -> welcome(ctx)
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

  defp request_free_weight(ctx) do
    ctx
    |> mes("[Nanhyang]")
    |> mes("Hmmm...")
    |> mes(
      "You look like you're having trouble carrying all of your things. Why don't you place some of your extra items into the Kafra Storage?"
    )
    |> close()
  end

  defp offer_to_disassemble(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nanhyang]")
      |> mes("Hello, there.")
      |> mes(
        "Ah, I can tell that you already have a ^8C1717'Model Training Hat'^000000. I see that using it has corrected your posture."
      )
      |> next()
      |> mes("[Nanhyang]")
      |> mes("Oh...")
      |> mes(
        "I forgot to tell you that I can not only put together a 'Model Training Hat,' I can disassemble it into its original parts."
      )
      |> next()
      |> mes("[Nanhyang]")
      |> mes(
        "If you give me ^0000FF1 'Model Training Hat'^000000 and ^0000FF1 'Arrow'^000000, I give you ^8C17171 'Apple of Archer'^000000 and ^8C17171 'Book'^000000. So, would you like to disassemble the items?"
      )
      |> next()
      |> select(["Disassemble", "Cancel"])

    if choice == 1 do
      disassemble_hat(ctx)
    else
      ctx
      |> mes("[Nanhyang]")
      |> mes("I see.")
      |> mes("I hope you will")
      |> mes("continue to use that hat")
      |> mes("to improve your posture")
      |> mes("and glamorous poise.")
      |> close()
    end
  end

  defp disassemble_hat(ctx) do
    ctx
    |> mes("[Nanhyang]")
    |> mes("Thank you.")
    |> mes("It will not take that much time to make this hat, so please wait a moment.")
    |> next()
    |> mes("[Nanhyang]")
    |> mes(" . . . . . . . . . . . . . .")
    |> mes(" . . . . . . . . . . . . . ")
    |> mes(" . . . . . . . . . . . . . .")
    |> mes(" . . . . . . . . . . . . . ")
    |> next()
    |> mes("[Nanhyang]")
    |> delitem(5073, 1)
    |> delitem(1750, 1)
    |> give_item(2285, 1)
    |> give_item(1550, 1)
    |> mes("There you go.")
    |> next()
    |> mes("[Nanhyang]")
    |> mes("If you want to make a")
    |> mes("'Model Training Hat' again,")
    |> mes("feel free to come back.")
    |> close()
  end

  defp offer_to_create(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nanhyang]")
      |> emotion(:smile)
      |> mes("You brought the materials~")
      |> next()
      |> mes("[Nanhyang]")
      |> mes("Before I start to create the item, I'm obligated to warn you...")
      |> next()
      |> mes("[Nanhyang]")
      |> mes(
        "If the ^FF0000'Book' and 'Apple of Archer' items you have brought to make a 'Model Training Hat' was ^FF0000upgraded^000000, after I create the hat out of the book, ^FF0000these upgrades, including compounded cards, will be lost.^000000"
      )
      |> next()
      |> mes("[Hanhyang]")
      |> mes("So would you like to create the Model Training Hat right now?")
      |> next()
      |> select(["Create", "Cancel"])

    if choice == 1 do
      create_hat(ctx)
    else
      ctx
      |> mes("[Nanhyang]")
      |> emotion(:think)
      |> mes(
        "I see. You must have brought items with cards or upgrades that you didn't want to lose. Feel free to come back anytime when you are ready."
      )
      |> close()
    end
  end

  defp create_hat(ctx) do
    ctx
    |> mes("[Nanhyang]")
    |> emotion(:ok)
    |> mes("Thank you.")
    |> mes(
      "Let me create one for you right away. Please have a seat and make yourself comfortable."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes(
      "Usually we have a zeny service charge, but since you've got ^3355FFthe look^000000, I'll waive it."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes("Please wait a moment while I put this together.")
    |> next()
    |> mes(" . . . . . . . . . . . . . .")
    |> mes(" . . . . . . . . . . . . . ")
    |> mes(" . . . . . . . . . . . . . .")
    |> mes(" . . . . . . . . . . . . . ")
    |> next()
    |> mes("[Nanhyang]")
    |> emotion(:aha)
    |> mes(
      "That wasn't too difficult. I hope you wear this hat everyday to improve your posture."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes(
      "You may have trouble at first, keeping your balance and trying not to drop the apple. You may even feel incredible neck pain. But for the sake of beauty, it'll all be worth it."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes("Here it is.")
    |> mes(
      "Oh, right, this arrow from the Apple of Archer is left over, so you can go ahead and take that."
    )
    |> delitem(2285, 1)
    |> delitem(1550, 1)
    |> give_item(5073, 1)
    |> next()
    |> mes("[Nanhyang]")
    |> mes(
      "Also, I can disassemble the Model Training Hat into its original materials. So if you want the original items back, bring the Model Training Hat and the arrow I gave you."
    )
    |> give_item(1750, 1)
    |> next()
    |> mes("[Nanhyang]")
    |> mes("I hope you")
    |> mes("will have a")
    |> mes("good day.")
    |> mes("Farewell.")
    |> close()
  end

  defp welcome(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Nanhyang]")
      |> emotion(:surprise)
      |> mes("Hello~")
      |> mes("Welcome to the Handsome Charm Modeling School. May I help you?")
      |> next()
      |> select(["I want to be a model~!", "Cancel"])

    if choice == 1 do
      explain_training_hat(ctx)
    else
      ctx
      |> mes("[Nanhyang]")
      |> mes("I understand.")
      |> mes("Well, have a good day.")
      |> mes("Thank you~")
      |> close()
    end
  end

  defp explain_training_hat(ctx) do
    ctx
    |> mes("[Nanhyang]")
    |> mes("I see~")
    |> mes(
      "Although it's clear that you've got '^3355FFthe look^000000,' we can't accept any students at the moment."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes(
      "Lately, our director has been gone, and we aren't sure when he'll come back. ^333333*Sigh* I can't even remember the last time we got paid.^000000"
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes("Hmm... Wait a minute!")
    |> mes(
      "At the very least, we could train you to improve your posture so that you can walk with regal poise."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes(
      "Although we can't offer any classes at this time, I can create a special 'Model Training Hat' for you. That way, you can practice the glamourous way of walking down the catwalk on your own."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> emotion(:question)
    |> mes(
      "But since our director is gone, we can't really use our budget to give you a hat. If you want, please bring me the following items..."
    )
    |> next()
    |> mes("[Nanhyang]")
    |> mes("Please bring...")
    |> mes("^0000FF1 Apple of Archer^000000 and")
    |> mes("^0000FF1 Book^000000.")
    |> mes("Then I can fashion a 'Model Training Hat' for you right away.")
    |> close()
  end
end
