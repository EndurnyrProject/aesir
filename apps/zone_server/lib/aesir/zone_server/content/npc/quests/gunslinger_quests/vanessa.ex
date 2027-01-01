defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.Vanessa do
  @moduledoc """
  Vanessa Louise, the martial arts fanatic stuck making guns, who builds the Destroyer.

  ## Behavior

  - Turns anyone who is not a Gunslinger away.
  - Hurts a Gunslinger with an arm-bar, offers a Destroyer as an apology and tracks the
    order in `gunst` (1: first Destroyer ordered, 2: first Destroyer delivered).
  - Trades 50 Used Iron Plates, 5 Oridecon, 70 Rusty Screws and 100,000 Zeny for a
    Destroyer.
  - After the first one, also trades 1 slotted Finger and 5 Oridecon for a Slotted Destroyer.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
    - Sinoco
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
      %{map: "que_ng", x: 185, y: 180, dir: 3, sprite: 726, name: "Vanessa", scope: :shared}
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @oridecon 984
  @slotted_finger 1812
  @rusty_screw 7317
  @used_iron_plate 7319
  @destroyer 13_160
  @slotted_destroyer 13_161

  @fee 100_000
  @destroyer_materials [{@used_iron_plate, 50}, {@oridecon, 5}, {@rusty_screw, 70}]
  @slotted_destroyer_materials [{@slotted_finger, 1}, {@oridecon, 5}]

  @impl true
  def on_talk(ctx) do
    if gunslinger?(ctx) do
      quest_progress(ctx, get_char_var(ctx, :gunst, 0))
    else
      turn_away(ctx)
    end
  end

  defp turn_away(ctx) do
    ctx
    |> mes("[Vanessa]")
    |> mes("Hah !Hah !!")
    |> mes("Ballitude! Commander Sambo!")
    |> mes("Wrestling!, Muye Tai!")
    |> mes("Pancracion!,Lucharibre!")
    |> mes("I'm going to master all the bare hand weapons in this world!!")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Hmm?!")
    |> mes("Who are you? You're inturrupting my practice!")
    |> mes("Get lost!")
    |> close()
  end

  defp quest_progress(ctx, 0) do
    {ctx, choice} =
      ctx
      |> demonstrate_arm_bar()
      |> apologize()
      |> select(["Maybe next time.", "Okay."])

    case choice do
      1 ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Mm~ Is that so~")
        |> mes("It will be an opportunity for you.")
        |> mes("You'll regret it~")
        |> mes("Then see you next time~")
        |> mes("Bye~Bye~")
        |> close()

      2 ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Mm, Okay.")
        |> mes("To make a Destroyer,")
        |> mes("You need 50 Used Iron Plates")
        |> mes("5 Oridecons, 70 Rusty Old Screws")
        |> mes("and a fee of 100,000 zeny.")
        |> mes("You must bring me these exact materials. Understood?")
        |> set_char_var(:gunst, 1)
        |> close()

      _ ->
        ctx
    end
  end

  defp quest_progress(ctx, 2) do
    {ctx, choice} =
      ctx
      |> mes("[Vanessa]")
      |> mes("Oh~ You're back.?")
      |> mes("How are you nowadays?")
      |> mes("There's a new item in the store.")
      |> mes("Go ahead and choose.")
      |> next()
      |> select(["Destroyer", "Slotted Destroyer", "Cancel"])

    case choice do
      1 ->
        offer_destroyer(ctx)

      2 ->
        offer_slotted_destroyer(ctx)

      3 ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Hmm~ Yeah~")
        |> mes("Take your time.")
        |> mes("Maybe you'd like to spar with me?")
        |> close()

      _ ->
        ctx
    end
  end

  defp quest_progress(ctx, _stage), do: craft_destroyer(ctx)

  defp demonstrate_arm_bar(ctx) do
    ctx
    |> mes("[Vanessa]")
    |> mes("Ha!Hyaa!!")
    |> mes("Vale Tudo!Commando Sambo!")
    |> mes("Wrestling!,Muay Thai!")
    |> mes("Pankration!,Mucho Libre!")
    |> mes("I will master all fighting styles")
    |> mes("in this world!!")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Mm?")
    |> mes("You are a Gunslinger, huh?")
    |> mes("Why are you disturbing")
    |> mes("my exercises and me")
    |> mes("standing beside me?")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("It's just watching exercise")
    |> mes("looks good...")
    |> mes(".............")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Oh! You like martial arts?")
    |> mes("Come here~ I'll lock")
    |> mes("you in an arm-bar~")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("N~ No thanks~")
    |> mes("it's okay~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("What's okay~")
    |> mes("Come here~!")
    |> mes("-Bam!Bam!-")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Aah~Ugh~ Don't do that~")
    |> mes("Aa..Aaaahhhh~~!!")
    |> mes("Argh~")
    |> mes("-Sound of something broken-")
    |> mes("Owww~~")
    |> mes("*Sobs*~~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Hmm...Did I do it too strong.")
    |> mes("Mm~")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("Well obviously!")
    |> mes("Idiot!Idiot!!")
    |> mes("*sobs*~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Umm~umm~")
    |> mes("Sorry~")
    |> mes("Okay, okay,")
    |> mes("Don't cry.")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("*sob*~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Okay~ okay..")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("*sob*~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Stop! Arrgh!")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("........")
    |> next()
  end

  defp apologize(ctx) do
    ctx
    |> mes("[Vanessa]")
    |> mes("Fine, okay.")
    |> mes("I'm sorry what happened")
    |> mes("I'll make a weapon for you")
    |> mes("if you gather some")
    |> mes("materials...")
    |> next()
    |> mes("[Vanessa]")
    |> mes("I'm Vanessa Louise.")
    |> mes("Originally a Martial Artist Applicant")
    |> mes("but I took a wrong turn")
    |> mes("and I'm stuck making weapons.")
    |> mes("Oh my god~oh my~ my miserable life~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Now onto the subject.")
    |> mes("The weapon I can create is")
    |> mes("called the Destroyer.")
    |> next()
    |> mes("[Vanessa]")
    |> mes("I especially named it")
    |> mes("after a technique I used in an arena")
    |> mes("Hehe~")
    |> mes("Take this~!Destroyer~")
    |> next()
    |> mes("[#{char_name(ctx, 0)}]")
    |> mes("*sob*~ Please~Stop~")
    |> next()
    |> mes("[Vanessa]")
    |> mes("Ah uh..Sorry...")
    |> mes("First Destroyer needs")
    |> mes("materials before creating it.")
    |> next()
    |> mes("[Vanessa]")
    |> mes("A considerable amount of items is needed")
    |> mes("so think carefully.")
    |> next()
    |> mes("[Vanessa]")
    |> mes("How about it? This kind of")
    |> mes("opportunity is not common.")
    |> mes("Want to make a request?")
    |> next()
  end

  defp offer_destroyer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Vanessa]")
      |> mes("Yeah, that's nice")
      |> mes("That's a normal Destroyer.")
      |> mes("It takes 50 Used Iron Plates,")
      |> mes("5 Oridecons, 70 Rusty Old Screws,")
      |> mes("and 100,000 Zeny to make it.")
      |> mes("You have to bring me the correct amount of materials.")
      |> mes("Do you want it?")
      |> next()
      |> select(["Maybe next time.", "Okay."])

    case choice do
      1 -> postpone(ctx)
      2 -> craft_destroyer(ctx)
      _ -> ctx
    end
  end

  defp offer_slotted_destroyer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Vanessa]")
      |> mes("Oh~ The Slotted Destroyer~")
      |> mes("Unlike the normal Destroyer,")
      |> mes("I want you to find me one of the rare items I'm collecting.")
      |> mes("Then I'll give it to you.")
      |> next()
      |> mes("[Vanessa]")
      |> mes("I'm looking for a Finger[2].")
      |> mes("I want 5 Oridecons too.")
      |> mes("You have to bring me the correct amount of materials.")
      |> mes("Do you still want a Slotted Destroyer?")
      |> next()
      |> select(["I'll think about it.", "OK! I do!"])

    case choice do
      1 -> postpone(ctx)
      2 -> craft_slotted_destroyer(ctx)
      _ -> ctx
    end
  end

  defp postpone(ctx) do
    ctx
    |> mes("[Vanessa]")
    |> mes("What~ C'mon")
    |> mes("What's there to think about?")
    |> mes("Ok, well, think about it")
    |> mes("and come back...")
    |> close()
  end

  defp craft_destroyer(ctx) do
    cond do
      not holds?(ctx, @destroyer_materials) ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Yeah, the required materials are 50 Used Iron Plates,")
        |> mes("5 Oridecons, 70 Rusty Old Screws, and 100,000 Zeny.")
        |> mes("Keep in mind that you have to bring the correct amount.")
        |> close()

      zeny(ctx) < @fee ->
        ctx
        |> mes("[Vanessa]")
        |> mes("You've brought plenty of material,")
        |> mes("But the fee is 100,000.")
        |> mes("Keep that in mind.")
        |> close()

      checkweight(ctx, [{@destroyer, 1}]) == 0 ->
        ctx
        |> mes("[Vanessa]")
        |> mes(
          "It looks like you wouldn't be able to carry my creation with you even if I made it."
        )
        |> mes("Go and empty your inventory a bit.")
        |> close()

      true ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Okay~ Very well~")
        |> mes("All Checked~")
        |> mes("You've got the perfect materials and Zeny~")
        |> mes("Here's the Destroyer I made ahead of time for you.")
        |> mes("Use it well.")
        |> pay_zeny(@fee)
        |> take(@destroyer_materials)
        |> give_item(@destroyer, 1)
        |> complete_first_order()
        |> invite_back()
    end
  end

  defp complete_first_order(ctx) do
    if get_char_var(ctx, :gunst, 0) == 1, do: set_char_var(ctx, :gunst, 2), else: ctx
  end

  defp craft_slotted_destroyer(ctx) do
    cond do
      not holds?(ctx, @slotted_destroyer_materials) ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Yeah, the required materials are 1 Finger[2]")
        |> mes("and 5 Oridecons.")
        |> mes("Keep in mind that the materials need to be exact.")
        |> close()

      checkweight(ctx, [{@slotted_destroyer, 1}]) == 0 ->
        ctx
        |> mes("[Vanessa]")
        |> mes("There's no space in your inventory.")
        |> mes("Even if I made you one,")
        |> mes("You wouldn't be able to carry it")
        |> mes("Come back after you've cleared out your inventory.")
        |> close()

      true ->
        ctx
        |> mes("[Vanessa]")
        |> mes("Okay~ Very well~")
        |> mes("All Checked~")
        |> mes("You've got the perfect materials and Zeny~")
        |> mes("Here's the Slotted Destroyer I made ahead of time for you.")
        |> mes("Use it well.")
        |> take(@slotted_destroyer_materials)
        |> give_item(@slotted_destroyer, 1)
        |> invite_back()
    end
  end

  defp invite_back(ctx) do
    ctx
    |> next()
    |> mes("[Vanessa]")
    |> mes("If you ever need one again later,")
    |> mes("Come and fine me anytime~")
    |> mes("Next time I'll cast a different kind of bare hand technique.")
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
