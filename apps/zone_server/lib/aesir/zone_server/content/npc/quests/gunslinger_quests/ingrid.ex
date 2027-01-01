defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.Ingrid do
  @moduledoc """
  Ingrid, the Gunslinger Guild's new weapons creator, who builds the Inferno she designed.

  ## Behavior

  - Turns anyone who is not a Gunslinger away.
  - Tells her story, then takes the order and tracks it in `gun_inf` (1: first Inferno
    ordered, 2: first Inferno delivered).
  - Trades 100 Used Iron Plates, 10 Oridecon, 50 Rusty Screws, 100 Burning Hearts and
    200,000 Zeny for an Inferno. After the first one she asks before building another.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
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
    spawn: [%{map: "que_ng", x: 187, y: 163, dir: 3, sprite: 744, name: "Ingrid", scope: :shared}]

  alias Aesir.ZoneServer.Script.Rathena

  @oridecon 984
  @burning_heart 7097
  @rusty_screw 7317
  @used_iron_plate 7319
  @inferno 13_162

  @fee 200_000
  @materials [
    {@used_iron_plate, 100},
    {@oridecon, 10},
    {@rusty_screw, 50},
    {@burning_heart, 100}
  ]

  @impl true
  def on_talk(ctx) do
    if gunslinger?(ctx) do
      quest_progress(ctx, get_char_var(ctx, :gun_inf, 0))
    else
      turn_away(ctx)
    end
  end

  defp turn_away(ctx) do
    ctx
    |> mes("[Ingrid]")
    |> mes("How are you!")
    |> mes("I've been appointed the new Gunslinger Weapons Creator. The name is Ingrid.")
    |> next()
    |> mes("[Ingrid]")
    |> mes(
      "However, you don't seem to be a member of the Gunslinger Guild, so I can't help you with anything. Sorry."
    )
    |> close()
  end

  defp quest_progress(ctx, 0) do
    {ctx, choice} =
      ctx
      |> tell_story()
      |> select(["I'll think about it.", "Yes, please."])

    case choice do
      1 ->
        postpone(ctx)

      2 ->
        ctx
        |> mes("[Ingrid]")
        |> mes("I understand.")
        |> mes("Here are the materials again.")
        |> next()
        |> mes("[Inferno]")
        |> mes("To produce an Inferno,")
        |> mes(
          "I need 100 Used Iron Plates, 10 Oridecons, 50 Rusty Old Screws, 100 Burning Hearts, and 200,000 Zeny."
        )
        |> mes("You must bring me the correct number of materials.")
        |> mes("Please don't forget that.")
        |> set_char_var(:gun_inf, 1)
        |> close()

      _ ->
        ctx
    end
  end

  defp quest_progress(ctx, 2) do
    {ctx, choice} =
      ctx
      |> mes("[Ingrid]")
      |> mes("Hello~ You're back~")
      |> mes("Are you back because you need an Inferno?")
      |> next()
      |> select(["Nah, I'm back just because..", "Yes, make me an Inferno."])

    case choice do
      1 -> postpone(ctx)
      2 -> craft_inferno(ctx)
      _ -> ctx
    end
  end

  defp quest_progress(ctx, _stage), do: craft_inferno(ctx)

  defp tell_story(ctx) do
    ctx
    |> mes("[Ingrid]")
    |> mes("How are you!")
    |> mes("I've been appointed the new Gunslinger")
    |> mes("Weapons Creator. The name is Ingrid.")
    |> mes("A pleasure to serve you!")
    |> next()
    |> mes("[Ingrid]")
    |> mes("It's only been a short while")
    |> mes("since I've started working,")
    |> mes("But I'll try my best to")
    |> mes("assist you.")
    |> next()
    |> mes("[Ingrid]")
    |> mes("Ahh ... I feel so anxious.")
    |> mes("As of now, I'm doing the job of creating a weapon called the Inferno for customers.")
    |> next()
    |> mes("[Ingrid]")
    |> mes("The Inferno is the most advanced weapon made in our Guild laboratory.")
    |> next()
    |> mes("[Ingrid]")
    |> mes(
      "It features incredible power and range, and an ergonomic design so that it can be held well and significantly minimize kickback when fired."
    )
    |> mes("It's a weapon worthy of being called the ultimate weapon for any Gunslinger.")
    |> mes("huff huff...")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("You know quite a lot about it")
    |> mes(".....")
    |> next()
    |> mes("[Ingrid]")
    |> mes("Ah. Of course~")
    |> mes("I am the person who designed this weapon..")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Wooow~ That's incredible~")
    |> next()
    |> mes("[Ingrid]")
    |> mes("Ah Oops...")
    |> mes("Did I end up bragging?")
    |> mes("I'm still nothing compared to Professor Serena.")
    |> next()
    |> mes("[Ingrid]")
    |> mes(
      "Actually, I wanted to become a gunslinger too, but because of my physical shortcomings weak determination, I had to give up."
    )
    |> next()
    |> mes("[Ingrid]")
    |> mes(
      "While I was applying to become a gunslinger, I was lucky enough to have Professor Serena see my talents, and with her help, I'm where I am now helping with the manufacturing and sales of Gunslinger Weapons"
    )
    |> next()
    |> mes("[Ingrid]")
    |> mes(
      "I'm still remorseful that I wasn't able to become a Gunslinger, but at least my brother, who took the Gunslinger test with me, passed and become one."
    )
    |> next()
    |> mes("[Ingrid]")
    |> mes("I'm glad that even though I fell, my brother was able to fulfill our dream.")
    |> next()
    |> mes("[Ingrid]")
    |> mes("Haha~ Look at me telling you all these things when you didn't even ask.")
    |> mes("Sorry.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("No, it's ok.")
    |> mes("You may not have become a Gunslinger, but I think you've become a great person.")
    |> next()
    |> mes("[Ingrid]")
    |> mes("Really? Thank you~")
    |> mes("I'll try my best.")
    |> next()
    |> mes("[Ingrid]")
    |> mes("To produce an Inferno,")
    |> mes(
      "I need 100 Used Iron Plates, 10 Oridecons, 50 Old Rusty Screws, 100 Burning Hearts, and 200,000 Zeny."
    )
    |> mes("Would you like to produce it for you?")
    |> next()
  end

  defp postpone(ctx) do
    ctx
    |> mes("[Ingrid]")
    |> mes("Ah~ I see.")
    |> mes("I understand.")
    |> mes("Ok, well, think about it.")
    |> mes("Come back when you've made up your mind.")
    |> close()
  end

  defp craft_inferno(ctx) do
    cond do
      not holds?(ctx, @materials) ->
        ctx
        |> mes("[Ingrid]")
        |> mes(
          "Yeah, the required materials are 100 Used Iron Plates, 10 Oridecons, 50 Rusty Old Screws, 100 Burning Hearts, and 200,000 Zeny"
        )
        |> mes("You must bring me the correct number of materials.")
        |> mes("Please don't forget that.")
        |> close()

      zeny(ctx) < @fee ->
        ctx
        |> mes("[Ingrid]")
        |> mes("You've brought plenty of material,")
        |> mes("but did you bring enough Zeny?")
        |> mes("The price of creating an Inferno is 200,000 Zeny.")
        |> mes("Please don't forget that.")
        |> close()

      checkweight(ctx, [{@inferno, 1}]) == 0 ->
        ctx
        |> mes("[Ingrid]")
        |> mes(
          "It looks like you have too many items to carry my creation, so I can't give it to you."
        )
        |> mes("Why don't you come and see me again when you're ready to receive it?")
        |> close()

      true ->
        ctx
        |> mes("[Ingrid]")
        |> mes("I see you have the proper amount of materials and Zeny.")
        |> mes("Here is the Inferno I've created for you.")
        |> mes("Use it well.")
        |> pay_zeny(@fee)
        |> take(@materials)
        |> give_item(@inferno, 1)
        |> complete_first_order()
        |> close()
    end
  end

  defp complete_first_order(ctx) do
    if get_char_var(ctx, :gun_inf, 0) == 1, do: set_char_var(ctx, :gun_inf, 2), else: ctx
  end

  defp gunslinger?(ctx), do: Rathena.job_id(base_job(ctx)) == Rathena.job_id(:gunslinger)

  defp holds?(ctx, materials) do
    Enum.all?(materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp take(ctx, materials) do
    Enum.reduce(materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end
end
