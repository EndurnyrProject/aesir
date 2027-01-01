defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.Garrison do
  @moduledoc """
  Garrison, the master gunsmith who crafts the gun named after him and adds a slot to it.

  ## Behavior

  - Turns anyone who is not a Gunslinger away.
  - Crafts a Garrison for 1 Oridecon, 3 Elunium, 50 Steel, 50 Coal, 20 Rusty Screws
    and 30,000 Zeny. Below base level 55 this is all he offers.
  - Asks a Gunslinger who carries a Garrison to help with defective Six Shooters and
    tracks the errand in `gun_gs` (1: gather the parts, 2: deliver them to Ravey,
    3: report the ambush, 4: come back with a Garrison, 5: slotting unlocked).
  - Slots the first Garrison as the errand's reward, then slots more of them for 10 Steel,
    10 Emveretarcon, 10 Rusty Screws, 1 Elunium, 30 Coal and the Garrison itself.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
    - Lazarus^
    - SinSloth
    - Lupus
    - Samuray22
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script quests/gunslinger_quests.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "que_ng", x: 182, y: 85, dir: 3, sprite: 109, name: "Garrison", scope: :shared}
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @oridecon 984
  @elunium 985
  @steel 999
  @coal 1003
  @emveretarcon 1011
  @rusty_screw 7317
  @garrison 13_104
  @slotted_garrison 13_105

  @fee 30_000
  @garrison_materials [
    {@oridecon, 1},
    {@elunium, 3},
    {@steel, 50},
    {@coal, 50},
    {@rusty_screw, 20}
  ]
  @slot_materials [
    {@steel, 10},
    {@emveretarcon, 10},
    {@rusty_screw, 10},
    {@elunium, 1},
    {@coal, 30}
  ]

  @order_menu ["Maybe later.", "Yes, make it for me immediately.", "Cancel"]

  @impl true
  def on_talk(ctx) do
    cond do
      not gunslinger?(ctx) ->
        turn_away(ctx)

      base_level(ctx) < 55 ->
        ctx
        |> introduce("Why don't you commission a Garrison from me?")
        |> offer_garrison()

      true ->
        quest_progress(ctx, get_char_var(ctx, :gun_gs, 0))
    end
  end

  defp turn_away(ctx) do
    ctx
    |> mes("[Garrison]")
    |> mes("You're not a gunslinger.")
    |> mes("You're distracting me from my work. Go on.")
    |> close()
  end

  defp introduce(ctx, invitation) do
    ctx
    |> mes("[Garrison]")
    |> mes("My name is Garrison. I'm a master in crafting guns.")
    |> mes(
      "The gun I make is also called the Garrison. I named it that because I think the Garrison is as cool and perfect as myself."
    )
    |> next()
    |> mes("[Garrison]")
    |> mes(invitation)
    |> next()
  end

  defp quest_progress(ctx, 0) do
    if count_item(ctx, @garrison) < 1 do
      ctx
      |> introduce("Are you here to commission a Garrison from me?")
      |> offer_garrison()
    else
      greet_owner(ctx)
    end
  end

  defp quest_progress(ctx, 1) do
    if holds?(ctx, @slot_materials), do: hand_over_parts(ctx), else: list_parts(ctx)
  end

  defp quest_progress(ctx, 2), do: ctx |> describe_delivery() |> close()
  defp quest_progress(ctx, 3), do: report_ambush(ctx)

  defp quest_progress(ctx, 4) do
    if count_item(ctx, @garrison) < 1 do
      ctx
      |> mes("[Garrison]")
      |> mes("Go and get your Garrison and then get back to me.")
      |> close()
    else
      ctx
      |> mes("[Garrison]")
      |> mes("Ah, there it is.")
      |> mes("Here is your modified")
      |> mes("Garrison.")
      |> mes("Do use it well.")
      |> delitem(@garrison, 1)
      |> give_item(@slotted_garrison, 1)
      |> set_char_var(:gun_gs, 5)
      |> close()
    end
  end

  defp quest_progress(ctx, 5) do
    {ctx, choice} =
      ctx
      |> mes("[Garrison]")
      |> mes("Hmm~ You're back again~")
      |> mes("What's the matter?")
      |> mes("Did you come back because you need a weapon?")
      |> mes("What do you need?")
      |> next()
      |> select(["Garrison", "Slot a Garrison", "Cancel"])

    case choice do
      1 -> offer_garrison(ctx)
      2 -> offer_slot(ctx)
      3 -> say_goodbye(ctx)
      _ -> ctx
    end
  end

  defp quest_progress(ctx, _stage), do: offer_garrison(ctx)

  defp greet_owner(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Garrison]")
      |> mes("Hmm~ What's going on?")
      |> mes("Are you here because you need a weapon?")
      |> next()
      |> select(["I need a Garrison.", "Not really.", "Cancel"])

    case choice do
      1 ->
        ctx
        |> mes("[Garrison]")
        |> mes("Oh~ Welcome")
        |> mes("Everyone needs me~!")
        |> mes("It just proves that my gun, the Garrison, is the best of the best.")
        |> mes("So, are you going to ask me to make one now?")
        |> next()
        |> offer_garrison()

      2 ->
        ask_favor(ctx)

      3 ->
        ctx
        |> mes("[Garrison]")
        |> mes("Hmm... Come and see me later.")
        |> close()

      _ ->
        ctx
    end
  end

  defp ask_favor(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Garrison]")
      |> mes("Hmm~ You look like you're wandering around without a mission.")
      |> mes("If you've got the time, will you do me a favor?")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("What is it?")
      |> next()
      |> mes("[Garrison]")
      |> mes(
        "Mmm~ Well, I had actually received a letter recently stating that there are many defective makes of a gun I created called the Six Shooter."
      )
      |> next()
      |> mes("[Garrison]")
      |> mes(
        "I'm a perfectionist, but due to my old age, my eyes are growing dark, and I think I may have sold defective Six Shooters."
      )
      |> next()
      |> mes("[Garrison]")
      |> mes(
        "So what I'm trying to say is, I'm hoping someone will find me spare parts which I can use to replace defective parts in the detective Six Shooters."
      )
      |> next()
      |> mes("[Garrison]")
      |> mes("If you help me, I'll put a slot in that Garrison you're holding right now.")
      |> mes("What do you say?")
      |> next()
      |> mes("[Garrison]")
      |> mes(
        "Just so you know, if I slot your Garrison, any current refine points or slotted cards will disappear. Decide carefully."
      )
      |> next()
      |> select(["I don't like the sound of this.", "Ok, I'll try it out."])

    case choice do
      1 ->
        ctx
        |> mes("[Garrison]")
        |> mes("Hmm, I see.")
        |> mes("I understand.")
        |> mes("I guess I'll look for a different man.")
        |> close()

      2 ->
        ctx
        |> mes("[Garrison]")
        |> mes("Oh, would you?")
        |> mes("I'm so thankful.")
        |> mes("These are the materials I need to make spare parts...")
        |> next()
        |> mes("[Garrison]")
        |> mes("10 Steel, 1 Elunium, 10 Emveretarcon, 30 Coal, and 10 Rusty Screws.")
        |> mes("I need this exact amount. Don't forget.")
        |> set_char_var(:gun_gs, 1)
        |> close()

      _ ->
        ctx
    end
  end

  defp list_parts(ctx) do
    ctx
    |> mes("[Garrison]")
    |> mes("10 Steel, 1 Elunium, 10 Emveretarcon, 30 Coal, and 10 Rusty Screws.")
    |> mes("Don't forget -- the amount has to be exact.")
    |> close()
  end

  defp hand_over_parts(ctx) do
    ctx
    |> mes("[Garrison]")
    |> mes("Oh~ You're back with what I need~")
    |> mes("I'm so grateful.")
    |> mes("Oh.. there's another favor I need to have done. Err...")
    |> next()
    |> mes("[Garrison]")
    |> mes(
      "I need to deliver the spare parts once I make them to another person, but I've got so much work to do around here."
    )
    |> next()
    |> mes("[Garrison]")
    |> mes(
      "Sorry to ask, but I was hoping you can deliver what I make out of these materials to the next person."
    )
    |> next()
    |> mes("[Garrison]")
    |> mes(
      "While you are on delivery, I will make preparations to slot your Garrison, as promised."
    )
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("-Hmm, I don't want to do it, but I'll do it anyway.-")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Ok.")
    |> next()
    |> mes("[Garrison]")
    |> mes("Oh, thanks a lot.")
    |> mes("Then deliver this to a person called Ravey. He lives in the slums of Lighthalzen.")
    |> next()
    |> describe_delivery()
    |> take(@slot_materials)
    |> set_char_var(:gun_gs, 2)
    |> close()
  end

  defp describe_delivery(ctx) do
    ctx
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("You receive the delivery goods from Garrison.")
    |> mes("Let's deliver them to a person named Ravey, who lives in the slums of Lighthalzen.")
  end

  defp report_ambush(ctx) do
    ctx =
      ctx
      |> mes("[Garrison]")
      |> mes("Oh~ How was your trip?")
      |> next()
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("Gyah~")
      |> mes("I nearly died!!!")
      |> mes("That man tried to attack me when he saw me. I barely escaped death!")
      |> next()
      |> mes("[Garrison]")
      |> mes("Ahh~ Oh no.")
      |> mes(
        "I had no idea the person who sent the letter was actually plotting to assassinate me. He was probably sent by one of our enemy guilds..."
      )
      |> next()
      |> mes("[Garrison]")
      |> mes("It looks like I've sent you unintentionally on a very dangerous mission.")
      |> next()
      |> mes("[Garrison]")
      |> mes("I'm so sorry.")
      |> mes(
        "You may also know, but there's bad guys plotting to attack the Professor and the Gunslinger Guild all over the place."
      )
      |> next()
      |> mes("[Garrison]")
      |> mes("Consider this a part of your training as an Gunslinger.")
      |> next()
      |> mes("[Garrison]")
      |> mes("I'm sorry about what happened.")
      |> mes("But, as promised, I will slot your Garrison ...")
      |> next()

    if count_item(ctx, @garrison) < 1 do
      ctx
      |> mes("[Garrison]")
      |> mes("Huh? Sigh.")
      |> mes("Did you sell off your gun while you were gone?")
      |> mes("I said I'd slot your gun, but I never said I'd slot a gun that isn't here.")
      |> mes("Go and get your Garrison and then get back to me.")
      |> set_char_var(:gun_gs, 4)
      |> close()
    else
      ctx
      |> mes("[Garrison]")
      |> mes("Let's see~")
      |> mes("*tonk* *tonk* *thump* *whump*")
      |> mes("Here is your modified")
      |> mes("Garrison.")
      |> mes("Please use it well.")
      |> delitem(@garrison, 1)
      |> give_item(@slotted_garrison, 1)
      |> set_char_var(:gun_gs, 5)
      |> close()
    end
  end

  defp offer_garrison(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Garrison]")
      |> mes("To create a Garrison, I need...")
      |> mes("50 Steel, 3 Eluniums,")
      |> mes("1 Oridecon, 50 Coal,")
      |> mes("20 Rusty Screws, and")
      |> mes("there's a fee of 30,000 Zeny.")
      |> mes("Well, do you want one?.")
      |> next()
      |> select(@order_menu)

    case choice do
      1 ->
        ctx
        |> mes("[Garrison]")
        |> mes("Hmmm~ I got worked up for nothing~")
        |> mes("Think about it. Come see me if you decide.")
        |> close()

      2 ->
        craft_garrison(ctx)

      3 ->
        say_goodbye(ctx)

      _ ->
        ctx
    end
  end

  defp craft_garrison(ctx) do
    cond do
      not holds?(ctx, @garrison_materials) ->
        ctx
        |> mes("[Garrison]")
        |> mes("You didn't bring enough materials")
        |> mes("To create a Garrison, I need...")
        |> mes("50 Steel, 3 Eluniums,")
        |> mes("1 Oridecon, 50 Coal,")
        |> mes("50 Rusty Screws,")
        |> mes("and there's a fee of 30,000 Zeny")
        |> mes("Don't forget.")
        |> close()

      zeny(ctx) < @fee ->
        ctx
        |> mes("[Garrison]")
        |> mes("You need more Zeny~!")
        |> mes("More Zeny!!")
        |> close()

      checkweight(ctx, [{@garrison, 1}]) == 0 ->
        refuse_overweight(ctx)

      true ->
        ctx
        |> mes("[Garrison]")
        |> mes("Hmm, looks like the correct amount of materials and Zeny.")
        |> mes("Here's a Garrison~")
        |> mes("If you need one again, come and see me~")
        |> take(@garrison_materials)
        |> pay_zeny(@fee)
        |> give_item(@garrison, 1)
        |> close()
    end
  end

  defp offer_slot(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Garrison]")
      |> mes("In order to slot a Garrison, I need")
      |> mes("10 Steel, 1 Elunium,")
      |> mes("10 Emveretarcon, 30 Coal,")
      |> mes("10 Rusty Screws, and")
      |> mes("1 Garrison.")
      |> mes("Well, do you want one?.")
      |> next()
      |> select(@order_menu)

    case choice do
      1 ->
        ctx
        |> mes("[Garrison]")
        |> mes("You've got me worked up for nothing~")
        |> mes("Get back to me when you've made up your mind.")
        |> close()

      2 ->
        slot_garrison(ctx)

      3 ->
        say_goodbye(ctx)

      _ ->
        ctx
    end
  end

  defp slot_garrison(ctx) do
    cond do
      not holds?(ctx, [{@garrison, 1} | @slot_materials]) ->
        ctx
        |> mes("[Garrison]")
        |> mes("You didn't bring enough materials")
        |> mes("In order to slot a Garrison, I need")
        |> mes("10 Steel, 1 Elunium,")
        |> mes("10 Emveretarcon, 30 Coal,")
        |> mes("10 Rusty Screws, and")
        |> mes("1 Garrison.")
        |> mes("Don't forget.")
        |> close()

      checkweight(ctx, [{@slotted_garrison, 1}]) == 0 ->
        refuse_overweight(ctx)

      true ->
        ctx
        |> mes("[Garrison]")
        |> mes("Hmm, looks like the correct amount of materials and Zeny.")
        |> mes("Here's a modified Garrison with a slot.")
        |> mes("If you need one again, come and see me~")
        |> take(@slot_materials)
        |> delitem(@garrison, 1)
        |> give_item(@slotted_garrison, 1)
        |> close()
    end
  end

  defp refuse_overweight(ctx) do
    ctx
    |> mes("[Garrison]")
    |> mes("There's no room in your inventory")
    |> mes("for my creation.")
    |> mes("Make some room")
    |> mes("in your inventory, and then")
    |> mes("Come and see me.")
    |> close()
  end

  defp say_goodbye(ctx) do
    ctx
    |> mes("[Garrison]")
    |> mes("I'll see you when I see you~")
    |> close()
  end

  defp gunslinger?(ctx), do: Rathena.job_id(base_job(ctx)) == Rathena.job_id(:gunslinger)

  defp holds?(ctx, materials) do
    Enum.all?(materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp take(ctx, materials) do
    Enum.reduce(materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end
end
