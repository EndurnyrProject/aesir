defmodule Aesir.ZoneServer.Content.Npc.Merchants.HairStyle.AssistantBeautician do
  @moduledoc """
  The nervous apprentice of Prince Shammi's beauty shop in Lighthalzen.

  ## Behavior

  - Restyles the hair of players of base level 60 or higher for 250,000 zeny.
  - Previews the hairstyle the player asks for, from 1 to 23, before cutting.
  - Takes off the player's equipment, then gives a random hairstyle and a random hair color. The
    requested style only decides which comment follows the cut.
  - Talks about the apprenticeship and about Prince Shammi.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Muad_Dib
    - Samuray22
    - Kisuka
    - L0ne_W0lf
    - JohnnyPlayy
    - Dr.Evil
    - Nexon
    - Silent

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lhz_in02",
        x: 91,
        y: 155,
        dir: 5,
        sprite: 862,
        name: "Assistant Beautician",
        scope: :shared,
        unique_name: "Assistant Beautician#li"
      }
    ]

  @fee 250_000

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Assistant Beautician]")
      |> mes("Wah?! Sweet Jiminy,")
      |> mes("you freaked me out!")
      |> mes("What are you doing?!")
      |> emotion(:huk)
      |> next()
      |> mes("[Assistant Beautician]")
      |> mes("Oh! Um, a customer!")
      |> mes("H-h-h-h-h-hello! Can")
      |> mes("I help you with anything?")
      |> next()
      |> select(["What do you do?", "Please change my hairstyle.", "Who is Prince Shammi?"])

    case choice do
      1 -> describe_apprenticeship(ctx)
      2 -> consider_customer(ctx)
      3 -> praise_prince_shammi(ctx)
      _ -> ctx
    end
  end

  defp describe_apprenticeship(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Oh! Me...? I'm")
    |> mes("just an assistant")
    |> mes("beautician, but I'm")
    |> mes("training hard everyday")
    |> mes("so that I can become")
    |> mes("a real professional!")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("Yeah, I do all sorts of")
    |> mes("grunt work for the boss while")
    |> mes("I'm in training. Sometimes, he")
    |> mes("makes me work pretty hard.")
    |> mes("In fact, I better get back to work before he gets angry at me!")
    |> close()
  end

  defp praise_prince_shammi(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Prince Shammi?")
    |> mes("He's only a genius when")
    |> mes("it comes to hairstyling!")
    |> mes("I'm just his apprentice, but")
    |> mes("maybe someday, I can be a")
    |> mes("force in the fashion world too!")
    |> close()
  end

  defp consider_customer(ctx) do
    cond do
      base_level(ctx) < 60 -> refuse_kid(ctx)
      zeny(ctx) < @fee -> ask_for_chance(ctx)
      true -> confirm_fee(ctx)
    end
  end

  defp refuse_kid(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Me...? Oh no,")
    |> mes("no I can't! I mean,")
    |> mes("I'd love to but, I'm")
    |> mes("still in training and")
    |> mes("I can't take responsibility")
    |> mes("if I mess up on a little kid!")
    |> close()
  end

  defp ask_for_chance(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Well... I'm just an")
    |> mes("assistant, but I have been")
    |> mes("studying hairstyling after")
    |> mes("work. If you want, just bring")
    |> mes("me 250,000 zeny and I'll try")
    |> mes("my best to change your hair~")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("I'd appreciate it if you'd")
    |> mes("give me this chance! The")
    |> mes("boss doesn't think I'm ready")
    |> mes("for styling real people yet, so")
    |> mes("I haven't had much practice!")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("I just know I could")
    |> mes("do a good job on your")
    |> mes("hair! Just... Just please")
    |> mes("understand if I mess up.")
    |> mes("It won't be too bad, I promise~")
    |> close()
  end

  defp confirm_fee(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Assistant Beautician]")
      |> mes("You're really going to")
      |> mes("give me a chance to practice?")
      |> mes("Oh, I love you so much! Okay,")
      |> mes("I'll need 250,000 zeny to make")
      |> mes("up for the material expenses.")
      |> mes("Is that okay with you?")
      |> next()
      |> select(["Of course~", "On second thought..."])

    case choice do
      1 -> ask_style(ctx)
      2 -> accept_refusal(ctx)
      _ -> ctx
    end
  end

  defp accept_refusal(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Huh? Oh no, you're")
    |> mes("quitting? Well, I guess")
    |> mes("I couldn't trust me to")
    |> mes("style my hair either...")
    |> mes("You're... You're right.")
    |> close()
  end

  defp ask_style(ctx) do
    {ctx, style} =
      ctx
      |> mes("[Assistant Beautician]")
      |> mes("Great! Now, please")
      |> mes("choose a hairstyle")
      |> mes("from ''1'' to ''23.''")
      |> mes("Um, if you need to")
      |> mes("cancel, just enter ''0.''")
      |> next()
      |> input(:int)

    case style do
      0 -> lament_cancellation(ctx)
      style when style in 1..23 -> confirm_style(ctx, style)
      _ -> question_number(ctx)
    end
  end

  defp lament_cancellation(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Awwww...")
    |> mes("I guess you don't")
    |> mes("trust me after all...")
    |> close()
  end

  defp question_number(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Huh? I thought I asked")
    |> mes("you to enter a number from")
    |> mes("''1'' to ''23?'' What did I do")
    |> mes("wrong this time? Hmmm...")
    |> close()
  end

  defp confirm_style(ctx, style) do
    {ctx, choice} =
      ctx
      |> mes("[Assistant Beautician]")
      |> mes("So this is the")
      |> mes("style you want me")
      |> mes("to try to do for you?")
      |> show_style(style)
      |> next()
      |> select(["Yes, let's try it~", "Cancel."])

    case choice do
      1 -> cut_hair(ctx, style)
      2 -> suggest_another_style(ctx)
      _ -> ctx
    end
  end

  defp show_style(ctx, style) do
    gender = if sex(ctx) == 1, do: "m", else: "f"
    number = String.pad_leading("#{style}", 2, "0")

    cutin(ctx, "hair_#{gender}_#{number}.BMP", 4)
  end

  defp suggest_another_style(ctx) do
    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Oooh, there must")
    |> mes("be some style that")
    |> mes("you like, right? Hmmm...")
    |> close()
    |> cutin("", 255)
  end

  defp cut_hair(ctx, requested_style) do
    style = Enum.random(1..23)
    color = Enum.random(1..8)

    ctx
    |> mes("[Assistant Beautician]")
    |> mes("Great, you finally")
    |> mes("picked one! What, which")
    |> mes("one did you pick again?")
    |> mes("Ah, I found it, I found it!")
    |> mes("Haha! No problem here!")
    |> mes("Now it's time to style!")
    |> next()
    |> nude()
    |> mes("[Assistant Beautician]")
    |> mes("Bwwwwaaaahhhh!")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("Yap! Pwwwaaattt!")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("Waaaah!")
    |> mes("Oh crap!")
    |> mes("Wait, I can...")
    |> mes("I can fix this!")
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("^333333*Pant Pant Pant*^000000")
    |> next()
    |> pay_zeny(@fee)
    |> setlook(1, style)
    |> setlook(6, color)
    |> mes("[Assistant Beautician]")
    |> mes("Bwahahaha! Success!")
    |> comment_on_result(requested_style, style)
    |> next()
    |> mes("[Assistant Beautician]")
    |> mes("Oh, you're such a")
    |> mes("sweetheart for helping")
    |> mes("me! Thank you for using")
    |> mes("my service and come again~")
    |> emotion(:chup)
    |> close()
    |> cutin("", 255)
  end

  defp comment_on_result(ctx, style, style) do
    ctx
    |> mes("So... How do you like")
    |> mes("your new style? I love it!")
  end

  defp comment_on_result(ctx, _requested_style, _style) do
    ctx
    |> mes("Wha...? This isn't what")
    |> mes("you wanted? Uh oh... Um...")
    |> mes("Well, next time I know I can")
    |> mes("do a much better job! Right!")
  end
end
