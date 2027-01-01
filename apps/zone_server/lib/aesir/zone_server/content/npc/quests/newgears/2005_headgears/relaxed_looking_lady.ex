defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.RelaxedLookingLady do
  @moduledoc """
  Achiha, a drowsy Lighthalzen woman who sews Red Bonnets as a hobby.

  ## Behavior

  - Introduces herself and asks for 1 Green Lace, 1 Silk Ribbon, 1 Scarlet Dyestuffs, 1 Sunday Hat
    and 50,000 zeny.
  - Trades those materials for a Red Bonnet, as often as the player likes.
  - Repeats the list for players who forgot it or are missing something.

  ## Credits

  - Original from rAthena, authors and Contributors
    - MasterOfMuppets
    - ultramage
    - L0ne_W0lf
    - Xantara
    - Muad_Dib
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lighthalzen",
        x: 182,
        y: 89,
        dir: 0,
        sprite: 91,
        name: "Relaxed-Looking Lady",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    case get_char_var(ctx, :LHZBTQ, 0) do
      0 -> notice_visitor(ctx)
      1 -> discuss_pleasant_day(ctx)
      2 -> ctx |> ask_for_materials() |> handle_order()
      3 -> ctx |> offer_another_bonnet() |> handle_order()
      _ -> ctx
    end
  end

  defp notice_visitor(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Relaxed-Looking Lady]")
      |> mes("Hmmm...?")
      |> mes("What? Did you")
      |> mes("need something?")
      |> next()
      |> select(["N-Nothing.", "Um, you look so relaxed."])

    case choice do
      1 -> shrug_off_visitor(ctx)
      2 -> introduce_achiha(ctx)
      _ -> ctx
    end
  end

  defp shrug_off_visitor(ctx) do
    ctx
    |> mes("[Relaxed-Looking Lady]")
    |> mes("Huh.")
    |> mes("Alright then.")
    |> mes("Well, try not to stare")
    |> mes("at people so much.")
    |> close()
  end

  defp introduce_achiha(ctx) do
    {ctx, _choice} =
      ctx
      |> mes("[Relaxed-Looking Lady]")
      |> mes("Really? You are probably")
      |> mes("the twentieth person to")
      |> mes("tell me that today. Mmm.")
      |> mes("That's strange, isn't it?")
      |> next()
      |> select(["I guess.", "It's not strange at all."])

    name = char_name(ctx, 0)

    {ctx, choice} =
      ctx
      |> mes("[Relaxed-Looking Lady]")
      |> mes("Oh yeah.")
      |> mes("What's your name?")
      |> mes("That is, if you don't")
      |> mes("mind me asking you.")
      |> next()
      |> mes("[#{name}]")
      |> mes("My name is #{name}")
      |> mes("and I'm an adventurer~")
      |> next()
      |> mes("[Achiha]")
      |> mes("Oh, one of those?")
      |> mes("My name is Achiha, nice")
      |> mes("to meet you. I don't really")
      |> mes("do much of anything.")
      |> mes("Just sit. Relax.")
      |> set_char_var(:LHZBTQ, 1)
      |> emotion(:smile)
      |> next()
      |> mes("[Achiha]")
      |> mes("I do have a hobby,")
      |> mes("though. Once in a while,")
      |> mes("I'll sew a hat. Do you think")
      |> mes("an adventurer like you would")
      |> mes("want to have a hat I made?")
      |> next()
      |> select(["Er, I dunno.", "Sure."])

    case choice do
      1 -> laugh_about_hats(ctx)
      2 -> offer_first_bonnet(ctx)
      _ -> ctx
    end
  end

  defp laugh_about_hats(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Mm. I mean, the")
    |> mes("Red Bonnets I make")
    |> mes("might not be sturdy")
    |> mes("enough for battles.")
    |> mes("But what about those")
    |> mes("fish and cake hats?")
    |> next()
    |> mes("[Achiha]")
    |> mes("Hats...?")
    |> mes("That look like")
    |> mes("fish or cake? Mm.")
    |> mes("Haha. I just got it.")
    |> mes("That's, that's funny.")
    |> close()
  end

  defp offer_first_bonnet(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Really? Well, I can sew")
    |> mes("together a ^0000FFRed Bonnet^000000.")
    |> mes("It reminds most people")
    |> mes("of a baby's bonnet, but")
    |> mes("it does look good on")
    |> mes("most people I know.")
    |> next()
    |> mes("[Achiha]")
    |> mes("Um, did you want me")
    |> mes("to make you one? I can")
    |> mes("go ahead and do it if you")
    |> mes("bring me some materials.")
    |> mes("Since it's just for fun,")
    |> mes("I won't ask for too much.")
    |> next()
    |> mes("[Achiha]")
    |> mes("Just bring")
    |> mes("^0000FF1 Green Lace^000000,")
    |> mes("^0000FF1 Silk Ribbon^000000,")
    |> mes("^0000FF1 Scarlet Dyestuffs^000000,")
    |> mes("^0000FF1 Sunday Hat^000000 and")
    |> mes("^0000FF50,000 zeny^000000.")
    |> next()
    |> mes("[Achiha]")
    |> mes("I think I'm going")
    |> mes("to just sit and relax")
    |> mes("a little bit longer. But")
    |> mes("if you want me to make")
    |> mes("a hat for you, come back")
    |> mes("with those materials, okay?")
    |> set_char_var(:LHZBTQ, 2)
    |> close()
  end

  defp discuss_pleasant_day(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Achiha]")
      |> mes("Oh, hello.")
      |> mes("Isn't it such a nice,")
      |> mes("quiet, pleasant day?")
      |> next()
      |> select(["Indeed.", "Would you please make a hat for me?"])

    case choice do
      1 -> enjoy_pleasant_day(ctx)
      2 -> list_first_materials(ctx)
      _ -> ctx
    end
  end

  defp enjoy_pleasant_day(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Yeah. Today would")
    |> mes("be a nice day for a")
    |> mes("picnic or a long stroll.")
    |> mes("But all I want to do is")
    |> mes("just sit and relax...")
    |> close()
  end

  defp list_first_materials(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("What are you talking")
    |> mes("about? Oh, you mean the")
    |> mes("Red Bonnet? Well, I guess")
    |> mes("I can make one. But I think")
    |> mes("I need some materials first.")
    |> next()
    |> mes("[Achiha]")
    |> mes("^0000FF1 Green Lace^000000,")
    |> mes("^0000FF1 Silk Ribbon^000000,")
    |> mes("^0000FF1 Scarlet Dyestuffs^000000,")
    |> mes("^0000FF1 Sunday Hat^000000 and")
    |> mes("^0000FF50,000 zeny^000000.")
    |> mes("That's what I need.")
    |> next()
    |> mes("[Achiha]")
    |> mes("Oh, but I don't")
    |> mes("feel like making it")
    |> mes("right now. I'm soooo")
    |> mes("tired. Let me just sit,")
    |> mes("relax, even if it's just")
    |> mes("a little while longer...")
    |> set_char_var(:LHZBTQ, 2)
    |> close()
  end

  defp ask_for_materials(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Oh, good, you're here.")
    |> mes("I've been waiting for you.")
    |> mes("Did you bring everything that")
    |> mes("you need to make a ^0000FFRed Bonnet^000000?")
    |> next()
    |> select(["Yes.", "I forgot what I need."])
  end

  defp offer_another_bonnet(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Oh, I remember you.")
    |> mes("You're the adventurer")
    |> mes("who likes my Red Bonnets")
    |> mes("so much. Did you want me")
    |> mes("to make another one for you?")
    |> next()
    |> select(["Yes.", "I forgot what I need."])
  end

  defp handle_order({ctx, 1}) do
    if carrying_bonnet_materials?(ctx), do: sew_bonnet(ctx), else: notice_missing_materials(ctx)
  end

  defp handle_order({ctx, 2}), do: recall_materials(ctx)
  defp handle_order({ctx, _choice}), do: ctx

  defp carrying_bonnet_materials?(ctx) do
    count_item(ctx, 10015) > 0 and count_item(ctx, 10007) > 0 and count_item(ctx, 975) > 0 and
      count_item(ctx, 5032) > 0 and zeny(ctx) >= 50_000
  end

  defp notice_missing_materials(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Uh oh.")
    |> mes("You forgot")
    |> mes("a couple things.")
    |> mes("Would you like me")
    |> mes("to remind you what")
    |> mes("you need to bring?")
    |> next()
    |> send_for_materials()
  end

  defp recall_materials(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Oh, you really")
    |> mes("forgot? Oh dear,")
    |> mes("let me try to remember.")
    |> mes("I didn't forget too, did I?")
    |> mes("Oh next;, I remember now...")
    |> next()
    |> send_for_materials()
  end

  defp send_for_materials(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("^0000FF1 Green Lace^000000,")
    |> mes("^0000FF1 Silk Ribbon^000000,")
    |> mes("^0000FF1 Scarlet Dyestuffs^000000,")
    |> mes("^0000FF1 Sunday Hat^000000 and")
    |> mes("^0000FF50,000 zeny^000000. Come back")
    |> mes("when you're ready, okay?")
    |> close()
  end

  defp sew_bonnet(ctx) do
    ctx
    |> mes("[Achiha]")
    |> mes("Oh, you brought")
    |> mes("everything. That's")
    |> mes("good. Okay, just give")
    |> mes("it to me. Um, let's see.")
    |> next()
    |> mes("[Achiha]")
    |> mes("Well, I'm finished.")
    |> mes("^333333*Yawn*^000000 And now I'm")
    |> mes("even more tired. Here,")
    |> mes("take this Red Bonnet.")
    |> mes("I hope you like it~")
    |> mes("I think I'll relax now...")
    |> delitem(10015, 1)
    |> delitem(10007, 1)
    |> delitem(975, 1)
    |> delitem(5032, 1)
    |> pay_zeny(50_000)
    |> give_item(5109, 1)
    |> record_first_bonnet()
    |> next()
    |> mes("[Achiha]")
    |> mes("I hope you will enjoy the hat~")
    |> close()
  end

  defp record_first_bonnet(ctx) do
    if get_char_var(ctx, :LHZBTQ, 0) == 2, do: set_char_var(ctx, :LHZBTQ, 3), else: ctx
  end
end
