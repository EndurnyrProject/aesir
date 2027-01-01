defmodule Aesir.ZoneServer.Content.Npc.Quests.GunslingerQuests.LabDirector do
  @moduledoc """
  Lab Director, the coordinator of Einbroch Weapon Development, who supplies the Gatlings.

  ## Behavior

  - Offers the Drifter to Gunslingers from base level 55 and the Butcher above base level 67,
    tracking the order in `gun_na`.
  - Butcher (1: bring 1,000 Orc Claws and 1,000 Skel-Bones, 2: pay 100,000 Zeny): hands the
    gun over once the fee is paid. The order can be given up at stage 1.
  - Drifter (10: bring 70 Steel, 5 Elunium, 3 Oridecon, 70 Coal, 50 Rusty Screws and 50,000
    Zeny, 11: collect the gun): the order can be cancelled at stage 10.
  - Helps repair the Butcher F. Harrison broke (101: ask for the Special Metal Rod,
    102: trade 30 Elemental Spheres of one kind for it, 103 and 104: return to F. Harrison).

  ## Credits

  - Original from rAthena, authors and Contributors
    - Playtester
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
      %{map: "que_ng", x: 149, y: 178, dir: 4, sprite: 744, name: "Lab Director", scope: :shared}
    ]

  alias Aesir.ZoneServer.Script.Rathena

  @skel_bone 932
  @oridecon 984
  @elunium 985
  @steel 999
  @coal 1003
  @orc_claw 1043
  @rusty_screw 7317
  @drifter 13_157
  @butcher 13_158
  @flare_sphere 13_203
  @lightning_sphere 13_204
  @poison_sphere 13_205
  @blind_sphere 13_206
  @freezing_sphere 13_207

  @butcher_proof [{@orc_claw, 1000}, {@skel_bone, 1000}]
  @butcher_fee 100_000
  @drifter_materials [
    {@steel, 70},
    {@elunium, 5},
    {@oridecon, 3},
    {@coal, 70},
    {@rusty_screw, 50}
  ]
  @drifter_fee 50_000

  @impl true
  def on_talk(ctx), do: quest_progress(ctx, get_char_var(ctx, :gun_na, 0))

  defp quest_progress(ctx, 1) do
    if holds?(ctx, @butcher_proof), do: accept_proof(ctx), else: ask_to_give_up(ctx)
  end

  defp quest_progress(ctx, 2) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("I already got Lady Celena's")
      |> mes("permission to let you use the")
      |> mes("Butcher. You can use it once")
      |> mes("you've paid me 100000 zeny.")
      |> mes("Do you want to pay now?")
      |> next()
      |> select(["Nope.", "Yeah."])

    if choice == 1 do
      ctx
      |> mes("[N. A]")
      |> mes("Alright. I await you to return")
      |> mes("with the money.")
      |> close()
    else
      sell_butcher(ctx)
    end
  end

  defp quest_progress(ctx, 10) do
    if holds?(ctx, @drifter_materials) and zeny(ctx) >= @drifter_fee do
      ctx
      |> take(@drifter_materials)
      |> pay_zeny(@drifter_fee)
      |> set_char_var(:gun_na, 11)
      |> mes("[N. A]")
      |> mes("Aha, you got me all the")
      |> mes("materials. Here, let me get down")
      |> mes("to it right away! It'll take")
      |> mes("some time, so wait up...")
      |> close()
    else
      ask_to_cancel(ctx)
    end
  end

  defp quest_progress(ctx, 11) do
    if checkweight(ctx, [{@drifter, 1}]) == 0 do
      ctx
      |> mes("[N. A]")
      |> mes("You are overweight.")
      |> mes("Even if I made you the")
      |> mes("weapon, you cannot carry it.")
      |> mes("Please clear your inventory.")
      |> close()
    else
      ctx
      |> set_char_var(:gun_na, 0)
      |> give_item(@drifter, 1)
      |> mes("[N. A]")
      |> mes("Ahh, here's the completed")
      |> mes("Drifter for you.")
      |> next()
      |> mes("[N. A]")
      |> mes("Please learn to use the")
      |> mes("Gatlings well. The crazy")
      |> mes("destruction will definitely")
      |> mes("be mentally helpful to you.")
      |> close()
    end
  end

  defp quest_progress(ctx, 101), do: request_metal_rod(ctx)
  defp quest_progress(ctx, 102), do: collect_spheres(ctx)
  defp quest_progress(ctx, stage) when stage in [103, 104], do: recommend_harrison(ctx)
  defp quest_progress(ctx, _stage), do: receive_visitor(ctx)

  defp accept_proof(ctx) do
    ctx
    |> take(@butcher_proof)
    |> set_char_var(:gun_na, 2)
    |> mes("[N. A]")
    |> mes("Ahh, it's all here! Ahh, and I")
    |> mes("was worried about that no one")
    |> mes("would be able to handle my ^ff0000Butcher^000000")
    |> mes("when I've finished creating it!")
    |> next()
    |> mes("[N. A]")
    |> mes("Alright, I'll give the ^ff0000Butcher^000000 to you.")
    |> mes("However, we don't do work for")
    |> mes("free, so we need to charge you")
    |> mes("for it. Also, you need to obtain")
    |> mes("permission to use the Butcher from")
    |> mes("Lady Celena.")
    |> next()
    |> mes("[N. A]")
    |> mes("Once you get the permission, I will")
    |> mes("give the Butcher to you, after paying")
    |> mes("the fee of 100000 zeny.")
    |> close()
  end

  defp ask_to_give_up(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("Have you found ^ff00001000 Orc Claw^000000 and ^ff00001000 Skel Bone^000000 yet?")
      |> mes("If you think it's too difficult,")
      |> mes("you can choose to give up.")
      |> next()
      |> select(["I'm not giving up!", "I give up..."])

    if choice == 1 do
      ctx
      |> mes("[N. A]")
      |> mes("Alright, I trust you.")
      |> mes("Good luck.")
      |> close()
    else
      ctx
      |> mes("[N. A]")
      |> mes("You're giving up huh?")
      |> mes("Well, I'll admit that the")
      |> mes("test is quite difficult, but")
      |> mes("you can't handle this weapon")
      |> mes("if you can't handle the test.")
      |> mes("You may come back later to")
      |> mes("take the challenge again.")
      |> set_char_var(:gun_na, 0)
      |> close()
    end
  end

  defp sell_butcher(ctx) do
    cond do
      zeny(ctx) < @butcher_fee ->
        ctx
        |> mes("[N. A]")
        |> mes("Huh, I don't think you have")
        |> mes("enough money on you.")
        |> mes("Come back with the money,")
        |> mes("alright?")
        |> close()

      checkweight(ctx, [{@butcher, 1}]) == 0 ->
        ctx
        |> mes("[N. A]")
        |> mes("You are overweight.")
        |> mes("Even if I give you the")
        |> mes("weapon, you cannot carry it.")
        |> mes("Please clear your inventory.")
        |> close()

      true ->
        ctx
        |> pay_zeny(@butcher_fee)
        |> set_char_var(:gun_na, 0)
        |> give_item(@butcher, 1)
        |> mes("[N. A]")
        |> mes("One, two, three, four, five,")
        |> mes("six... 99997, 99998, 99999...")
        |> mes("100000. *ding~!* Very well!")
        |> mes("The fee is clear now. You may")
        |> mes("take the ^ff0000Butcher^000000 now!")
        |> next()
        |> mes("[N. A]")
        |> mes("Mr. F. Harrison from Lighthalzen")
        |> mes("is quite interested in your new")
        |> mes("toy there. Show it to him some")
        |> mes("time. He'll be glad.")
        |> next()
        |> mes("[N. A]")
        |> mes("Make good use of it!")
        |> mes("See ya!")
        |> close()
    end
  end

  defp ask_to_cancel(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("Eh? You don't have the materials")
      |> mes("with you yet?")
      |> next()
      |> mes("[N. A]")
      |> mes("To make Drifter, I will need")
      |> mes("70 Steel, 5 Elunium,")
      |> mes("3 Oridecon, 70 Coal, 50 Rusty")
      |> mes("Screws, and also a fee of")
      |> mes("50000 zeny.")
      |> mes("Come back to me once you have")
      |> mes("everything ready.")
      |> next()
      |> mes("[N. A]")
      |> mes("If you don't want it anymore,")
      |> mes("you can cancel the request.")
      |> next()
      |> select(["Don't cancel.", "Cancel it."])

    if choice == 1 do
      ctx
      |> mes("[N. A]")
      |> mes("Well, please come back with the")
      |> mes("materials. I'll be waiting.")
      |> close()
    else
      ctx
      |> mes("[N. A]")
      |> mes("Alright, request to make")
      |> mes("a Drifter for you is cancelled.")
      |> mes("I wish you good luck")
      |> mes("in your future.")
      |> set_char_var(:gun_na, 0)
      |> close()
    end
  end

  defp request_metal_rod(ctx) do
    {ctx, _} = ctx |> greet() |> select(["I need a Special Metal Rod."])

    {ctx, _} =
      ctx
      |> mes("[N. A]")
      |> mes("Huh...? Hey, weren't you that guy")
      |> mes("who walked out of here with a")
      |> mes("Butcher a while ago? How was the")
      |> mes("Butcher?")
      |> next()
      |> mes("[N. A]")
      |> mes("...... WHAT!? YOU BROKE IT!?")
      |> mes("I thought you would be able to")
      |> mes("use it well... You disappoint me!!!")
      |> next()
      |> mes("[N. A]")
      |> mes("You betrayed my faith in you!")
      |> mes("You traitor! Traitor!! TRAITOR!!!!")
      |> next()
      |> select(["Explain everything."])

    {ctx, _} =
      ctx
      |> mes("[N. A]")
      |> mes("...... Whew.")
      |> mes("So it was Mr. F. Harrison who")
      |> mes("broke it, huh? I'm sorry, I should")
      |> mes("not have suspected you.")
      |> next()
      |> mes("[N. A]")
      |> mes("Lady Celena has the special metal")
      |> mes("rod that you want, but the doc is")
      |> mes("not in right now, and no one else")
      |> mes("knows where it is...")
      |> next()
      |> mes("[N. A]")
      |> mes("I have other research right now")
      |> mes("so I can't waste my time looking")
      |> mes("for that... Grr... I need the")
      |> mes("Elemental Spheres to keep going")
      |> mes("with my research...")
      |> next()
      |> select(["Make him an offer."])

    {ctx, _} =
      ctx
      |> mes("[N. A]")
      |> mes("An offer? Like what?")
      |> next()
      |> select(["We find things for each other."])

    ctx
    |> mes("[N. A]")
    |> mes("Hmm... That sounds good.")
    |> mes("Well, according to the offer,")
    |> mes("I'll look for the rod for you,")
    |> mes("while you find me those")
    |> mes("Elemental Spheres.")
    |> next()
    |> mes("[N. A]")
    |> mes("30 Poison Sphere, 30 Flare Sphere,")
    |> mes("30 Lightning Sphere, 30 Blind")
    |> mes("Sphere, or 30 Freezing Sphere.")
    |> mes("Find me 30 of each Element.")
    |> set_char_var(:gun_na, 102)
    |> close()
  end

  defp collect_spheres(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("30 Poison Sphere, 30 Flare Sphere,")
      |> mes("30 Lightning Sphere, 30 Blind")
      |> mes("Sphere, or 30 Freezing Sphere.")
      |> mes("Find me 30 of each Element.")
      |> mes("Did you find them?")
      |> next()
      |> select([
        "Nope.",
        "I found 30 Poison Spheres.",
        "I found 30 Flare Spheres.",
        "I found 30 Lightning Spheres.",
        "I found 30 Blind Spheres.",
        "I found 30 Freezing Spheres."
      ])

    case choice do
      1 ->
        ctx
        |> mes("[N. A]")
        |> mes("Just bring me whatever type")
        |> mes("you could find.")
        |> close()

      2 ->
        trade_spheres(ctx, @poison_sphere)

      3 ->
        trade_spheres(ctx, @flare_sphere)

      4 ->
        trade_spheres(ctx, @lightning_sphere)

      5 ->
        trade_spheres(ctx, @blind_sphere)

      6 ->
        trade_spheres(ctx, @freezing_sphere)

      _ ->
        ctx
    end
  end

  defp trade_spheres(ctx, sphere) do
    if count_item(ctx, sphere) >= 30 do
      ctx
      |> delitem(sphere, 30)
      |> set_char_var(:gun_na, 103)
      |> mes("[N. A]")
      |> mes("Wow, you found them all for me!")
      |> mes("I had to turn Lady Celena's lab")
      |> mes("over to find this rod too.")
      |> mes("Let's trade then!")
      |> next()
      |> mes("-You gave the Elemental")
      |> mes("Spheres to Research Coordinator and got")
      |> mes("the Metal Rod in return.-")
      |> next()
      |> recommend_harrison()
    else
      ctx
      |> mes("[N. A]")
      |> mes("Eh? What? Am I the only")
      |> mes("person who can't see them?")
      |> mes("Bring me more!")
      |> close()
    end
  end

  defp recommend_harrison(ctx) do
    ctx
    |> mes("[N. A]")
    |> mes("Mr. F. Harrison is very good.")
    |> mes("I'm sure he can fix your")
    |> mes("Butcher for you.")
    |> mes("Well, see you later!")
    |> close()
  end

  defp receive_visitor(ctx) do
    ctx = greet(ctx)

    cond do
      not gunslinger?(ctx) -> ask_for_referrals(ctx)
      base_level(ctx) < 55 -> brush_off(ctx)
      true -> offer_gatlings(ctx)
    end
  end

  defp greet(ctx) do
    ctx
    |> mes("[N. A]")
    |> mes("Ah, hello?")
    |> mes("I'm the Coordinator of")
    |> mes("Einbroch Weapon Development.")
    |> mes("My name is 'Lab Director'.")
    |> mes("Do you need something?")
    |> next()
  end

  defp ask_for_referrals(ctx) do
    {ctx, _} = select(ctx, ["Talk to him."])

    ctx
    |> mes("[N. A]")
    |> mes("If you see Gunslingers around,")
    |> mes("please tell them that I have")
    |> mes("the latest news on weapons.")
    |> mes("If necessary, please send them")
    |> mes("here. Heheheheh...")
    |> close()
  end

  defp brush_off(ctx) do
    {ctx, _} = select(ctx, ["Talk."])

    ctx
    |> mes("[N. A]")
    |> mes("... Destruction... Madness...")
    |> mes("Hmm... Attack speed over 180...")
    |> next()
    |> mes("[N. A]")
    |> mes("Ah, sorry, I'm developing some")
    |> mes("new weapons. Please don't")
    |> mes("disturb me.")
    |> close()
  end

  # An empty label hides the Butcher entry without renumbering the other choices.
  defp offer_gatlings(ctx) do
    butcher_label = if base_level(ctx) > 67, do: "Ask about 'Butcher'.", else: ""
    {ctx, choice} = select(ctx, [butcher_label, "Ask about the 'Drifter'.", "Cancel"])

    case choice do
      1 ->
        offer_butcher(ctx)

      2 ->
        offer_drifter(ctx)

      3 ->
        ctx
        |> mes("[N. A]")
        |> mes("I have news on the latest")
        |> mes("weapons but... I guess you're")
        |> mes("too busy to hear them.")
        |> mes("Maybe next time I guess.")
        |> close()

      _ ->
        ctx
    end
  end

  defp offer_butcher(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("Ah, you heard the news")
      |> mes("shortly after the end")
      |> mes("of the development eh?")
      |> next()
      |> mes("[N. A]")
      |> mes("^ff0000Butcher^000000 is the newest development")
      |> mes("by us, the Einbroch Firearm Lab.")
      |> mes("It is the newest type of Gatling")
      |> mes("we have developed. While")
      |> mes("^ff0000Drifter^000000 is a good weapon")
      |> mes("as well, the ^ff0000Butcher^000000 definitely has")
      |> mes("a much stronger firepower!")
      |> next()
      |> mes("[N. A]")
      |> mes("Due to its strong firepower,")
      |> mes("the Butcher was also dubbed")
      |> mes("as the 'Murderer'.")
      |> next()
      |> mes("[N. A]")
      |> mes("However, even Gunslingers could")
      |> mes("have troubles controlling such")
      |> mes("a powerful weapon.")
      |> next()
      |> mes("[N. A]")
      |> mes("Do you think you can handle it?")
      |> next()
      |> select(["I'm not sure...", "Of course I can!!"])

    if choice == 1 do
      ctx
      |> mes("[N. A]")
      |> mes("The ^ff0000Butcher^000000 is a weapon that you")
      |> mes("can't handle without a strong")
      |> mes("will. I'll see you again when")
      |> mes("you have enough confidence to")
      |> mes("handle this monster.")
      |> close()
    else
      ctx
      |> mes("[N. A]")
      |> mes("Aha, how self-confident you")
      |> mes("are! However, I see people with")
      |> mes("such self-confidence everywhere.")
      |> mes("You'll need to prove it...")
      |> mes("But how... Hmm...")
      |> next()
      |> mes("[N. A]")
      |> mes("Hmmm......")
      |> next()
      |> mes("[N. A]")
      |> mes("Aha! I got it!")
      |> next()
      |> mes("[N. A]")
      |> mes("Here, bring me ^ff00001000 Orc Claws^000000 and ^ff00001000 Skel Bone^000000.")
      |> mes("If you can bring me these items,")
      |> mes("I'll let you use the Butcher.")
      |> next()
      |> mes("[N. A]")
      |> mes("Easy, ain't it? Go and prove")
      |> mes("your ability then! Heheheh...")
      |> set_char_var(:gun_na, 1)
      |> close()
    end
  end

  defp offer_drifter(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[N. A]")
      |> mes("Ah, you're here to learn about")
      |> mes("the ^ff0000Drifter^000000 eh?")
      |> next()
      |> mes("[N. A]")
      |> mes("The ^ff0000Drifter^000000 is one of the many")
      |> mes("highest-classed weapons developed")
      |> mes("by Lady Celena. It's an automatic")
      |> mes("Gatling which boasts very high")
      |> mes("rate of fire, which is the highest")
      |> mes("among all Gunslinger weapons.")
      |> next()
      |> mes("[N. A]")
      |> mes("Of course, you will need the Skill")
      |> mes("to allow you to control Gatlings,")
      |> mes("but he who contorls Gatlings well")
      |> mes("will receive full aid from the")
      |> mes("^ff0000Drifter^000000.")
      |> next()
      |> mes("[N. A]")
      |> mes("Do you want to try using the ^ff0000Drifter^000000?")
      |> next()
      |> select(["Um, no.", "Yeah!"])

    if choice == 1 do
      ctx
      |> mes("[N. A]")
      |> mes("If you want to try it out")
      |> mes("some time, come back here.")
      |> close()
    else
      ctx
      |> set_char_var(:gun_na, 10)
      |> mes("[N. A]")
      |> mes("Since it's really hard to find")
      |> mes("the materials for constructing")
      |> mes("the ^ff0000Drifter^000000, we only make them")
      |> mes("on requests, and we require those")
      |> mes("who want to use the ^ff0000Drifter^000000 to bring")
      |> mes("us the materials.")
      |> next()
      |> mes("[N. A]")
      |> mes("I'll tell you the materials")
      |> mes("needed, just bring them and")
      |> mes("we'll construct it for you.")
      |> next()
      |> mes("[N. A]")
      |> mes("To make a Drifter, we need")
      |> mes("70 Steel, 5 Eluniums, 3")
      |> mes("Oridecons, 70 Coal, 50 Rusty")
      |> mes("Screws, and a fee of")
      |> mes("50,000 zeny.")
      |> mes("Come back after you found")
      |> mes("them all.")
      |> close()
    end
  end

  defp gunslinger?(ctx), do: Rathena.job_id(base_job(ctx)) == Rathena.job_id(:gunslinger)

  defp holds?(ctx, materials) do
    Enum.all?(materials, fn {item, amount} -> count_item(ctx, item) >= amount end)
  end

  defp take(ctx, materials) do
    Enum.reduce(materials, ctx, fn {item, amount}, ctx -> delitem(ctx, item, amount) end)
  end
end
