defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2005Headgears.StrangeGuy do
  @moduledoc """
  Morris Poe, the self-proclaimed great detective who sells Renown Detective's Caps in Lighthalzen.

  ## Behavior

  - Describes the Young Detective's Club to players who go along with his boasting, and ends the
    conversation with those who mock or ignore him.
  - Trades 10 Magnifiers, 1,887 Tassels, a slotted Bucket Hat and 1,887 zeny for a Renown
    Detective's Cap once the player salutes.
  - Offers club members further caps at the same price.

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
  - Fixed a missing `break` in the original: after Morris forgave a player who said they were
    intimidated, the script fell through to the reply for calling him a loser and threw them out.
    The conversation now goes on to the club description, like the other answers that humor him.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lighthalzen",
        x: 143,
        y: 68,
        dir: 0,
        sprite: 47,
        name: "Strange Guy",
        scope: :shared,
        unique_name: "Strange Guy#LhzHat"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx = disable_items(ctx)

    case get_char_var(ctx, :DTHATQ, 0) do
      0 -> greet_adventurer(ctx)
      1 -> invite_applicant(ctx)
      2 -> welcome_back_member(ctx)
      _ -> ctx
    end
  end

  defp greet_adventurer(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Strange Guy]")
      |> mes("Wait! Don't say")
      |> mes("anything! You must be")
      |> mes("an adventurer from the")
      |> mes("Rune-Midgarts Kingdom!")
      |> mes("So... I'm right, aren't I?")
      |> next()
      |> select(["Who are you?", "How did you know?", "Ignore him."])

    case choice do
      1 -> introduce_morris(ctx)
      2 -> explain_deduction(ctx)
      3 -> endure_silence(ctx)
      _ -> ctx
    end
  end

  defp introduce_morris(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Allow me to")
      |> mes("introduce myself.")
      |> mes("My name is Morris Poe,")
      |> mes("detective of great acclaim")
      |> mes("and world wide fame.")
      |> next()
      |> select(["I've never heard of you.", "You're kidding me.", "I'm outta here."])

    case choice do
      1 -> list_titles(ctx)
      2 -> show_keen_eyes(ctx)
      3 -> plead_to_stay(ctx)
      _ -> ctx
    end
  end

  defp explain_deduction(ctx) do
    ctx
    |> mes("[Strange Guy]")
    |> mes("How did I know?")
    |> mes("Elementary, my friend.")
    |> mes("There was an abundance")
    |> mes("of clues for me to make")
    |> mes("that sort of simple deduction.")
    |> close()
  end

  defp endure_silence(ctx) do
    ctx
    |> mes("[Strange Guy]")
    |> mes("Hello...?")
    |> mes("...............")
    |> mes("Oh, this is embarassing.")
    |> mes("I can't believe I'm getting")
    |> mes("the silent treatment...")
    |> close()
  end

  defp plead_to_stay(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Hahaha, oh, that's")
    |> mes("funny. Wait. You're...")
    |> mes("You're really leaving.")
    |> mes("N-no, come baaaack!")
    |> close()
  end

  defp list_titles(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Morris Poe?")
      |> mes("Renown detective?")
      |> mes("Advocate for justice in")
      |> mes("the Schwarzwald Republic?")
      |> mes("Surely you recognize one")
      |> mes("of my esteemed titles.")
      |> next()
      |> select(["Nope, I don't know you.", "You're Morris Poe?!"])

    case choice do
      1 -> doubt_own_fame(ctx)
      2 -> describe_club(ctx)
      _ -> ctx
    end
  end

  defp doubt_own_fame(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("You don't...?")
    |> mes("But I'm a famous hero.")
    |> mes("Children look up to me")
    |> mes("and wish they'd grow")
    |> mes("up to be as smart as me.")
    |> next()
    |> mes("[Morris]")
    |> mes("I don't get it.")
    |> mes("I'm famouser than")
    |> mes("that. A household name")
    |> mes("even. I've got a sterling")
    |> mes("public image, how could")
    |> mes("you never have heard of me...?")
    |> close()
  end

  defp show_keen_eyes(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Kidding? Ha ha!")
      |> mes("Look at these keen,")
      |> mes("deductive and deeply")
      |> mes("analytical eyes and")
      |> mes("tell me I'm joking.")
      |> next()
      |> select(["Whoa, those ARE keen eyes.", "Okay. You're joking."])

    case choice do
      1 -> boast_of_gaze(ctx)
      2 -> resent_sarcasm(ctx)
      _ -> ctx
    end
  end

  defp boast_of_gaze(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Yes, this sharp,")
      |> mes("penetrating, yet")
      |> mes("highly intelligent gaze")
      |> mes("belongs to the world")
      |> mes("detective and crime")
      |> mes("fighter, Morris Poe!")
      |> next()
      |> select(["I've never heard of you.", "Golly, Morris Poe?!"])

    case choice do
      1 -> dismiss_dishonesty(ctx)
      2 -> describe_club(ctx)
      _ -> ctx
    end
  end

  defp dismiss_dishonesty(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Never heard of...?")
    |> mes("Impossible! If there are")
    |> mes("two things I hate more")
    |> mes("than crime, they would be")
    |> mes("dishonesty... And rejection")
    |> mes("from beautiful women.")
    |> next()
    |> mes("[Morris]")
    |> mes("When you get over your")
    |> mes("sense of pride and gain")
    |> mes("a little maturity, then we")
    |> mes("might share an actual")
    |> mes("conversation. Until then,")
    |> mes("you'll just have to grow up.")
    |> close()
  end

  defp resent_sarcasm(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Hahahahahaah--Huh.")
      |> mes("If there are two things")
      |> mes("I hate more than criminals,")
      |> mes("they would be sarcasm...")
      |> mes("And receiving fake phone")
      |> mes("numbers from really cute girls.")
      |> next()
      |> select(["Yeah, you're no Don Juan.", "I'm... I'm sorry."])

    case choice do
      1 -> take_offense(ctx)
      2 -> demand_excuse(ctx)
      _ -> ctx
    end
  end

  defp take_offense(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Wah...!")
    |> mes("Did you just--?!")
    |> mes("Ugh, you're the worst")
    |> mes("type of person, you know that?")
    |> emotion(:huk)
    |> close()
  end

  defp demand_excuse(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("I think it's too late to")
      |> mes("apologize. Why would you")
      |> mes("treat someone of my stature")
      |> mes("with such caustic sarcasm?!")
      |> mes("What excuse could possibly")
      |> mes("exonerate your behavior?!")
      |> next()
      |> select([
        "I... I was intimidated...",
        "It's how I treat all losers."
      ])

    case choice do
      1 -> forgive_sarcasm(ctx)
      2 -> refuse_forgiveness(ctx)
      _ -> ctx
    end
  end

  defp forgive_sarcasm(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Of course: intense feelings")
    |> mes("of awe and fear of my vast")
    |> mes("intellect would result in that")
    |> mes("kind of deviant behavior. I'll")
    |> mes("have to forgive you, I suppose.")
    |> next()
    |> describe_club()
  end

  defp refuse_forgiveness(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("What...?!")
    |> mes("Morris Poe, a loser?")
    |> mes("Such defamatory remarks")
    |> mes("cannot be forgiven, no")
    |> mes("matter how unfounded")
    |> mes("and groundless they are!")
    |> emotion(:huk)
    |> close()
  end

  defp describe_club(ctx) do
    {ctx, _choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Yes, I know it's")
      |> mes("difficult to believe that")
      |> mes("you would be fortunate")
      |> mes("enough to stand in the")
      |> mes("presence of genius. Now,")
      |> mes("you must be wondering...")
      |> next()
      |> select(["Um, wondering what?"])

    ctx
    |> mes("[Morris]")
    |> mes("You're wondering,")
    |> mes("\"How in the world")
    |> mes("can I be as brilliant")
    |> mes("as Morris Poe, the")
    |> mes("genius detective?\"")
    |> next()
    |> mes("[Morris]")
    |> mes("First, I think it's fair")
    |> mes("to let you know that it's")
    |> mes("an impossible dream. Men like")
    |> mes("myself only arise in this world")
    |> mes("perhaps once every generation.")
    |> mes("I'm sorry, but don't give up!")
    |> next()
    |> mes("[Morris]")
    |> mes("Now, you can try to reach")
    |> mes("a level of intelligence that")
    |> mes("is comparable to my own by")
    |> mes("joining the Young Detective's")
    |> mes("Club. To become a member, you just need one essential article.")
    |> next()
    |> mes("[Morris]")
    |> mes("Yes, you will need the")
    |> mes("^0000FFRenown Detective's Cap^000000!")
    |> mes("Luckily, I'm giving them")
    |> mes("away for a relatively small")
    |> mes("material cost, but you must")
    |> mes("hurry while supplies last.")
    |> next()
    |> mes("[Morris]")
    |> mes("Simply bring me")
    |> mes("^0000FF10 Magnifiers^000000,")
    |> mes("^0000FF1887 Tassels^000000,")
    |> mes("^0000FF1 Slotted Bucket Hat^000000")
    |> mes("and ^0000FF1,887 zeny^000000. That's all!")
    |> next()
    |> mes("[Morris]")
    |> mes("But first, let me warn you")
    |> mes("not to bring a ^FF0000slotted Bucket")
    |> mes("Hat with a card compounded to")
    |> mes("it, or any upgraded Bucket Hats. I'm not responsible for any")
    |> mes("loss resulting from that.")
    |> next()
    |> mes("[Morris]")
    |> mes("Hurry and bring me")
    |> mes("those items! There are")
    |> mes("only 20,000,000 Renown")
    |> mes("Detective Caps left!")
    |> mes("Once they're gone,")
    |> mes("they'll be extinct!")
    |> set_char_var(:DTHATQ, 1)
    |> close()
  end

  defp invite_applicant(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("So, did you want to")
      |> mes("buy, er, receive this")
      |> mes("Renown Detective's Cap")
      |> mes("and become an honored")
      |> mes("member of the Young")
      |> mes("Detective's Club?")
      |> next()
      |> mes("[Morris]")
      |> mes("Remember, make sure")
      |> mes("that you don't bring any")
      |> mes("^FF0000slotted Bucket Hats that")
      |> mes("have been upgraded or have")
      |> mes("cards compounded to them, or")
      |> mes("you'll lose those enhancements^000000.")
      |> next()
      |> mes("[Morris]")
      |> mes("Now, if you have only")
      |> mes("1 Bucket Hat, we can begin.")
      |> mes("Young Detective's Club... Salute! ")
      |> next()
      |> select(["Salute.", "Whatever..."])

    case choice do
      1 -> examine_applicant(ctx)
      2 -> fail_respect_test(ctx)
      _ -> ctx
    end
  end

  defp examine_applicant(ctx) do
    ctx =
      ctx
      |> mes("[Morris]")
      |> mes("Great, done like a pro!")
      |> mes("Now, I need to check your")
      |> mes("fee--I mean qualifications.")
      |> mes("Let's see now, I need to")
      |> mes("look through your Inventory...")
      |> next()
      |> set_temp_var(:lhzhatfailed, 0)

    case missing_requirement(ctx) do
      nil -> enroll_applicant(ctx)
      missing -> refuse_cap(ctx, missing, :applicant)
    end
  end

  defp fail_respect_test(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Huh. You just failed")
    |> mes("the \"Test of Respect.\"")
    |> mes("You don't deserve the")
    |> mes("honor of wearing the")
    |> mes("Renowned Detective's Cap!")
    |> close()
  end

  defp missing_requirement(ctx) do
    cond do
      count_item(ctx, 611) < 10 -> :magnifiers
      count_item(ctx, 7301) < 1887 -> :tassels
      count_item(ctx, 5120) < 1 -> :bucket_hat
      zeny(ctx) < 1887 -> :zeny
      true -> nil
    end
  end

  defp refuse_cap(ctx, missing, rank) do
    ctx
    |> report_missing(missing, rank)
    |> set_temp_var(:lhzhatfailed, 1)
    |> next()
    |> repeat_requirements(rank)
  end

  defp report_missing(ctx, :magnifiers, :applicant) do
    ctx
    |> mes("[Morris]")
    |> mes("Wait. You don't have")
    |> mes("enough Magnifiers. You")
    |> mes("do want to join this club,")
    |> mes("don't you? Did you need to")
    |> mes("hear the requirements again?")
  end

  defp report_missing(ctx, :magnifiers, :member) do
    ctx
    |> mes("[Morris]")
    |> mes("Hmm, you don't have")
    |> mes("enough Magnifiers? But")
    |> mes("those are essential tools")
    |> mes("for sleuthing. Come now,")
    |> mes("hurry back with them!")
  end

  defp report_missing(ctx, :tassels, _rank) do
    ctx
    |> mes("[Morris]")
    |> mes("Magnifiers. Check.")
    |> mes("Not enough Tassels? Check.")
  end

  defp report_missing(ctx, :bucket_hat, _rank) do
    ctx
    |> mes("[Morris]")
    |> mes("Magnifiers. Check.")
    |> mes("Tassels... Check.")
    |> mes("Hm. You're missing")
    |> mes("the slotted Bucket Hat.")
    |> mes("You were so close...")
  end

  defp report_missing(ctx, :zeny, _rank) do
    ctx
    |> mes("[Morris]")
    |> mes("Magnifiers. Check.")
    |> mes("Tassels... Check.")
    |> mes("Slotted Bucket Hat. Got it.")
    |> mes("Hey. Where's the zeny?!")
    |> mes("That's the most important,")
    |> mes("er, qualification of all!")
  end

  defp repeat_requirements(ctx, :applicant) do
    ctx
    |> mes("[Morris]")
    |> mes("^333333*Sigh*^000000 You need")
    |> mes("^0000FF10 Magnifiers^000000,")
    |> mes("^0000FF1887 Tassels^000000,")
    |> mes("^0000FF1 Slotted Bucket Hat^000000")
    |> mes("and ^0000FF1,887 zeny^000000. That's all!")
    |> emotion(:fret)
    |> next()
    |> mes("[Morris]")
    |> mes("Now, remember everything")
    |> mes("that you need this time, okay?")
    |> mes("I'll be waiting to welcome")
    |> mes("you into the elite ranks of ")
    |> mes("the Young Detective's Club.")
    |> close()
  end

  defp repeat_requirements(ctx, :member) do
    ctx
    |> mes("[Morris]")
    |> mes("Remember...")
    |> mes("^0000FF10 Magnifiers^000000,")
    |> mes("^0000FF1887 Tassels^000000,")
    |> mes("^0000FF1 Slotted Bucket Hat^000000")
    |> mes("and ^0000FF1,887 zeny^000000. Okay?")
    |> emotion(:fret)
    |> close()
  end

  defp enroll_applicant(ctx) do
    {ctx, choice} =
      ctx
      |> tick_off_requirements()
      |> mes("[Morris]")
      |> mes("Great, that's everything!")
      |> mes("Welcome to the club! Here's")
      |> mes("your Renown Detective's Cap,")
      |> mes("so wear it with pride as you")
      |> mes("take an active part in our club's")
      |> mes("activities and promotion!")
      |> trade_for_cap()
      |> select(["Wait, promotion?", "Hooray!"])

    case choice do
      1 -> explain_promotion(ctx)
      2 -> send_off_member(ctx)
      _ -> ctx
    end
  end

  defp tick_off_requirements(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Magnifiers. Check.")
    |> mes("Tassels... Check.")
    |> mes("Slotted Bucket Hat. Got it.")
    |> mes("Aaaand zeny. Heh heh. Perfect.")
    |> next()
  end

  defp trade_for_cap(ctx) do
    ctx
    |> delitem(7301, 1887)
    |> delitem(5120, 1)
    |> delitem(611, 10)
    |> pay_zeny(1887)
    |> set_char_var(:DTHATQ, 2)
    |> give_item(5108, 1)
    |> next()
  end

  defp explain_promotion(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Of course, isn't it obvious?")
    |> mes("As a member, one of your duties")
    |> mes("will be to sing accolades of this club so that more members")
    |> mes("will join and earn their own")
    |> mes("Renown Detective's Caps.")
    |> next()
    |> send_off_member()
  end

  defp send_off_member(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("Alright, scurry off")
    |> mes("now and proudly display")
    |> mes("your new, rakishly stylish")
    |> mes("Renown Detective's Cap")
    |> mes("to all of your friends!")
    |> close()
  end

  defp welcome_back_member(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Morris]")
      |> mes("Have you come to me")
      |> mes("in order to obtain another")
      |> mes("Renown Detective's Cap?")
      |> mes("I realize that such a stylish")
      |> mes("headgear is in high demand.")
      |> next()
      |> mes("[Morris]")
      |> mes("Remember, make sure")
      |> mes("that you don't bring any")
      |> mes("^FF0000slotted Bucket Hats that")
      |> mes("have been upgraded or have")
      |> mes("cards compounded to them, or")
      |> mes("you'll lose those enhancements^000000.")
      |> next()
      |> mes("[Morris]")
      |> mes("As a proud member of")
      |> mes("the Young Detective's Club,")
      |> mes("did you bring everything")
      |> mes("you need in order to earn")
      |> mes("a Renown Detective's Cap?")
      |> next()
      |> select(["I'm not sure~", "Sure!"])

    case choice do
      1 -> scold_forgetful_member(ctx)
      2 -> examine_member(ctx)
      _ -> ctx
    end
  end

  defp scold_forgetful_member(ctx) do
    ctx
    |> mes("[Morris]")
    |> mes("What...?! Every good")
    |> mes("detective must have a")
    |> mes("photographic memory")
    |> mes("and be able to recall")
    |> mes("minute details in order")
    |> mes("to crack the case.")
    |> emotion(:cry)
    |> next()
    |> mes("[Morris]")
    |> mes("Remember...")
    |> mes("^0000FF10 Magnifiers^000000,")
    |> mes("^0000FF1887 Tassels^000000,")
    |> mes("^0000FF1 Slotted Bucket Hat^000000")
    |> mes("and ^0000FF1,887 zeny^000000. Okay?")
    |> close()
  end

  defp examine_member(ctx) do
    ctx =
      ctx
      |> mes("[Morris]")
      |> mes("Great!")
      |> mes("Now let me just")
      |> mes("check to see if you")
      |> mes("brought everything...")
      |> next()
      |> set_temp_var(:lhzhatfailed, 0)

    case missing_requirement(ctx) do
      nil -> reward_member(ctx)
      missing -> refuse_cap(ctx, missing, :member)
    end
  end

  defp reward_member(ctx) do
    ctx
    |> tick_off_requirements()
    |> mes("[Morris]")
    |> mes("Great! You've just qualified")
    |> mes("to own yet another Renowned")
    |> mes("Detective's Cap. Congratulations! Now, let me collect all of these")
    |> mes("goods and zeny from you...")
    |> trade_for_cap()
    |> mes("[Morris]")
    |> mes("Hahaha! It's what")
    |> mes("I expect from one of")
    |> mes("our Junior Gold Members!")
    |> mes("How does it feel like to be")
    |> mes("the cream of the cream of")
    |> mes("the crop? Great, isn't it?")
    |> close()
  end
end
