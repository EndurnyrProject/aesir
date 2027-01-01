defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.Nephia do
  @moduledoc """
  Nephia loves accessories and ties a Red Ribbon for anyone who brings her other ribbons.

  ## Behavior

  - Offers the ribbon with dialogue that depends on the character's sex and lists the materials
    when the player is interested.
  - Trades a Big Ribbon, a slotted Ribbon and a Silk Ribbon for a Red Ribbon.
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
        map: "prontera",
        x: 165,
        y: 232,
        dir: 3,
        sprite: 744,
        name: "Nephia",
        scope: :shared,
        unique_name: "Nephia#1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    cond do
      checkweight(ctx, [{1201, 1}]) == 0 -> overweight(ctx)
      has_ribbons?(ctx) -> tie_red_ribbon(ctx)
      true -> compliment_hair(ctx)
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

  defp has_ribbons?(ctx),
    do: count_item(ctx, 2244) > 0 and count_item(ctx, 2209) > 0 and count_item(ctx, 10007) > 0

  defp tie_red_ribbon(ctx) do
    ctx
    |> mes("[Nephia]")
    |> mes("Oh...")
    |> mes(
      "You've brought all these ribbons! I can't wait to tie you a new ribbon to put on your ^FF66CCbeautiful hair!^000000"
    )
    |> next()
    |> mes("[Nephia]")
    |> mes("...")
    |> next()
    |> mes("[Nephia]")
    |> mes("......")
    |> next()
    |> mes("[Nephia]")
    |> mes(".......*Cling*")
    |> next()
    |> mes("[Nephia]")
    |> mes("That's it~! We're done! Oh, I just know you're going to look precious wearing this.")
    |> delitem(2244, 1)
    |> delitem(2209, 1)
    |> delitem(10007, 1)
    |> give_item(5083, 1)
    |> next()
    |> mes("[Nephia]")
    |> mes(
      "Hopefully, we can get together and do each other's hair sometime! Wouldn't that be soooo much fun?"
    )
    |> close()
  end

  defp compliment_hair(ctx) do
    ctx =
      ctx
      |> mes("[Nephia]")
      |> mes("Wow~")
      |> mes(
        "Such beautiful hair! I'm sorry, it's just that I love pretty hairstyles, and accessories!"
      )
      |> next()
      |> mes("[Nephia]")
      |> mes(
        "Ooh~! You know what would make your hair so much cuter? I think if you tied it back with a big, red ribbon, you would look sooo ^FF66CCadorable^000000!"
      )
      |> next()

    if sex(ctx) == 1, do: offer_to_man(ctx), else: offer_to_woman(ctx)
  end

  defp offer_to_man(ctx) do
    {ctx, choice} = select(ctx, ["Um, lady, I'm a dude.", "^FF66CCOoh~! You're right!^000000"])

    if choice == 1 do
      ctx
      |> player_title()
      |> mes("Woman, can't you that I'm a man?")
      |> next()
      |> mes("[Nephia]")
      |> mes("Awww...")
      |> mes("But you would look so ^FF66CCpretty~!^000000")
      |> next()
      |> player_title()
      |> mes("That...")
      |> mes("Was the worst")
      |> mes("compliment anyone")
      |> mes("has ever given me.")
      |> close()
    else
      request_ribbons(
        ctx,
        "Like, oh my God! That's what I was thinking! Oh hey~! I can go ahead and tie that ribbon for you if you want!",
        "Ooh! Bring..."
      )
    end
  end

  defp offer_to_woman(ctx) do
    {ctx, choice} = select(ctx, ["No thanks.", "^FF66CCOoh~! You're right!^000000"])

    if choice == 1 do
      ctx
      |> player_title()
      |> mes("Er...")
      |> mes("No thanks.")
      |> next()
      |> mes("[Nephia]")
      |> mes("Awwww~")
      |> mes("But you're just the cutest little thing. I just know you would look so preeeetty!")
      |> close()
    else
      request_ribbons(
        ctx,
        "Like, oh my God! That's what I was thinking! Oh hey~! I can go ahead and tie a ribbon for you if you want!",
        "Ooh! To do that I need"
      )
    end
  end

  defp request_ribbons(ctx, offer, request) do
    ctx
    |> player_title()
    |> mes("Oooh~!")
    |> mes("That sounds great!")
    |> next()
    |> mes("[Nephia]")
    |> mes(offer)
    |> next()
    |> mes("[Nephia]")
    |> mes(request)
    |> mes("1 ^FF0000Big Ribbon^000000,")
    |> mes("1 ^FF0000slotted Ribbon^000000 and")
    |> mes("1 ^FF0000Silk Ribbon^000000!")
    |> next()
    |> mes("[Nephia]")
    |> mes("Oh, I almost forgot!")
    |> mes(
      "^FF0000If you bring me any upgraded items, or items compounded with cards, those cards and upgrades will be lost once I create the new item for you. So please don't forget that!^000000"
    )
    |> next()
    |> mes("[Nephia]")
    |> mes("Ooh, hurry hurry! I can't wait to accessorize your hair!")
    |> close()
  end

  defp player_title(ctx), do: mes(ctx, "[#{char_name(ctx, 0)}]")
end
