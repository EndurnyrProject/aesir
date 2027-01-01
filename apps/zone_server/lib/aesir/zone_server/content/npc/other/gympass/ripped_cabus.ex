defmodule Aesir.ZoneServer.Content.Npc.Other.Gympass.RippedCabus do
  @moduledoc """
  Ripped Cabus trains adventurers to carry more weight.

  ## Behavior

  - Each completed workout consumes one Gym Pass, up to ten workouts per character.
  - Returning visitors can restore their saved training level without spending a pass.

  ## Credits

  - Original from rAthena by Kisuka, L0ne_W0lf and Samuray22

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/gympass.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon",
        x: 173,
        y: 141,
        dir: 4,
        sprite: 899,
        name: "Ripped Cabus",
        scope: :shared,
        unique_name: "Ripped Cabus#GymPass"
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Ripped]")
      |> mes("Hey, there. People aren't")
      |> mes("as physically active as they")
      |> mes("used to be. Even if you fight")
      |> mes("for a living, your body might")
      |> mes("be weak and flabby in some")
      |> mes("areas. Know what I mean?")
      |> next()
      |> mes("[Ripped]")
      |> mes("Hey, train with me, and I can")
      |> mes("guarantee that you'll be able")
      |> mes("to lift and carry more of your")
      |> mes("stuff. Just gimme your")
      |> mes("^FF0000Gym Pass^000000 each time,")
      |> mes("and we'll be good to go.")
      |> next()
      |> mes("[Ripped]")
      |> mes("But don't get too excited:")
      |> mes("no matter how much training")
      |> mes("I take you through, you can")
      |> mes("overdo it. You ever hear of")
      |> mes("anyone that got too buff?")
      |> mes("That's cuz they're dead. See?")
      |> next()
      |> mes("[Ripped]")
      |> mes("I'd say that it'd be safe")
      |> mes("for you to seriously train")
      |> mes("with me and increase your")
      |> mes("item carrying capacity ^FF000010 times^000000.")
      |> mes("So... Are you ready to sweat?")
      |> next()
      |> select(["Yes", "No", "Um, my workouts wore off."])

    case choice do
      1 ->
        train(ctx, get_char_var(ctx, :gympassmemory, 0))

      2 ->
        ctx
        |> mes("[Ripped]")
        |> mes("Aw, that's too bad.")
        |> mes("Well, come back if you")
        |> mes("change your mind. Tell")
        |> mes("your friends about me:")
        |> mes("if they're flabby, I'll help")
        |> mes("get them in shape.")
        |> close()

      3 ->
        restore(ctx, get_char_var(ctx, :gympassmemory, 0))

      _ ->
        ctx
    end
  end

  defp train(ctx, level) when level >= 10 do
    ctx
    |> mes("[Ripped]")
    |> mes("Dude, I don't think we can")
    |> mes("build up your item carrying")
    |> mes("muscles anymore than that.")
    |> mes("It's too dangerous for your")
    |> mes("body if we even tried! C'mon,")
    |> mes("I told you about the limits.")
    |> close()
  end

  defp train(ctx, level) do
    if count_item(ctx, 7776) > 0 do
      new_level = level + 1

      ctx
      |> mes("[Ripped]")
      |> mes("Oh, awesome, I see you")
      |> mes("brought your Gym Pass.")
      |> mes("Alright, just do what I do,")
      |> mes("and try to feel the burn.")
      |> mes("Ready? Let's do this.")
      |> workout()
      |> mes("[Ripped]")
      |> mes("There, you should be able")
      |> mes("to carry more stuff with you.")
      |> mes("Let's see, we can increase")
      |> mes("your item carrying capacity")
      |> mes("^FF00000#{10 - new_level}^000000 more times if we continue")
      |> mes("training together like this.")
      |> delitem(7776, 1)
      |> set_char_var(:gympassmemory, new_level)
      |> skill(681, new_level, :permanent_grant)
      |> close()
    else
      ctx
      |> mes("[Ripped]")
      |> mes("Dude, what'd I tell you?")
      |> mes("You gotta bring me your")
      |> mes("^FF0000Gym Pass^000000 if you wanna")
      |> mes("work out, and build up your")
      |> mes("item carrying muscles.")
      |> close()
    end
  end

  defp restore(ctx, level) when level > 0 do
    ctx
    |> mes("[Ripped]")
    |> mes("What happened?")
    |> mes("You let your item carrying")
    |> mes("muscles just atrophy? Lucky")
    |> mes("for you, there's such a thing")
    |> mes("as muscle memory. It's won't take")
    |> mes("as long to build 'em back up...")
    |> workout()
    |> mes("[Ripped]")
    |> mes("How about that?")
    |> mes("Your item carrying")
    |> mes("muscles grew back,")
    |> mes("just like that! Try not to")
    |> mes("wimp out again, okay?")
    |> skill(681, level, :permanent_grant)
    |> close()
  end

  defp restore(ctx, _level) do
    ctx
    |> mes("[Ripped]")
    |> mes("Uhh...")
    |> mes("We didn't work out")
    |> mes("together before.")
    |> mes("I'm sure about that.")
    |> close()
  end

  defp workout(ctx) do
    ctx
    |> next()
    |> specialeffect2(:earthspike)
    |> next()
    |> specialeffect2(:devil)
    |> next()
    |> specialeffect2(:coin)
    |> next()
    |> specialeffect2(:sightrasher)
    |> next()
  end
end
