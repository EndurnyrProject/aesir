defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.PrettyLindsay do
  @moduledoc """
  Pretty Lindsay, a little girl in Lutie, magically turns a Raccoon Hat into a Sea-Otter Hat.

  ## Behavior

  - Refuses to work for players who cannot carry another item or have less than 200 weight free,
    even when they have brought nothing yet.
  - Trades a Raccoon Hat and a Smokie Leaf for a Sea-Otter Hat.
  - Otherwise explains the recipe, with dialogue that depends on the character's sex.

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
        map: "xmas",
        x: 183,
        y: 267,
        dir: 3,
        sprite: 793,
        name: "Pretty Lindsay",
        scope: :shared,
        unique_name: "Pretty Lindsay#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      max_weight(ctx) - weight(ctx) < 2000 -> request_free_weight(ctx)
      count_item(ctx, 5033) > 0 and count_item(ctx, 5064) > 0 -> transform_hat(ctx)
      sex(ctx) == 1 -> offer_to_man(ctx)
      true -> offer_to_woman(ctx)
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
    |> mes("[Pretty Lindsay]")
    |> mes(
      "I know you brought everything you need for me to make you a hat, but you're carrying too much stuff. Why don't you put some of your things in Kafra Storage?"
    )
    |> close()
  end

  defp transform_hat(ctx) do
    ctx
    |> emotion(:surprise)
    |> mes("[Pretty Lindsay]")
    |> mes("Whoa~")
    |> mes("You brought everything!")
    |> mes("Okay, hold on a bit.")
    |> mes("Let me make your hat.")
    |> next()
    |> mes("[Pretty Lindsay]")
    |> mes("As my mom taught me,")
    |> mes("put this down on the ground...")
    |> mes("Okay, I am ready...")
    |> next()
    |> mes(
      "^FF0000Lindsay put the Raccoon Hat on the ground, threw the Smokie Leaf onto the hat and mumbled some words while hugging herself.^000000"
    )
    |> next()
    |> mes(
      "^FF0000Then, suddenly with a dazzling light, the Raccoon Hat turned blue and slowly transformed into a Sea-Otter Hat.^000000"
    )
    |> specialeffect(:flasher)
    |> next()
    |> mes("[Pretty Lindsay]")
    |> mes("Phew! It's done!")
    |> mes("Gosh! I think I")
    |> mes("spent all my energy.")
    |> mes("Okay, take this~")
    |> delitem(5033, 1)
    |> delitem(5064, 1)
    |> give_item(5078, 1)
    |> next()
    |> mes("[Pretty Lindsay]")
    |> mes(
      "I made this hat with all my heart, so you gotta promise me you will take care of this, okay?"
    )
    |> close()
  end

  defp offer_to_man(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Pretty Lindsay]")
      |> mes("Hello, there?")
      |> mes("Mister...?")
      |> next()
      |> emotion(:smile)
      |> mes("[Pretty Lindsay]")
      |> mes("You look like you're freezing...")
      |> mes("Um, I know! How about I make you a cute, warm and fuzzy Sea-Otter hat?")
      |> next()
      |> mes("[Pretty Lindsay]")
      |> mes(
        "It's really really cute! Also, it's the only hat I know how to make, because I love playing with Sea Otters so much!"
      )
      |> next()
      |> mes("[Pretty Lindsay]")
      |> mes(
        "I have to put together ^0000FF1 Raccoon Hat^000000 and ^0000FF1 Smokie Leaf^000000 to make a ^4D4DFFSea-Otter Hat^000000 for you, though."
      )
      |> next()
      |> select([
        "Okay, I will come back with the stuff.",
        "Um... How come you need a Raccoon Hat?"
      ])

    if choice == 1 do
      ctx
      |> emotion(:smile)
      |> mes("[Pretty Lindsay]")
      |> mes("Cool~! Come back soon as you can~!")
      |> close()
    else
      reveal_secret(ctx)
    end
  end

  defp reveal_secret(ctx) do
    ctx
    |> mes("[Pretty Lindsay]")
    |> mes(
      "Well, it's supposed to be a seeeecret, but my mommy taught me some magic to make Sea-Otter hats with Raccoon hats."
    )
    |> next()
    |> mes("[Pretty Lindsay]")
    |> mes("It's the bestest magic ever because it comes from my heart!")
    |> next()
    |> player_title()
    |> mes("That...")
    |> mes("That still doesn't explain anything!")
    |> next()
    |> player_title()
    |> mes("Alright...")
    |> mes("Yeah...")
    |> mes("I'll come back later, kid.")
    |> close()
  end

  defp offer_to_woman(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Pretty Lindsay]")
      |> mes("Hello, hello~!")
      |> mes("You're such a pretty lady!")
      |> next()
      |> emotion(:smile)
      |> mes("[Pretty Lindsay]")
      |> mes("Hey hey! Can I make you a Sea-Otter hat! It's really really really really cute!")
      |> next()
      |> mes("[Pretty Lindsay]")
      |> mes(
        "I need ^0000FF1 Raccoon Hat^000000 and ^0000FF1 Smokie Leaf^000000 so I can make a ^4D4DFFSea-Otter Hat^000000 for you."
      )
      |> next()
      |> select([
        "Okay, I will come back with the stuff.",
        "Um, why do you want to make hats so much?"
      ])

    if choice == 1 do
      ctx
      |> emotion(:smile)
      |> mes("[Pretty Lindsay]")
      |> mes("Cool~!")
      |> mes("Come back as")
      |> mes("soon as you can~!")
      |> close()
    else
      ctx
      |> mes("[Pretty Lindsay]")
      |> mes("Because...!")
      |> mes("If everyone in Lutie was wearing a fuzzy Sea-Otter cap, it would look so so cute!")
      |> next()
      |> mes("[Pretty Lindsay]")
      |> mes(
        "We could play games in the snow, and play with real Sea Otters and have them give us rides and..."
      )
      |> mes(".....")
      |> close()
    end
  end

  defp player_title(ctx), do: mes(ctx, "[#{char_name(ctx, 0)}]")
end
