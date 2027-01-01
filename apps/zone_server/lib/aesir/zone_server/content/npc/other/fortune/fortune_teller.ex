defmodule Aesir.ZoneServer.Content.Npc.Other.Fortune.FortuneTeller do
  @moduledoc """
  Lhimetorra reads monster cards for a donation.

  ## Behavior

  - Accepts a positive amount the visitor can afford before asking for a topic.
  - Draws a card for love, wealth, the future or danger. Wealth roll 27 and future roll 55
    show the card and closing advice without an individual prediction.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/fortune.txt`
  - LLM-assisted Elixir refactor
  - Restored CP949 card names and resolved lowercase `zeny` as the player’s balance.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon_in03",
        x: 117,
        y: 128,
        dir: 5,
        sprite: 704,
        name: "Fortune Teller",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(
        "You're an adventurer of this world... #{char_name(ctx, 0)}, right? So, what can an old person like me do for you?"
      )
      |> next()
      |> select(["I would like a tarot card reading.", "What's a tarot card reading?"])

    if choice == 2 do
      ctx
      |> mes("[Lhimetorra]")
      |> mes(
        " Monster card reading uses the cards of familiar monsters around us to get advice about our future, love, and many other things. "
      )
      |> mes(
        " A fortuneteller like me takes a question from a person and asks the card. The card answers and I tell the person. "
      )
      |> next_page()
      |> mes(
        " You should not get more than one card reading a day, and don't get one often since the card can get angry or confused. "
      )
      |> mes(" Also, it can have a bad influence on your life, too! ")
      |> next_page()
      |> mes(" And... one more thing. ")
      |> mes(
        " A card reading is only a reading... No matter how extraordinary the result may be, don't get too caught up with it. Bear that in mind. "
      )
      |> close()
    else
      invite(ctx)
    end
  end

  defp invite(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Lhimetorra]")
      |> mes("Is that so...?")
      |> mes(
        "Well, if you want a monster card reading, you must first show me your faith. Otherwise, the monster spirits will grow angry and place a curse on you."
      )
      |> next_page()
      |> mes("So, would you like a monster card reading? ")
      |> next()
      |> select(["Yes.", "I would like to think it over once more."])

    if choice == 2 do
      ctx
      |> mes("[Lhimetorra]")
      |> mes(" Ok then. Young adventurer, may luck be with you... ")
      |> close()
    else
      request_offering(ctx)
    end
  end

  defp request_offering(ctx) do
    {ctx, offer} =
      ctx
      |> mes("[Lhimetorra]")
      |> mes("Then...")
      |> mes("Please pay your fee with all of your sincerity.")
      |> next()
      |> input(:int)

    cond do
      offer == 0 ->
        ctx
        |> mes("[Lhimetorra]")
        |> mes("Ah...?!")
        |> mes("You have angered the monster spirits!")
        |> close()

      offer > zeny(ctx) ->
        ctx
        |> mes("[Lhimetorra]")
        |> mes("There's no need to overdo it. Just give with all your heart... *Tsk tsk*")
        |> close()

      true ->
        reading(ctx, offer)
    end
  end

  defp reading(ctx, offer) do
    {ctx, topic} =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(
        "I accept your heart and your devotion with my gratitude. Thoughts are more important than the amount when paying a fortune teller."
      )
      |> pay_zeny(offer)
      |> next_page()
      |> mes("Then, I will begin to tell the fortune of your wish. Concentrate on yourself...")
      |> next_page()
      |> mes("...")
      |> mes("Clear your mind... ")
      |> next_page()
      |> mes("...")
      |> mes("Once you have emptied your mind, think of the thing you most wish to know.")
      |> next()
      |> select([
        " (I would like to know my love fortune.) ",
        " (How rich will I be?) ",
        " (I need advice about my future.) ",
        " (Can I get a warning of any dangers awaiting?) "
      ])

    case topic do
      1 -> love(ctx)
      2 -> wealth(ctx)
      3 -> future(ctx)
      4 -> warning(ctx)
      _ -> ctx
    end
  end

  defp next_page(ctx), do: ctx |> next() |> mes("[Lhimetorra]")

  defp love(ctx) do
    ctx =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(" I see it... I see a sign of love... ")
      |> next()

    roll = Enum.random(1..74)

    ctx
    |> cutin(love_card(roll), 4)
    |> mes("[Lhimetorra]")
    |> love_prediction(roll)
    |> next_page()
    |> mes(" You seeked advice about love. ")
    |> mes(
      " Even if you may not pleased with it, consider it calmly and make an effort to find true happiness. "
    )
    |> cutin("", 255)
    |> next_page()
    |> mes(" Then... ")
    |> close()
  end

  defp love_card(roll) do
    cond do
      roll < 5 -> "가이아스카드"
      roll < 10 -> "더스티네스카드"
      roll < 18 -> "드라큐라카드"
      roll < 26 -> "마리나카드"
      roll < 30 -> "메두사카드"
      roll < 35 -> "바포메트카드"
      roll < 39 -> "샌드맨카드"
      roll < 43 -> "소희카드"
      roll < 51 -> "스켈워커카드"
      roll < 55 -> "아누비스카드"
      roll < 59 -> "오크로드카드"
      roll < 63 -> "잭카드"
      roll < 67 -> "조커카드"
      roll < 71 -> "호드카드"
      true -> "황소카드"
    end
  end

  defp love_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(" You are afraid to show yourself working, to your loved one.. ")
        |> mes(
          " But that is not love. Do not be afraid to show different sides of yourself to your loved one.. "
        )
        |> next_page()
        |> mes(" So do not worry and move on. ")

      2 ->
        ctx
        |> mes(
          " Maybe you are using love as an excuse to work? The card is saying to try observing love from a different perspective. "
        )
        |> next_page()
        |> mes(" Shoveling requires skills as well. ")

      3 ->
        ctx
        |> mes(
          " How about taking a break from love and giving yourself time to relax.. I agree with what the card is saying. "
        )
        |> next_page()
        |> mes(" Love is not meant to be so hard. ")

      4 ->
        ctx
        |> mes(" A shovel..? ")
        |> next_page()
        |> mes(
          " Strange that this would come up about love.. bizarre.. You aren't using this shovel to take revenge on someone, are you?? "
        )
        |> mes(" Don't get malicious thoughts. Keep a kind heart. ")
        |> next_page()
        |> mes(
          " How about taking a break from love and giving yourself time to relax.. I agree with this card. "
        )

      5 ->
        ctx
        |> mes(
          " Its pure eyes look at a loved one but cannot recognize them, the wings flutter towards the loved one, but it helplessly stays in one place, "
        )
        |> mes(" it calls its loved one, but they cannot hear.. ")
        |> next_page()
        |> mes(" What a sad fortune.. ")
        |> mes(" Indeed, it is sad love... it might be hard to overcome. ")

      6 ->
        ctx
        |> mes(" The passion of love like a raging wave... You can't even hide it. ")
        |> mes(" With such passionate love, isn't there only one way..? ")
        |> next_page()
        |> mes(" Passionate love is nearby. It is a good sign. ")

      7 ->
        ctx
        |> mes(
          " The teeth of dustiness are very strong. This means.. use your teeth for victory?! "
        )

      8 ->
        ctx
        |> mes(
          " The card is telling me, 'Fly to your loved one as you were a butterfly and shoot at it as you were a star.' "
        )
        |> mes("..even though it doesn't sound like something a moth would say. ")
        |> next_page()
        |> mes(" The passion of love like a raging wave.. You can't even hide it. ")

      9 ->
        ctx
        |> mes(
          " Perhaps the person you believe to be a butterfly is actually a moth. This fortune is awaiting a prudent judgement. "
        )
        |> next_page()
        |> mes(
          " Love is indeed a subject to be dealt with prudence. Keep that in mind young one. "
        )

      10 ->
        ctx
        |> mes(" The one you love will give you a kiss of death. ")
        |> mes(" The irresistable kiss.. It is up to you to decide whether to avoid it or not. ")
        |> next_page()
        |> mes(" Charisma... is the sweetest poison. ")

      11 ->
        ctx
        |> mes(" You are looking at a wonderful person, but their eyes are fixed in darkness. ")
        |> mes(" How about trying to grab their attention? ")
        |> next_page()
        |> mes(" so, you need to try something other than charisma. ")

      12 ->
        ctx
        |> mes(
          " Your love needs fresh blood. Healthy exercises and eating habits are necessary! "
        )
        |> mes(" You must change your living pattern first. ")
        |> next_page()
        |> mes(" Health is the best. ")

      13 ->
        ctx
        |> mes(
          " Don't you think you are infatuated by outer appearance and gambling with love? You might have to be more careful about it this time. "
        )
        |> next_page()
        |> mes(" Beauty is only skin deep. ")

      14 ->
        ctx |> mes(" Become a pirate of love! It is a simple, yet strong fortune! ")

      15 ->
        ctx
        |> mes(
          " No matter how romantic and beautiful love is, it is not rightful, it is undesirable.. "
        )
        |> mes(" is what this card means. ")
        |> next_page()
        |> mes(" I hope you are not disappointed by the moral of this fortune. ")

      16 ->
        ctx
        |> mes(
          " In the rough sea called the world, only pirates, the outlaws of love, are the law. "
        )
        |> mes(" This card supports strong love. ")
        |> next_page()
        |> mes(" You must overcome it - no matter how strong the wave is. ")

      17 ->
        ctx
        |> mes(" It is a warning not to get involved in false love like pirated editions! ")
        |> mes(" You may have to reconsider your love right now. ")
        |> next_page()
        |> mes(" Illegal copying is not love! ")

      18 ->
        ctx
        |> mes(
          " This is praising the type of love that is always there, yet barely has a form as it does not exist. "
        )
        |> mes(" Are you involved this type of love? ")
        |> next_page()
        |> mes(" Love's form is obscure. ")

      19 ->
        ctx
        |> mes(
          " You must be careful. Love is quietly approaching and spreading poison. Be careful of the poison of love. "
        )
        |> next_page()
        |> mes(" There is no cure for this poison! ")

      20 ->
        ctx
        |> mes(
          " Aren't you already caught in love that you cannot run away from? Look around you. "
        )
        |> mes(" You might be captured inside invisible walls. ")
        |> next_page()
        |> mes(" You have been blinded by love and became a prisoner! Shouldn't you escape? ")

      21 ->
        ctx
        |> mes(
          " This fortune is saying that love is.. approaching wobbly and softly~ and then bam~ embracing it. "
        )
        |> mes(" Very romantic. Hehe. ")
        |> next_page()
        |> mes(" Romance is the best part of love~ ")

      22 ->
        ctx
        |> mes(" This card is warning you to not treat your loved one like a puppet. ")
        |> mes(" You're not doing this, are you? ")
        |> next_page()
        |> mes(" Love is not supposed to be about controlling and restraining~ mm~ ")

      23 ->
        ctx
        |> mes(
          " Dolls understand a human's heart more than a human. Try treating your loved one as they were a doll. "
        )
        |> next_page()
        |> mes(" Your loved one can't be worse than a doll, can they? ")

      24 ->
        ctx
        |> mes(
          " you are afraid to look into a doll's eyes, that is because there is a dark shadow covering your love. "
        )
        |> mes(" Rid yourselves of that shadow. Then the doll will smile as well. ")
        |> next_page()
        |> mes(" That is what love is. ")

      25 ->
        ctx
        |> mes(
          " Dolls become accustomed to the owner the more they are handled. Give your doll more attention. "
        )
        |> mes(" The doll is craving attention. A lot of attention. ")
        |> next_page()
        |> mes(" Delicate treatment and attention is the best in love. ")

      26 ->
        ctx
        |> mes(
          " Do you fear the snake hair of a Medusa? However, love cannot be achieved with fear. "
        )
        |> mes(" You must move forward! ")
        |> next_page()
        |> mes(" Love must be pushed forward! ")

      27 ->
        ctx
        |> mes(
          " Warriors that hastily attacked the Medusa all failed, but the one hero that used a mirror succeeded. "
        )
        |> mes(" You cannot succeed in love with brute force. You must use wisdom. ")
        |> next_page()
        |> mes(" Do you understand what I mean young one? ")

      28 ->
        ctx
        |> mes(
          " Must you love the one that has hair of snakes? Reconsider this love and think about it earnestly. "
        )
        |> next_page()
        |> mes(
          " What do you think? Isn't this a great opportunity to ponder about the relationship. "
        )

      29 ->
        ctx
        |> mes(
          " It is a hint saying that a strong hairstyle is the key to turning over the situation. Change your hairstyle! "
        )
        |> next_page()
        |> mes(" Fashion is in the hands of those who are ahead! ")

      30 ->
        ctx
        |> mes(
          " Love must have two things: great strength and the will to live. Have you thought about whether or not you can overcome this with your current self? "
        )
        |> next_page()
        |> mes(" Know love and know thyself! ")

      31 ->
        ctx
        |> mes(" A scythe may seem burdensome but a strong Baphomet can freely use it. ")
        |> mes(
          " It is the same concept. you are ready, any type of love is possible. There is no such thing as impossible. "
        )
        |> next_page()
        |> mes(" Love requires preparation as well! ")

      32 ->
        ctx
        |> mes(
          " Love must have two things: great strength and the will to live. Have you thought about whether or not you can overcome this with your current self? "
        )
        |> next_page()
        |> mes(" Know love and know thyself! ")

      33 ->
        ctx
        |> mes(
          " There are those who are born, destined to run into this wall, an obstacle. Your love seems to have reached that wall.. It must be hard. "
        )
        |> next_page()
        |> mes(" What a pity. ")

      34 ->
        ctx
        |> mes(
          " This Baphomet looks as it is having a hard time. The person must be exhausted even it may not seem so. "
        )
        |> next_page()
        |> mes(" Approach then with affection. ")

      35 ->
        ctx
        |> mes(" Can't you hear the cry of the card? It is suffering. Love is like that.. ")
        |> next_page()
        |> mes(" So don't be upset about it! ")

      36 ->
        ctx
        |> mes(
          " Your love right now is so bored that it is yawning. How about trying something fresh and new? "
        )
        |> next_page()
        |> mes(" Try changing your dating style. ")

      37 ->
        ctx
        |> mes(
          " Deep sleep brings happiness and dreams. I think what you need right now is sleep. "
        )
        |> next_page()
        |> mes(" Get some sleep. ")

      38 ->
        ctx
        |> mes(" I feel some sort of emptiness.. Maybe there is a gap in your love? ")
        |> next_page()
        |> mes(" Take a close look. ")

      39 ->
        ctx
        |> mes(
          " Even a traditional beauty can seem cold to others. Try looking at your loved one from a different point of view. "
        )
        |> next_page()
        |> mes(
          " Look at love from a different perspective. You never know when you'll be able to discover something. "
        )

      40 ->
        ctx
        |> mes(
          " They may seem dreary and ominous but their attire is spotless. They show devotion to the other. "
        )
        |> mes(
          " Even though you are not satisfied with your love right now, take a look at their attire. "
        )
        |> next_page()
        |> mes(" it is carefully worn, their heart for you can be seen in it as well.. ")

      41 ->
        ctx
        |> mes(
          " There is a person you must not deal with thoughtlessly nearby. Don't say or do anything carelessly. You must be careful when dealing with this person. "
        )
        |> next_page()
        |> mes(" Bear that in mind. ")

      42 ->
        ctx
        |> mes(
          " Even the wind blows and the trail of her clothes flutter, her posture never changes. Loving a person with that type of heart will bring goodwill and happiness. "
        )
        |> next_page()
        |> mes(" Keep a righteous heart and mind. ")

      43 ->
        ctx
        |> mes(
          " That lightens and attacks with a pickaxe! You must aggressively move forward. What do you think? Your fortune is a good one. "
        )
        |> next_page()
        |> mes(" Is your heart ready young one? ")

      44 ->
        ctx
        |> mes(" The card only shows gaunt bones, but notice how it has all the necessary tools?")
        |> mes(
          " Even though your love right now may seem as there is nothing to it, it has everything you need. "
        )
        |> next_page()
        |> mes(" Don't get too greedy about things. ")

      45 ->
        ctx
        |> mes(
          " It has a lantern on its back and even in its hand.. it believes one light is insufficient. "
        )
        |> mes(
          " you are only shining one type of light to your loved one, shining another might help. "
        )
        |> next_page()
        |> mes(" They might be feeling that one is not enough. ")

      46 ->
        ctx
        |> mes(
          " You know the smile of Mona Lisa.. Perhaps the person you are looking at has the same expression? "
        )
        |> next_page()
        |> mes(" Don't try to gaze straight them. Make an effort to approach them. ")

      47 ->
        ctx
        |> mes(
          " A knight on a horse is a fantasy in every person's heart. Make it so that this fantasy becomes real. "
        )
        |> next_page()
        |> mes(" Then there will surely be progress. ")

      48 ->
        ctx
        |> mes(
          " Is that soldier waiting to attack? I can feel great tension between the horse and knight. "
        )
        |> mes(" Don't run forward carelessly. Raise your sword and wait for your chance. ")
        |> next_page()
        |> mes(
          " This means now is a time to wait. How about it, would you like to wait a while? "
        )

      49 ->
        ctx
        |> mes(
          " He is falling asleep awaiting a battle. Is it because he is laid back, or simply pathetic? Depends on the situation I suppose. "
        )
        |> mes(" But you've got to give him credit for his boldness. ")
        |> next_page()
        |> mes(" How about becoming a brave warrior in the battle of love? ")

      50 ->
        ctx
        |> mes(
          " Very favorable. It's to a point that I can feel strong energy from the card. I will give some of this energy to you. "
        )
        |> next_page()
        |> mes(" Devote that energy to love..! ")

      51 ->
        ctx
        |> mes(
          " What does the god of death have to say about love? It is something ominous for sure. "
        )
        |> next_page()
        |> mes(" I think it is trying to give a warning. Be careful. ")

      52 ->
        ctx
        |> mes(
          " Hmm. How about giving a cute puppy as a gift? One with a round nose. Then they will surely be happy. "
        )
        |> next_page()
        |> mes(" But can't help it they don't like puppies. ")

      53 ->
        ctx
        |> mes(
          " I can tell what it was doing from the way it is crying while holding an axe with blood. It is deeply wounded by love. "
        )
        |> next_page()
        |> mes(" that wound isn't cured soon, it will become as Anubis wanted. ")

      54 ->
        ctx
        |> mes(
          " The pattern of the clothes symbolizes a warning. It is saying to be careful of love. "
        )
        |> next_page()
        |> mes("Be cautious. ")

      55 ->
        ctx
        |> mes(" He is a warning you not to drool over someone else. ")
        |> next_page()
        |> mes(" That's bad! You will be punished! ")

      56 ->
        ctx
        |> mes(
          " Who is he so fiercly gazing at with those grand muscles? He is looking at someone else for sure. "
        )
        |> next_page()
        |> mes(" Don't get sidetracked and look elsewhere! You will be cursed! ")

      57 ->
        ctx
        |> mes(" Strengthen your body and observe the target. That is the step to success. ")
        |> next_page()
        |> mes(
          " you want love as well, why don't you take the card's advice and prepare yourself first? "
        )

      58 ->
        ctx
        |> mes(
          " His navel is very pretty. You have to meet someone with that type of navel to be happy. "
        )
        |> next_page()
        |> mes(" Ok? Keep that in mind~ ")

      59 ->
        ctx
        |> mes(" You'll get hurt you mess around. This card is giving you a piece of advice. ")
        |> next_page()
        |> mes(
          " You did something wrong to your loved one, didn't you? Make an effort to make up for it~! "
        )

      60 ->
        ctx
        |> mes(
          " From the way he is massaging its back because of a shoulder cramp, maybe your love is seeking someone to massage them. Love starts from little thoughts."
        )
        |> next_page()
        |> mes(" Next time you meet them, give them a massage. Start with the little things. ")

      61 ->
        ctx
        |> mes(
          " His expression is in awe. When encountering an absurd incident, his face and expression becomes peculiarly distorted. "
        )
        |> mes(" I think the one you are looking towards has that type of expression. ")
        |> next_page()
        |> mes(" Did you do something absurd to that person? Are you sure? Think about it~ ")

      62 ->
        ctx |> mes(" the lover does something wrong he pokes them with a needle. How scary.. ")

      63 ->
        ctx
        |> mes(
          " A person's heart is like this card. you flip it over nobody can tell what is behind it. Try turning the person's card over. "
        )
        |> next_page()
        |> mes(" You must approach their true heart. Understand? ")

      64 ->
        ctx
        |> mes(" Jokers are sly, but that is just because it is their habit. ")
        |> mes(
          " The reason the person may seem capricious or cunning is partially because they are born like that. "
        )
        |> next_page()
        |> mes(
          " Will you be able to approach them regardless? To do so, you must prepare you heart.. mm.. "
        )

      65 ->
        ctx
        |> mes(
          " The joker can't use any of his strength because he is tied to a card. Perhaps the person is caught in something and can't show their true merit? "
        )
        |> next_page()
        |> mes(
          " you love them, free them from the chains tying them down.. That is consideration.. and love "
        )

      66 ->
        ctx
        |> mes(
          " Don't get fooled by tricks. They are a person, too. They know how to lie once in a while. Search for the trick calmly and carefully. "
        )
        |> next_page()
        |> mes(" And then search for a different route. That is the wise decision. ")

      67 ->
        ctx
        |> mes(
          " It is saying that daring action is necessary, such as that of the Hode that strikes up from the sand. "
        )
        |> next_page()
        |> mes(
          " Maybe you are discouraged a little too much right now. Be brave and daring young one. "
        )

      68 ->
        ctx
        |> mes(
          " Seeing that the Hode spits out sand to those who bother them, you must have done something to bother the person somehow. "
        )
        |> next_page()
        |> mes(" Maybe you are being troublesome? Make an effort to relax a little more. ")

      69 ->
        ctx
        |> mes(
          " The Hode has a very strong will to live. It is to survive in the forest. It is suggesting dating with that kind of will."
        )
        |> next_page()
        |> mes(" Hmm, try love with more spirit. You will get good results. ")

      70 ->
        ctx
        |> mes(
          " Ah.. there is a noble person up north. North it is. This direction will never change. "
        )
        |> next_page()
        |> mes(" Trust me and go for it. ")

      71 ->
        ctx
        |> mes(
          " A walking bull is rare. The person you are looking towards is that rare. Don't let go of them. You may never see them again.. "
        )
        |> next_page()
        |> mes(" The card is saying this. ")

      72 ->
        ctx
        |> mes(
          " Can you see the strong muscles that even arrows cannot pierce? The person is like that, too. "
        )
        |> next_page()
        |> mes(" To attack with love.. you will need a stronger attack.. Mmm.. ")

      73 ->
        ctx
        |> mes(
          " The scariest thing is not the hammer nor horn. It is the massive legs that support its heavy weight. Nobody can survive a hit by those legs. The person is also probably hiding the most dangerous part. "
        )
        |> next_page()
        |> mes(
          " You must love but be careful at the same time. You never know when you will be hit by the hind legs. "
        )

      74 ->
        ctx
        |> mes(
          " No matter how fearful the bull may be, it has a nose ring, it has already been tamed by humans. No matter how astonishing that person may be, taming is your responsibility. "
        )
        |> next_page()
        |> mes(" Approach them with more sincerity and consideration. ")
    end
  end

  defp wealth(ctx) do
    ctx =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(" Ooh... something about your fortune is starting to show... ")
      |> next()

    roll = Enum.random(1..73)

    ctx
    |> cutin(wealth_card(roll), 4)
    |> mes("[Lhimetorra]")
    |> wealth_prediction(roll)
    |> next_page()
    |> mes(" Most people are curious about money. ")
    |> mes(
      " It is a very humanly and common curiosity. Cards are very stingy about fortunes regarding wealth. "
    )
    |> next()
    |> cutin("", 255)
    |> mes("[Lhimetorra]")
    |> mes(
      " Therefore, getting a fortune like this is considered being lucky. Use this fortune to prosper. "
    )
    |> close()
  end

  defp wealth_card(roll) do
    cond do
      roll < 5 -> "가이아스카드"
      roll < 10 -> "더스티네스카드"
      roll < 13 -> "드라큐라카드"
      roll < 16 -> "드레이크카드"
      roll < 20 -> "마리나카드"
      roll < 24 -> "마리오네트카드"
      roll < 29 -> "메두사카드"
      roll < 33 -> "바포메트카드"
      roll < 37 -> "샌드맨카드"
      roll < 41 -> "소희카드"
      roll < 45 -> "스켈워커카드"
      roll < 50 -> "스켈나이트카드"
      roll < 54 -> "아누비스카드"
      roll < 58 -> "오크로드카드"
      roll < 62 -> "잭카드"
      roll < 66 -> "조커카드"
      roll < 70 -> "호드카드"
      true -> "황소카드"
    end
  end

  defp wealth_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(
          " You must work hard to become wealthy. Don't think of other things.. Focus on and put effort into achieving your goals. "
        )
        |> next_page()
        |> mes(" Then good luck and try your best. ")

      2 ->
        ctx
        |> mes(
          " Something very rare may come your way. A gold mine has been the dream of many since ancient times. You have a gold mine right in front of you. "
        )
        |> next_page()
        |> mes(
          " All in all, a big fortune is right in front of your eyes. I'll be looking forward to it. "
        )

      3 ->
        ctx
        |> mes(
          " In the stomach pocket, there must be a secret treasure. There may be something in your pocket as well. "
        )
        |> next_page()
        |> mes(
          " Are you hiding things from other people? You should get rid of them. They may bring bad luck. "
        )

      4 ->
        ctx
        |> mes(
          " The card says that you should not be too greedy, for that may cause you to dig your own grave. "
        )
        |> next_page()
        |> mes(" You may not feel good about it, but you should accept the card's advice..! ")

      5 ->
        ctx
        |> mes(
          " Did you know that a moth's wings has infinite amounts of powder on it? A moth symbolizes wealth in the sense that it can gather wealth just as the powder on its wings. "
        )
        |> next_page()
        |> mes(" Young one, you will gather much wealth. ")

      6 ->
        ctx
        |> mes(
          " You must work hard to become wealthy. Don't think of other things. Simply focusing on your goals putting effort into it will help. "
        )
        |> next_page()
        |> mes(" Good luck and try your best. ")

      7 ->
        ctx
        |> mes(
          " There is a common saying that when a moth flaps its wings, wealth will fly away as well. It's not a very good sign. "
        )
        |> next_page()
        |> mes(" Be careful not to lose your assets. Take good care of your wallet. ")

      8 ->
        ctx
        |> mes(" Dustiness teeth are very strong. This means.. ")
        |> next_page()
        |> mes(" Your tooth will become a gold tooth?! ")

      9 ->
        ctx
        |> mes(
          " When a dustiness flies around, a big expense comes up. You may need to spend some money soon. "
        )
        |> next_page()
        |> mes(" You might want to set up a budget to prepare for this expense. ")

      10 ->
        ctx
        |> mes(
          " Dracula brings in money. Maybe it is the moral influence from when it was a count. It is expensive to be a vampire, but I've never seen a poor one before. "
        )
        |> next_page()
        |> mes(" You don't need to worry about money. ")

      11 ->
        ctx
        |> mes(
          " To Dracula, money is not important. Blood is more valuable. To you, money must not be that important. You don't need to be concerned about money. "
        )
        |> next_page()
        |> mes(" How about it? Try being a little more casual about money. ")

      12 ->
        ctx
        |> mes(" Dracula mocks human's money. To him it is worthless. ")
        |> next_page()
        |> mes(" You should not be so concerned about money and assets, too. ")

      13 ->
        ctx
        |> mes(
          " No matter what, stealing is wrong! Even a Drake blesses you in the name of pirates! Stealing is forbidden! "
        )
        |> next_page()
        |> mes(" Noooooooo stealing! ")

      14 ->
        ctx
        |> mes(
          " You will gather good fortune in a secretive and peculiar way.. Although, there seems to be shadows over some parts of your life. "
        )
        |> next_page()
        |> mes(" It's an uneasy fortune. Are you ready? ")

      15 ->
        ctx
        |> mes(
          " The reason pirates indulge in others assets in the vast rough ocean, is because it is the only way to let the people of the land know of their existence. "
        )
        |> next_page()
        |> mes(
          " But those who live on land do not need to do so. Don't look over other people's belongings. It is the advice of a pirate. "
        )

      16 ->
        ctx
        |> mes(
          " Marina prefers clean funds. It hates suspicious money. Your possessions should be clean as well. "
        )
        |> next_page()
        |> mes(" Why? The Marina might get rid of it all. ")

      17 ->
        ctx
        |> mes(
          " The Marina gathers money quietly, little by little, and freely roaming at the same time. That's the real way to make money. The Marina is suggesting this method to you. "
        )
        |> next_page()
        |> mes(" You should take a shot at it. You've got nothing to lose. ")

      18 ->
        ctx
        |> mes(
          " The Marina is not interested in money. The card suggests that you will resemble these traits as well. You will enjoy life apart from money. "
        )
        |> next_page()
        |> mes(" That's the fortune from a Marina card. ")

      19 ->
        ctx
        |> mes(" You will gather money swiftly and quietly, then boom~ blow it all at once. ")
        |> next_page()
        |> mes(" Very witty, hoho. ")

      20 ->
        ctx
        |> mes(
          " The Marionette treasures art over wealth. Bear that in mind. Honor over assets. "
        )
        |> next_page()
        |> mes(" What an important lesson.. Mmm... ")

      21 ->
        ctx
        |> mes(" The Marionette likes shiny money. Not dull money, but the shiny kind. ")
        |> next_page()
        |> mes(" Anyways, search for that type of money. ")

      22 ->
        ctx
        |> mes(
          " The Marionette requires lots of money. Its expenditures are enormous. You must have many expenditures ahead of you. "
        )
        |> next_page()
        |> mes(" A gloomy fortune. How about being cautious? ")

      23 ->
        ctx
        |> mes(
          " The Marionette uses a lot of money. There is someone around you that is like that, too. "
        )
        |> next_page()
        |> mes(" There is a person like that for sure. You should watch out. ")

      24 ->
        ctx
        |> mes(
          " The hair of the Medusa symbolizes the amount of wealth. Seems as something good will happen to you, young one. "
        )
        |> next_page()
        |> mes(" You can look forward to it. ")

      25 ->
        ctx
        |> mes(
          " The hair of the Medusa are all snakes. Snakes symbolize greed and slyness. When gathering things, it seems as a cunning force will join you. It's not exactly a bright sign.. "
        )
        |> next_page()
        |> mes(" But you surely will get money. Hmm.. ")

      26 ->
        ctx
        |> mes(
          " The Medusa is strongly recommending saving. This card is telling you to save. It says to put many savings accounts in your hair and make yourself resemble its head shape. "
        )
        |> next_page()
        |> mes(" That is what it believes to be wealth. Oooh! ")

      27 ->
        ctx

      28 ->
        ctx
        |> mes(
          " The Medusa does not enjoy playing with money. you are attempting to use money other than the way it should be used, you should stop. Why? "
        )
        |> next_page()
        |> mes(" Because there can be a curse of the Medusa. ")

      29 ->
        ctx
        |> mes(
          " The great strength of the Baphomet brings in fortune. It seems as you will be able to gather much wealth with the aid of the Baphomet's force! "
        )
        |> next_page()
        |> mes(" It's a good sign! Congratulations! ")

      30 ->
        ctx
        |> mes(
          " The scythe of the Baphomet means a strong tool to gather wealth. you have a strong tool like his, it should be easy to gather wealth. "
        )
        |> next_page()
        |> mes(
          " What the Baphomet is trying to say is, find a mean that can help you like his tool. "
        )

      31 ->
        ctx
        |> mes(
          " How about getting involved in raising cattle? It seems like you can gather much wealth through it. "
        )

      32 ->
        ctx
        |> mes(
          " The Baphomet would like a tribute. He is saying that you do, he will return great benefits. "
        )
        |> next_page()
        |> mes(" So try offering a part of your assets to the Baphomet. ")

      33 ->
        ctx
        |> mes(
          " The Sandman cries with sadness when money comes up. It is sad because money does not possess love or affection. "
        )
        |> next_page()
        |> mes(" I wonder the meaning of money will slowly disappear from your life as well. ")

      34 ->
        ctx
        |> mes(
          " The Sandman is screaming because it saw too much money. It saw the money in the hands of your future. I wonder what all that money is? "
        )
        |> next_page()
        |> mes(" I wonder.. Aren't you curious? ")

      35 ->
        ctx
        |> mes(
          " The Sandman's body is empty inside. Your wallet seems to be emtpy, too. You should save up some money. "
        )
        |> next_page()
        |> mes(
          " The Sandman likes to save, too. Even a monster likes to save, but when a human doesn't... "
        )

      36 ->
        ctx
        |> mes(
          " Money is like sand. Even you save it, once the wind blows, it disappears. This card shows the emptiness of money. "
        )
        |> next_page()
        |> mes(" Indeed, money is futile. ")

      37 ->
        ctx
        |> mes(
          " Sohee is wearing a fine article. To wear something like that, you would need plenty of money. Do you know what the secret is? Sohee saved very much when she was once alive. "
        )
        |> next_page()
        |> mes(" So you should start saving, too. ")

      38 ->
        ctx
        |> mes(
          " Sohee hates misers. She believes she has become like that because of a miser. Don't be stingy in front of Sohee! "
        )
        |> next_page()
        |> mes(
          " That type of stinginess will spite other people. Use money when it is necessary. "
        )

      39 ->
        ctx
        |> mes(
          " Sohee dislikes the wealthy. They try to gather money, but never use it for others. you don't want to be cursed by Sohee, you need to learn how to be generous with money. "
        )
        |> next_page()
        |> mes(
          " So you have malicious desires, forget them. An ill heart easily gathers misfortune. "
        )

      40 ->
        ctx
        |> mes(
          " Sohee likes foreign money. They are cute and pretty. you have foreign currency, Sohee will love you. "
        )
        |> next_page()
        |> mes(" Keep an eye out for foreign currency. It will bring you luck. ")

      41 ->
        ctx
        |> mes(
          " Those who work hard will gather great fortune. The Skeleton says diligent work will help greatly in gathering wealth. "
        )
        |> next_page()
        |> mes(" Hmm~ a ghost is saying strange things. ")

      42 ->
        ctx
        |> mes(
          " Its youth is gone after a lifetime of chasing after gold. It became a monster with only bones left. No matter how much you like money and your work, look after your life as well. "
        )
        |> next_page()
        |> mes(" There is much more to life than wealth. ")

      43 ->
        ctx
        |> mes(
          " To become rich, you must work hard as you became a skeleton. The Skeleton is saying to work hard until you become a skeleton. "
        )
        |> next_page()
        |> mes(" Then not only the Skeleton, but many people will repay you greatly. ")

      44 ->
        ctx
        |> mes(" The Skeleton says that you can make money by going north. Go north. ")
        |> next_page()
        |> mes(" There must be great fortune in that direction. ")

      45 ->
        ctx
        |> mes(
          " A knight is a job that requires a lot of money. A hint of a big expense. You might want to tighten your belt. "
        )
        |> next_page()
        |> mes(" That is, you don't want go to bankrupt. ")

      46 ->
        ctx
        |> mes(
          " Knights do not fight for money. they did, they would be a mercenary. A knight reaches for something higher. What the knight wants to tell you is the way to live. "
        )
        |> next_page()
        |> mes(" Set a goal higher than money and wealth. Do you understand, young one? ")

      47 ->
        ctx
        |> mes(
          " A knight values honor more than fortune. They consider discussing wealth itself dirty not worthy. How would you be able to ask such a knight a fortune about wealth? "
        )
        |> next_page()
        |> mes(
          " The knight says that a new road of life will open once you look away from fortune. "
        )

      48 ->
        ctx
        |> mes(
          " You need to think of an ideal more noble than money. The fortune the knight suggests is this: Knights never speak of ways to make money. "
        )
        |> next_page()
        |> mes(
          " Compared to life, they believe money is foolish. The knight would like to understand these ideas of life. "
        )

      49 ->
        ctx
        |> mes(
          " Working hard is the only way to gather wealth; don't get sidetracked and put effort into working will help your fortune. "
        )
        |> next_page()
        |> mes(" So do your best. ")

      50 ->
        ctx
        |> mes(
          " What does the god of death have to say about wealth? It is surely a bad omen. It is trying to warn something. "
        )
        |> next_page()
        |> mes(" Be careful. It is the word of the god of death. ")

      51 ->
        ctx
        |> mes(
          " The Anubis is very interested in the sacrifices offered. The offerings he likes are youth and effort. "
        )
        |> next_page()
        |> mes(" you offer these two things, the Anubis says he will bring you wealth. ")

      52 ->
        ctx
        |> mes(
          " The Anubis is giving a warning of the west. There is a being there that can break away your wealth. "
        )
        |> next_page()
        |> mes(" you want to protect your assets, beware of the west. ")

      53 ->
        ctx
        |> mes(
          " The Anubis hates those who try to gather money for his death. He believes it's a waste of money. Don't make the mistake of gathering money for death. "
        )
        |> next_page()
        |> mes(" This is the true advice of a Anubis. ")

      54 ->
        ctx
        |> mes(
          " The Orc Lord possesses much wealth. It's because of greed. Greed is essential in collecting money. The desire and greediness to make money is not something to be ashamed about. Be diligent and go make money. "
        )
        |> next_page()
        |> mes(" But, too much greed is forbidden. ")

      55 ->
        ctx
        |> mes(
          " The Orc Lord starts drooling about anything involving money. He targets anybody with money. "
        )
        |> next_page()
        |> mes(" Therefore, don't speak of money to the Orc Lord. ")
        |> next_page()
        |> mes(" Same goes for humans. Be wary of those who are avaricious like the Orc Lord. ")

      56 ->
        ctx
        |> mes(
          " There should be great wealth awaiting in the direction the Orc Lord's horn is pointing. The card is directing towards.. "
        )
        |> next_page()
        |> mes(" The northwest? Would you like to try your luck in that direction? ")

      57 ->
        ctx
        |> mes(
          " The Orc Lord likes gold. Of all the treasures, gold is the best. Closely watch gold. "
        )
        |> next_page()
        |> mes(" Gold is rather peculiar compared to other assets. ")

      58 ->
        ctx
        |> mes(" Jack makes money through jokes. Others' happiness is the key to his wealth. ")
        |> next_page()
        |> mes(" Why don't you learn how to make others happy? It should be of great help. ")

      59 ->
        ctx
        |> mes(" Jack likes fun money. He detests sad and burdensome money. ")
        |> mes(
          " He always says this. Light-hearted and easy money isn't dangerous even it piles up. "
        )
        |> next_page()
        |> mes(" As Jack's advice says, stay closer to light money. It is safer and better. ")

      60 ->
        ctx
        |> mes(
          " Jack thinks of money as a foolish item. But somehow he makes that kind of money. "
        )
        |> mes(" That's why those who are controlled by fools consider the other a fool, too. ")
        |> next_page()
        |> mes(" you don't want to be considered a fool by Jack, don't be controlled by money. ")
        |> mes(" Or else, Jack will attack. ")

      61 ->
        ctx
        |> mes(
          " Jack is asking for money. Don't be stingy about paying those who bring entertainment and fun. "
        )
        |> next_page()
        |> mes(" Then, Jack will reward you in return. ")

      62 ->
        ctx
        |> mes(
          " Do you know what a joker's specialty is? It is tricking others and making money. Be wary of the joker. "
        )
        |> next_page()
        |> mes(
          " Jokers do not exist in one form. They will aim for your money in several different ways. "
        )

      63 ->
        ctx
        |> mes(
          " The Joker says you let him borrow money, he will repay you with more. You're going to refuse, right? But the Joker's temptation does not end after one try. "
        )
        |> mes(" He will linger around you as a neighbor, or a rare item and ask for money. ")
        |> next_page()
        |> mes(" Act wisely! You'll be in trouble you are tricked easily! ")

      64 ->
        ctx
        |> mes(
          " Even a joker asks for change, never give any to him. He will ask for change, then end up ask for a big sum of money. "
        )
        |> mes(
          " Jokers are like that. They have the ability to turn a small mistake into a big calamity. "
        )
        |> next_page()
        |> mes(" That's why you should be more careful about it. ")

      65 ->
        ctx
        |> mes(" There is only one reason a Joker requests money.. to take yours. ")
        |> mes(" His goal is not to become rich. A real foul playful one. ")
        |> next_page()
        |> mes(" But losing money isn't a joke now, is it? You should be careful. ")

      66 ->
        ctx
        |> mes(
          " Hodes do not know about money. They just gobble everything up. But that might be the shortcut to gaining great wealth. "
        )
        |> next_page()
        |> mes(
          " Don't focus too much on money. Just work at it. It's saying that it is the best method. "
        )

      67 ->
        ctx
        |> mes(
          " Hodes do not know anything about money. But they do not forgive those who have an eye on their things. "
        )
        |> mes(
          " Not being greedy and taking care of your share is the wisest way to manage your wealth. "
        )
        |> next_page()
        |> mes(" Indeed, the Hode is right. Do you understand as well? ")

      68 ->
        ctx
        |> mes(
          " The Hode knows nothing about money. But a very rare item drops from a Hode's body. "
        )
        |> mes(" It has a treasure in it without knowing. ")
        |> next_page()
        |> mes(" Take a careful look around you. Treasures are hidden all over. ")

      69 ->
        ctx
        |> mes(
          " Hodes are strong even though they live in the desert. Just because the environment is poor, doesn't mean that you can't gather wealth. "
        )
        |> next_page()
        |> mes(" Don't blame the environment. That excuse is only for whiners. ")

      70 ->
        ctx
        |> mes(
          " Do you know the saying that says those who work like bulls become rich? Working hard is the best way. "
        )
        |> next_page()
        |> mes(" Just like a bull. ")

      71 ->
        ctx
        |> mes(
          " Bulls only know how to work, but the bull itself has a lot to offer. Meat, leather, horn.. "
        )
        |> next_page()
        |> mes(
          " You, too, should look after yourself and not just work. You have many hidden values. "
        )

      72 ->
        ctx
        |> mes(
          " Bulls continue to work even on gloomy days. Then they can gather a lot of things. "
        )
        |> next_page()
        |> mes(" Don't be picky about the days you work. You will be able to make more money. ")

      73 ->
        ctx
        |> mes(
          " Bulls do not like working for money. They are disgruntled when others consider labor as money. "
        )
        |> mes(" Shouldn't you reconsider working against your will just for money? ")
        |> next_page()
        |> mes(" It is a serious problem. It is your life, so ponder about it young one. ")
    end
  end

  defp future(ctx) do
    ctx =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(
        " Future... the card that sees the future is beginning to speak...... Prepare yourself... "
      )
      |> next()

    roll = Enum.random(1..67)

    ctx
    |> cutin(future_card(roll), 4)
    |> mes("[Lhimetorra]")
    |> future_prediction(roll)
    |> next_page()
    |> mes(" Speaking of the future is as dangerous act. ")
    |> mes(
      " Humans may face disaster if speaking of the future carelessly. That's why we ask cards about the future. "
    )
    |> next()
    |> cutin("", 255)
    |> mes("[Lhimetorra]")
    |> mes(
      " Your fortune is a rather good one. There are some in this world who get more horrible fortunes. "
    )
    |> mes(" Use this fortune as a support in your life. Ok? ")
    |> close()
  end

  defp future_card(roll) do
    cond do
      roll < 5 -> "가이아스카드"
      roll < 10 -> "더스티네스카드"
      roll < 13 -> "드라큐라카드"
      roll < 16 -> "드레이크카드"
      roll < 19 -> "마리나카드"
      roll < 23 -> "마리오네트카드"
      roll < 27 -> "메두사카드"
      roll < 31 -> "바포메트카드"
      roll < 35 -> "샌드맨카드"
      roll == 35 -> "소희카드"
      roll < 40 -> "스켈워커카드"
      roll < 44 -> "스켈나이트카드"
      roll < 48 -> "아누비스카드"
      roll < 52 -> "오크로드카드"
      roll < 57 -> "잭카드"
      roll < 61 -> "조커카드"
      roll < 63 or roll == 67 -> "호드카드"
      true -> "황소카드"
    end
  end

  defp future_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(
          " Youth is not eternal. At one point when you wake up, you realize you are already a middle-aged worker. "
        )
        |> mes(" Even reminiscing about the past over a cup of coffee can't bring back time. ")
        |> next_page()
        |> mes(" Treasure the present.. is what the card is saying. ")

      2 ->
        ctx
        |> mes(
          " This fortune is foreshadowing that you will become a strong and healthy worker in the future. "
        )
        |> mes(" Not a normal worker, but one that has great strength and might.. ")
        |> next_page()
        |> mes(" You should prepare for your future. ")

      3 ->
        ctx
        |> mes(
          " Smoking in a mine is an imprudent, life-threatening thing to do. You are wasting your precious life with that kind of behavior. "
        )
        |> next_page()
        |> mes(" Act with a little more wisdom for your future. ")

      4 ->
        ctx
        |> mes(
          " You may be shoveling in the future. In a dark dark place, shoveling that requires great strength. You must be careful young one. "
        )
        |> next_page()
        |> mes(" This type of fortune is never wrong. ")

      5 ->
        ctx
        |> mes(
          " The moth is used when it is a caterpillar and ignored after it becomes a moth, by humans. "
        )
        |> mes(" Which is better? ")
        |> next_page()
        |> mes(" Check to see if there is an aspect of your life that is like the moth. ")

      6 ->
        ctx
        |> mes(
          " The moth flies around without worrying about the future. It is telling you to fly freely rather than getting anxious about the future.. "
        )
        |> next_page()
        |> mes(" This is the fortune from this card. ")

      7 ->
        ctx
        |> mes(" Dustiness' teeth are very strong. This means... ")
        |> next_page()
        |> mes(" To live the future with strong teeth?! ")

      8 ->
        ctx
        |> mes(
          " The moth says that this is not a time to think about wealth and prosperity. It says that someone important has appeared near you. "
        )
        |> next_page()
        |> mes(" Any ideas who that may be? ")

      9 ->
        ctx
        |> mes(
          " Dustiness symbolizes a hazy future. It is similar to your mind right now. It says it is obvious. "
        )
        |> mes(" It says that there is no set path in the future. Isn't a relief in a way? ")
        |> next_page()
        |> mes(" It is not good nor bad, so there is always room for new possibilities. ")

      10 ->
        ctx
        |> mes(" Sometime in your future, a future like Dracula awaits you. ")
        |> next_page()
        |> mes(
          " If you hope for that type of future, it is no problem, but you should be careful nonetheless. "
        )

      11 ->
        ctx
        |> mes(
          " If the condition is just right, vampires can live forever. But, when that perfect condition is disrupted, they meet a tragic end. "
        )
        |> next_page()
        |> mes(
          " This means that if you go after fame and eternal life, tragedy awaits you in the end. They are not the important things in life. "
        )

      12 ->
        ctx
        |> mes(
          " The Dracula says to be true to the present. Indeed, thinking and being true to the present is much more important than trying to figure out your future. "
        )
        |> next_page()
        |> mes(" Unfortunately, I agree with it young one. ")

      13 ->
        ctx
        |> mes(
          " Pirates do not have a future. That doesn't mean you do not have one. But.. you simply need to make more prudent decisions. "
        )
        |> next_page()
        |> mes(" How about changing your lifestyle? That's what this means. ")

      14 ->
        ctx
        |> mes(
          " In this world, being a pirate out in the rough seas is very dangerous. But, they do not regret their decisions. "
        )
        |> next_page()
        |> mes(
          " Because they find their meaning of life in the process. Young one, how about searching for the meaning of your life? "
        )

      15 ->
        ctx
        |> mes(
          " Pirates are remembered as pirates even after they pass away. A person's name is beyond the matter of life and death. "
        )
        |> next_page()
        |> mes(" You should live with that aspect in mind.")

      16 ->
        ctx
        |> mes(
          " The Marina does not think of its future.. But I can tell you one thing. Survival. The Marina only thinks about survival and life. "
        )
        |> next_page()
        |> mes(" You.. no, all of us should learn and do the same. ")

      17 ->
        ctx
        |> mes(
          " The Marina doesn't think of its future.. but I can tell you one thing. Freedom. The Marina swims freely. "
        )
        |> next_page()
        |> mes(" How about living like that, too? ")

      18 ->
        ctx
        |> mes(
          " Leave your future to the Marina. The Marina treasures its precious ocean. The sea will be of great significance in your future, too. "
        )
        |> next_page()
        |> mes(" A fisherman? Oceanographer? Pirate? Although I do not know which job it is... ")

      19 ->
        ctx
        |> mes(
          " A Marionette is a Marionette forever. Its past and future never changes. Its present is its future. Don't you think it is rather sad? "
        )
        |> next_page()
        |> mes(" But that could also be a good thing. This is the meaning of a Marionette. ")

      20 ->
        ctx
        |> mes(" A Marionette is restrained but it has hope that it will be freed one day. ")
        |> next_page()
        |> mes(" Very nice. This fortune signifies 'hope'. ")

      21 ->
        ctx
        |> mes(
          " The eyes of a Marionette symbolize 'challenge.' Challenge will mean a lot in your future. "
        )
        |> next_page()
        |> mes(" ...to the point where that challenge will change your life. ")

      22 ->
        ctx
        |> mes(
          " The Marionette believes the present is more important than the future. Basically, asking about the future is pointless. "
        )
        |> next_page()
        |> mes(
          " The Marionette devotes everything into the present. It suggests that type of attitude to you, too. "
        )

      23 ->
        ctx
        |> mes(
          " The Medusa symbolizes the absolute one who accepts everyone's challenge. Your future will be in a position that is challenged by many. "
        )
        |> next_page()
        |> mes(" It could be good and bad. It is also a very tiring position. ")

      24 ->
        ctx
        |> mes(
          " The Medusa symbolizes the absolute one who accepts everyone's challenge. Your future must be filled with challenges! "
        )
        |> next_page()
        |> mes(
          " Always challenge others! It is alright to fail, since challenge itself will become life. "
        )

      25 ->
        ctx
        |> mes(
          " The Medusa says that there will be great chaos in the future. Chaos... I'm not sure what type of chaos it means, but it is definitely something that has never happened before. "
        )
        |> next_page()
        |> mes(" There is something that you must fight.. and win, in your future. ")

      26 ->
        ctx
        |> mes(
          " The hair of the Medusa are sticking up. It is nervous about the big change that is going to happen. A change that even makes the scary Medusa worried. "
        )
        |> next_page()
        |> mes(" How about preparing yourself as well? ")

      27 ->
        ctx
        |> mes(
          " The Baphomet doesn't care about a human's future. They simply observe quietly. Hmm... It seems like it has nothing to say about your future as well... "
        )
        |> next_page()
        |> mes(" It has an unconcerned expression. ")

      28 ->
        ctx
        |> mes(
          " The scythe the Baphomet is holding signifies the strong will to conquer the future. "
        )
        |> mes(" What you need is not someone else's help or wisdom, but strong willpower. ")
        |> next_page()
        |> mes(
          " Once you have that type of willpower, the road to the future will be very broad and promising. "
        )

      29 ->
        ctx
        |> mes(
          " The Baphomet says that humans have no future. It says that their greed and selfishness shows no hope. "
        )
        |> mes(" The future will only open to those that go beyond human's greed. ")
        |> next_page()
        |> mes(" The card expects something like that from you. ")

      30 ->
        ctx
        |> mes(
          " The Baphomet is facing the future. No matter how much effort you put in, without an eye that looks towards the future, it is pointless. "
        )
        |> mes(" The Baphomet is telling you to look towards the future. ")
        |> next_page()
        |> mes(" To know your position right now and where to aim in the future. ")

      31 ->
        ctx
        |> mes(
          " A sand's future is simply sand. Not a rock, nor mud. Some things just don't change young one. "
        )
        |> next_page()
        |> mes(" What the Sandman card is trying to say is to treasure your present self. ")

      32 ->
        ctx
        |> mes(
          " A sand dune changes its shape even after a day. The Sandman card is speaking of a future with many changes. "
        )
        |> next_page()
        |> mes(
          " It says not to be too caught up with the present, because the future is always changing. "
        )

      33 ->
        ctx
        |> mes(" You will have a son in the future. Hmm? What'd you say? No plans for a baby? ")
        |> next_page()
        |> mes(
          " That's why it is the future. Unexpected things happen every once in a while in the future. Lala~ "
        )

      34 ->
        ctx
        |> mes(
          " There are rare and precious treasures in the sand. The Sandman says that in the vast sand of the world, a treasure, will be discovered. That treasure is you young one."
        )
        |> next_page()
        |> mes(" Hmm... Expecting a lot. Hehe~ ")

      35 ->
        ctx
        |> mes(
          " Do you know what a Sohee thinks the most pitiful thing is? The future. It is because she was not able to live her future. "
        )
        |> mes(
          " That is why you cannot bring up the subject of future in front of Sohee. I'm very sorry I cannot help. "
        )
        |> next_page()
        |> mes(
          " But isn't it better than a curse. Just think of it as that and forget about it. "
        )

      36 ->
        ctx
        |> mes(" Even in darkness you will shine for your goal. ")
        |> mes(
          " The Skeleton is encouraging you to not lose your light even in a life in dark and damp places. "
        )
        |> next_page()
        |> mes(" You must feel good, getting a word of encouragement from the Skeleton. Lala~ ")

      37 ->
        ctx
        |> mes(
          " The story I heard from the skeleton goes like this. I am the king of the future. What in the world is that supposed to mean? "
        )
        |> next_page()
        |> mes(
          " I don't know. Maybe it is saying that a scrawny person will do something great in the future? "
        )

      38 ->
        ctx
        |> mes(
          " If you want to do something great in the future, you must express your thankfulness to the Skeleton. "
        )
        |> mes(" Then the Skeleton will help you. How do you express your thankfulness? ")
        |> next_page()
        |> mes(" If you see someone that resembles the Skeleton, help them. ")
        |> mes(
          " Then the Skeleton will think that you helped itself and be happy. What a silly monster. Haha. "
        )

      39 ->
        ctx
        |> mes(
          " The Skeleton has the ability to dig where it feels the future, rather than looking into it. "
        )
        |> mes(" It is digging in the east right now. How about it, won't you try going there? ")
        |> next_page()
        |> mes(" Who knows, the key to the future may be lying in the east. ")

      40 ->
        ctx
        |> mes(" A knight's future leads to death. An honorable death on the battlefield. ")
        |> mes(" One cannot live as a knight without being proud of that type of future. ")
        |> next_page()
        |> mes(" The knight wants you to be proud of yourself. ")
        |> mes(" It says what you need is pride. Not honor, wealth, or love.. but pride. ")

      41 ->
        ctx
        |> mes(" A knight commenting about a person's future is very rare. ")
        |> mes(" It says nothing for you in particular. Nothing ominous. ")
        |> next_page()
        |> mes(" It is a very good thing. Means a bright and clear future. Hohoho~ ")

      42 ->
        ctx
        |> mes(" A knight commenting about a person's future is very rare. ")
        |> mes(
          " It says it will say one thing for you. Dark clouds can be seen beyond the clear skies. "
        )
        |> next_page()
        |> mes(
          " You must find out for yourself what those clouds mean. Anyways, you must be careful. "
        )

      43 ->
        ctx
        |> mes(
          " It is necessary to reflect upon the past and present in order to look into the future. This card says to look carefully into your past. "
        )
        |> next_page()
        |> mes(
          " ..with the attitude of reflecting upon yourself. What do you think? Don't you think you lived too much looking into the future? "
        )

      44 ->
        ctx
        |> mes(
          " What does the god of death want to say about the future? It is definitely an ominous sign. "
        )
        |> next_page()
        |> mes(" It is trying to warn something about the future. Be careful. ")

      45 ->
        ctx
        |> mes(
          " The Anubis likes comedy despite people's expectations. It looks forward to comedy. Comedy must be important in the future. "
        )
        |> next_page()
        |> mes(" In your case, it would be wise to grow your sense of humor. ")

      46 ->
        ctx
        |> mes(
          " The Anubis is the god of death, but it expresses more interest in the future than death. "
        )
        |> next_page()
        |> mes(
          " Even the Anubis doesn't think about death, so why should you be thinking about it? Expect a good future young one. "
        )

      47 ->
        ctx
        |> mes(" The Anubis says it has no interest in you. It is a good sign. ")
        |> next_page()
        |> mes(" What can be better than being ignored by the god of death? ")

      48 ->
        ctx
        |> mes(
          " The Orc Lord says that dairy farming will develop in the future. Why don't you invest in it as well? "
        )
        |> next_page()
        |> mes(" A business looking into the future? ")

      49 ->
        ctx
        |> mes(
          " The Orc Lord says you need great strength in the future. Strength that is three, four times greater than now. "
        )
        |> next_page()
        |> mes(" Make yourself stronger in any form. In the future, you will need it. ")

      50 ->
        ctx
        |> mes(
          " The Orc Lord says that love for your companions will become great strength in the future. "
        )
        |> mes(" Your strength is not enough. ")
        |> next_page()
        |> mes(
          " To become a Lord, you will need colleagues. You should take the Orc Lord's advice! "
        )

      51 ->
        ctx
        |> mes(" The Orc Lord is expressing opposition in being too curious about the future. ")
        |> mes(" Pay a little more attention to the present. ")
        |> next_page()
        |> mes(" Respect his opinion young one. You have nothing to lose. ")

      52 ->
        ctx
        |> mes(
          " Jack says something interesting will happen in the future. According to him, the future will be more fun than the present. "
        )
        |> next_page()
        |> mes(" Are you looking forward to it? ")

      53 ->
        ctx
        |> mes(
          " Jack says, in order to prepare for the future, a delightful preparation is necessary. "
        )
        |> mes(
          " Delightful preparation? I don't understand.. I suppose I am too old. Maybe young ones get it.. "
        )
        |> next_page()
        |> mes(" What do you think? Any assumptions? ")

      54 ->
        ctx
        |> mes(" Jack is jealous because a splendid person is headed your way in the future. ")
        |> mes(" I wonder what type of person it is to make that Jack jealous! ")
        |> next_page()
        |> mes(" One thing for sure is that you will be very happy! Congratulations young one! ")

      55 ->
        ctx

      56 ->
        ctx
        |> mes(" Jack says you may be frustrated in the future. ")
        |> mes(
          " He says to overcome the frustration, it is necessary to think of happy thoughts. "
        )
        |> next_page()
        |> mes(" Meaning your future will become a battle between happiness and frustration.. ")

      57 ->
        ctx
        |> mes(
          " The Joker is trying to trick you. This card has all different types of ominous fortunes. "
        )
        |> mes(" He wants to enjoy watching you tremble with anxiety. ")
        |> next_page()
        |> mes(
          " Sadness, failure, darkness, loneliness.. you may feel all of these emotions, but they are not fatal. Don't worry. "
        )

      58 ->
        ctx
        |> mes(" Jokers don't just appear and go away. They come back in the future. ")
        |> mes(" They will seduce you numerous times. ")
        |> next_page()
        |> mes(" So train yourself not to be tempted. ")
        |> mes(" Or else you will face frustration or commit a blunder. ")

      59 ->
        ctx
        |> mes(
          " Do you see the thing that looks like a leaf flying around the Joker? That is the spade mark. "
        )
        |> mes(" Spades means death. Jokers leave those kinds of marks on purpose. ")
        |> next_page()
        |> mes(" Don't get disturbed by the mark of death. It's merely a Joker's joke. ")

      60 ->
        ctx
        |> mes(
          " Joker offers a nice insurance and says to prepare for the future, but most of it is a waste of time. "
        )
        |> next_page()
        |> mes(
          " Don't prepare for the future carelessly. A loose measure is worse than a prepared adventure. "
        )

      61 ->
        ctx
        |> mes(
          " Hodes do not know about tomorrow. But though they are quiet, they endanger other living things. "
        )
        |> mes(" Effort into oneself puts great power into the mere existence of one. ")
        |> next_page()
        |> mes(" Don't forget that you must think about yorsrelf the most. ")

      62 ->
        ctx
        |> mes(" Hodes do not know about tomorrow, but they still know about death. ")
        |> mes(
          " Even though you may be honest and simple, in a time of a crisis, you must be alert. "
        )
        |> next_page()
        |> mes(" Or else you will really be a simple and honest fool. That may be troublesome. ")
        |> next_page()
        |> mes(" Hodes do not ponder about life, but their will to live is very strong.")
        |> mes(" You can gain a lot simply through the will to hold on to life. ")
        |> next_page()
        |> mes(" Be thankful that you are alive. Thankfullness itself should help greatly. ")

      63 ->
        ctx
        |> mes(" Hodes are afraid of crises. You should try not to be afraid of crises either. ")
        |> next_page()
        |> mes(" Don't think of them too much. A crisis is simply a crisis. ")

      64 ->
        ctx
        |> mes(
          " Before, bulls used to be thought of as foolishly honest workers, but these days bulls are great strong fighters. "
        )
        |> next_page()
        |> mes(
          " Finding different sides of oneself is the way to improve. Study about yourself. "
        )

      65 ->
        ctx
        |> mes(" Do bulls leave leather when they pass away? Or was it the tiger? ")
        |> mes(" Anyways, he is jealous of the humans that leave their name in history. ")
        |> next_page()
        |> mes(
          " If you don't leave your name, he may bear hatred against you for wasting your life. "
        )
        |> mes(" So, to not be cursed, make an effort to leave your name in history. ")

      66 ->
        ctx
        |> mes(
          " It might seem funny that a bull will look into the future, but the bull is looking into your future right now. "
        )
        |> mes(" He says your future is mixed with storms and fall weather. ")
        |> next_page()
        |> mes(
          " It may be difficult if you are caught up with one situation. In good times, prepare for the bad, and in bad times look forward to good luck. "
        )

      67 ->
        ctx
        |> mes(
          " The bull thinks of the happiness awaiting in the future, but it doesn't like reduced efficiency because of that happiness. "
        )
        |> next_page()
        |> mes(
          " Even though happiness may be on its way, don't let it affect your work right now. "
        )
        |> mes(" This is the bull's thought and your fortune. ")
    end
  end

  defp warning(ctx) do
    ctx =
      ctx
      |> mes("[Lhimetorra]")
      |> mes(
        " Someone that knows of the dangers you do not, will warn you in the form of cards... so listen carefully-! "
      )
      |> next()

    roll = Enum.random(1..70)

    ctx
    |> cutin(warning_card(roll), 4)
    |> mes("[Lhimetorra]")
    |> warning_prediction(roll)
    |> next_page()
    |> mes(" A warning is always a useful fortune. You can never lose anything. ")
    |> next()
    |> cutin("", 255)
    |> mes("[Lhimetorra]")
    |> mes(" I hope you will be able to avoid misfortune with this warning. Then... ")
    |> close()
  end

  defp warning_card(roll) do
    cond do
      roll < 5 -> "가이아스카드"
      roll < 9 -> "더스티네스카드"
      roll < 13 -> "드라큐라카드"
      roll < 16 -> "드레이크카드"
      roll < 20 -> "마리나카드"
      roll < 24 -> "마리오네트카드"
      roll < 28 -> "메두사카드"
      roll < 32 -> "바포메트카드"
      roll < 36 -> "샌드맨카드"
      roll < 40 -> "소희카드"
      roll < 44 -> "스켈워커카드"
      roll < 48 -> "스켈나이트카드"
      roll < 52 -> "아누비스카드"
      roll < 56 -> "오크로드카드"
      roll < 59 -> "잭카드"
      roll < 63 -> "조커카드"
      roll < 68 -> "호드카드"
      true -> "황소카드"
    end
  end

  defp warning_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(
          " Do you see the forbidden mark on its shoulder? It is telling you to not do something. "
        )
        |> next_page()
        |> mes(
          " If you are thinking of something right now, stop your movement. Or else disaster may be headed your way. "
        )

      2 ->
        ctx
        |> mes(
          " Someone is after you. The person is very strong like the picture. They might be holding grudges against you. "
        )
        |> next_page()
        |> mes(" Look around you. Of course, look for anyone you might have spited.. ")

      3 ->
        ctx
        |> mes(
          " It is saying to be careful not to burn your mustache with a cigarette. When you do something, something is always at risk.. It is probably warning about that. "
        )

      4 ->
        ctx
        |> mes(
          " 'Be careful of shoveling'.. You might get hit by a shovel. Should you be careful around a construction site? "
        )

      5 ->
        ctx
        |> mes(
          " The sound of a moth's wings fluttering means chaos. A chaotic event may occur around you. "
        )
        |> next_page()
        |> mes(" The moth is warning you of this. You should be careful. ")

      6 ->
        ctx
        |> mes(
          " Be aware of the wings. Wings symbolize flight, adventure, and fickleness of a player. "
        )
        |> next_page()
        |> mes(" If a word strikes you, be wary of that. Maybe.. a player? ")

      7 ->
        ctx
        |> mes(
          " The teeth of Dustiness are very strong. This means.. Someone may attempt to bite you with their teeth?! "
        )

      8 ->
        ctx |> mes(" The moth's warning: 'Dangerous!'. A very simple, yet obvious warning. ")

      9 ->
        ctx |> mes(" Dracula says, 'Be careful in the streets at night.' ")

      10 ->
        ctx |> mes(" Dracula says, 'Don't be too picky.' ")

      11 ->
        ctx
        |> mes(
          " Dracula says, 'Brush your teeth 3 times a day.' Make sure you brush your teeth! "
        )

      12 ->
        ctx |> mes(" Dracula says, 'Study the important points first.' Cramming will not work! ")

      13 ->
        ctx
        |> mes(
          " If you see the flag of a pirate, either run or do as they say. Pirates do not give more than one warning. "
        )
        |> next_page()
        |> mes(" It is the same in life. ")

      14 ->
        ctx
        |> mes(
          " Pirates give warnings about many things. But right now, this card is speaking of betrayal. "
        )
        |> next_page()
        |> mes(" To pirates, betrayal means tragic death. Be careful of betrayals. ")

      15 ->
        ctx
        |> mes(
          " The pirate is warning you of your beauty. Don't show off your beauty too much. Pirates are very jealous of appearance, as well. "
        )

      16 ->
        ctx |> mes(" The Marina is warning of a hot stinging poison. Be cautious of poison. ")

      17 ->
        ctx
        |> mes(
          " The Marina is warning about a lazy lifestyle. It says such a lifestyle will lead to something like itself. "
        )

      18 ->
        ctx
        |> mes(
          " The Marina doesn't really think about anything else.. But it will say one thing. Food. The Marina loves food. "
        )
        |> next_page()
        |> mes(
          " Eating is happiness. Same goes for humans as well. Value food and enjoy eating. "
        )

      19 ->
        ctx
        |> mes(
          " The Marina is warning about a big belly. It's not happy because it resembles itself.. How about losing some weight? "
        )

      20 ->
        ctx
        |> mes(
          " The Marionette says that you must not rely on violence and to use a different method. "
        )
        |> mes(" I'm not quite sure, but it may become an important word of advice to you..? ")

      21 ->
        ctx
        |> mes(
          " The Marionette is warning about ominous activities. If you did something recently, you should settle it soon. "
        )
        |> next_page()
        |> mes(" A bad result may come your way. ")

      22 ->
        ctx
        |> mes(
          " The Marionette's eyes are warning about your falsehood. Lies, deceit, fake calculations and actions.. The Marionette is warning about all of them. "
        )
        |> next_page()
        |> mes(
          " This is all for you young one. Therefore, follow this fortune and rid yourself of falsehood. "
        )

      23 ->
        ctx
        |> mes(" The Marionette is emphasizing a proper diet. Don't rely too much on meat. ")
        |> next_page()
        |> mes(" Take the Marionette's advice. She never says anything wrong. Hoho... ")

      24 ->
        ctx
        |> mes(
          " The Medusa punishes those who challenge it without warning. Unexpected punishment. "
        )
        |> next_page()
        |> mes(" That is a Medusa. You should be careful. The warning ended a long time ago. ")

      25 ->
        ctx
        |> mes(
          " The Medusa is warning you to be nice to others, or else it will turn you into stone."
        )
        |> next_page()
        |> mes(" What a rightful Medusa. Hmm... ")

      26 ->
        ctx
        |> mes(" The Medusa is warning you to return anything you borrow on time. ")
        |> mes(
          " Saying it will not forgive those who use other's things like a black hole.. borrowing and never returning "
        )
        |> next_page()
        |> mes(
          " Are you sure you returned everything you have borrowed? Better take care of everything before you get punished. "
        )

      27 ->
        ctx
        |> mes(
          " The Medusa is warning about a person near you. Of their existence.. and the relationship, "
        )
        |> next_page()
        |> mes(" The Medusa's warning is very stern. Take a close look around you. ")

      28 ->
        ctx
        |> mes(" The Baphomet says to beware when intervening with others' issues. ")
        |> next_page()
        |> mes(
          " He is very angry about intruding in others' spaces. Accept the Baphomet's warning. "
        )

      29 ->
        ctx
        |> mes(
          " The Baphomet is warning about arrogance. Even a strong and wise warrior must show respect to a Baphomet, "
        )
        |> mes(" Arrogance takes away that respect. The Baphomet hates that type of arrogance. ")
        |> next_page()
        |> mes(
          " Maybe it means he sees that type of arrogance in you? Since the Baphomet is warning you.. "
        )

      30 ->
        ctx
        |> mes(
          " The Baphomet is warning about the laziness that stops one from sharpening the scythe. "
        )
        |> mes(" That laziness will cause you to lose your life in an instant. ")
        |> next_page()
        |> mes(
          " Laziness is more dangerous than the monster in front of you. Don't forget about this warning. "
        )

      31 ->
        ctx
        |> mes(
          " The Baphomet says it has nothing to say. I wonder why? Isn't it a very good sign?!! "
        )

      32 ->
        ctx
        |> mes(
          " Sand is an instant cure of athlete's foot. He says to beware of athlete's foot and that he hates those rubbing their infected feet into his body. "
        )
        |> next_page()
        |> mes(" A Sandman's warning is very stern. Wash your feet regularly, young one. ")

      33 ->
        ctx
        |> mes(" A chicken puts sand in its mouth to aid its insufficient digestion system. ")
        |> mes(" The Sandman says to watch out before you become like a chicken. ")
        |> next_page()
        |> mes(
          " And don't eat too much spicy and salty food, alcohol, etc. What a thoughtful Sandman. "
        )

      34 ->
        ctx
        |> mes(" The Sandman says over-sleepers will be punished by society! ")
        |> next_page()
        |> mes(" Oooh, a stern warning about the future! Young one, bear this in mind. ")

      35 ->
        ctx
        |> mes(" One warning from the Sandman, respect your parents. ")
        |> next_page()
        |> mes(" If you don't, you will end up like him. Listen to the Sandman. ")

      36 ->
        ctx
        |> mes(" Sohee dislikes stinky feet. Don't forget to wash your feet. ")
        |> next_page()
        |> mes(" Bah, don't laugh about it! This is a solemn warning. ")

      37 ->
        ctx
        |> mes(" Sohee stands on the tip of her toes. It is because her toes are very strong. ")
        |> mes(
          " No matter what a person does, physical strength is the most important. Exercise and get stronger. "
        )
        |> next_page()
        |> mes(
          " If you sit around all day, even the things that were going to work won't. Got it? Exercise, exercise! "
        )

      38 ->
        ctx
        |> mes(" Look at Sohee's hairstyle. Isn't it splendid. ")
        |> mes(
          " Sohee likes to take care of her appearance. If you don't, Sohee will get mad at you. "
        )
        |> next_page()
        |> mes(" Making yourself look presentable is just as important as keeping a good heart. ")
        |> mes(" Take care of your appearance. And get that pepper out from between your teeth! ")

      39 ->
        ctx
        |> mes(
          " Once, Sohee didn't get her change back when she asked a baby ghost to run an errand. "
        )
        |> mes(" No can do! Always return the change. ")
        |> next_page()
        |> mes(
          " No matter how little the amount, you must not just keep it. Sohee greatly dislikes it. "
        )

      40 ->
        ctx
        |> mes(
          " Even though it is a skeleton with only bones, it has all the safety gear needed. "
        )
        |> next_page()
        |> mes(
          " What the skeleton wants to say is, be aware of 'safety'. Being ignorant about safety is dangerous. "
        )

      41 ->
        ctx
        |> mes(
          " The skeleton card has a gray tone. If you read the grey, you can see the darkness. "
        )
        |> mes(
          " It seems like darkness is on its way. Be careful, this darkness isn't ordinary. "
        )
        |> next_page()
        |> mes(" Hmm.. would you like an amulet? ")

      42 ->
        ctx
        |> mes(" The skeleton is warning you about an irregular eating pattern. ")
        |> mes(" It says it became like that because of a bad eating habit. ")
        |> next_page()
        |> mes(
          " Eat the right food at the right time. That's the only way your body will survive. You can't afford to become like a skeleton. "
        )

      43 ->
        ctx
        |> mes(
          " The skeleton's pickaxe is very strong. Even though its body seems weak, with the right tools, it can do great things. "
        )
        |> next_page()
        |> mes(
          " So don't blame your body right now and go search for the right tools. Then you will have a good result. "
        )

      44 ->
        ctx
        |> mes(
          " The knight is warning you of reckless driving. Do you ride a Pecopeco by any chance? "
        )
        |> mes(
          " Anyhow, you should avoid reckless driving.. If a knight is saying that, it is a big problem. "
        )

      45 ->
        ctx
        |> mes(
          " The knight is warning you of cruelty. It could be yours or that of someone around you. "
        )
        |> next_page()
        |> mes(" Anyhow, cruelty will harm you for sure. Be cautious of it. ")

      46 ->
        ctx
        |> mes(
          " The misfortune shown in the knight card is hastiness. That is also what takes away a knight's life, too. "
        )
        |> next_page()
        |> mes(" This knight is warning you from the bottom of his heart, ")
        |> mes(" so that you don't repeat his mistake. Be ware of hastiness. ")

      47 ->
        ctx
        |> mes(
          " This knight is warning you of loneliness. He doesn't have a person to help his horse, "
        )
        |> mes(" nor a lover awaiting him, so loneliness hits him in the heart. ")
        |> next_page()
        |> mes(
          " Loneliness is not simply sadness. It is a formless devil eating your life. Stay away from loneliness. "
        )

      48 ->
        ctx
        |> mes(" The warning of the god of death is death itself. ")
        |> next_page()
        |> mes(" Be cautious of death.. death that can be your turn, or maybe someone else. ")

      49 ->
        ctx
        |> mes(
          " The Anubis says to be careful of darkness. In darkness, death lingers in the dark. "
        )
        |> next_page()
        |> mes(" Take the Anubis's advice and avoid the dark. That is the wisest choice. ")

      50 ->
        ctx
        |> mes(" The Anubis doesn't like foul language. You don't have a foul mouth, do you? ")
        |> mes(" Watch your mouth. The Anubis is after those that say foul language.")
        |> next_page()
        |> mes(" Humans have a problem with their mouths. Mmm~ Agh. Me, too?! ")

      51 ->
        ctx
        |> mes(" The Anubis is warning you of hatred. Hatred only brings upon death. ")
        |> mes(" The Anubis must not like being busy these days. ")
        |> next_page()
        |> mes(
          " Seeing that he is warning about hatred. Don't you think it's a good idea to avoid his eyes at a time like this? "
        )

      52 ->
        ctx
        |> mes(
          " The Orc Lord is warning you of self-righteousness. It is the most dangerous noxious bug that will feed on you. "
        )
        |> next_page()
        |> mes(
          " Learn how to accept others' opinions. How about starting from accepting the Orc Lord's? "
        )

      53 ->
        ctx
        |> mes(" The Orc Lord is warning you about freedom. Isn't freedom a good thing? ")
        |> mes(" Not always! Too much freedom can lead to self-indulgence! ")
        |> next_page()
        |> mes(" He knows about the danger of freedom as a lord. ")

      54 ->
        ctx
        |> mes(
          " The Orc Lord warning you of the opposite sex. Yes. They are poisonous. Keep your distance. "
        )
        |> next_page()
        |> mes(" Especially a young one like you... You are too close to one. Cough. ")

      55 ->
        ctx
        |> mes(
          " The Orc Lord is warning about destruction. He knows destruction very well because he is a master of destruction. "
        )
        |> next_page()
        |> mes(
          " That's why he knows about the danger and misfortune destruction brings. Don't destroy thoughtlessly. You will end up destroying yourself as well. "
        )

      56 ->
        ctx
        |> mes(
          " Jack is warning you of lame jokes. When he finds one saying them, he tends to hit them with his stick. "
        )
        |> next_page()
        |> mes(" If you don't want to be hit, stop your lame jokes! ")

      57 ->
        ctx
        |> mes(
          " Jack is warning you about others' anger and that anger takes away happiness and kills a joke. "
        )
        |> next_page()
        |> mes(
          " Anger only exhausts you. Keep your distance from anger and befriend jokes. Jack's word. "
        )

      58 ->
        ctx
        |> mes(" It seems like Jack is worried about excessive jokes. ")
        |> mes(" Jokes are fun, but too much will turn you into a ghost like him. ")
        |> next_page()
        |> mes(" Be careful. When Jack speaks like this, he playfulness is gone. ")

      59 ->
        ctx
        |> mes(" Jokers enjoy giving opposite warnings. He says to enjoy sleeping in.")
        |> next_page()
        |> mes(" I think you should wake up early. ")

      60 ->
        ctx
        |> mes(" Jokers enjoy giving opposite warnings. He says to enjoy a midnight snack. ")
        |> next_page()
        |> mes(" Don't eat anything at night. Your stomach will hurt. ")

      61 ->
        ctx
        |> mes(" Jokers enjoy giving opposite warnings. ")
        |> mes(" He says if someone has something you want, make it yours. ")
        |> next_page()
        |> mes(" Need I say more? That's a dangerous thought!! ")

      62 ->
        ctx
        |> mes(" Joker enjoys giving opposite warnings. ")
        |> mes(" What he is telling you is to not fear death. ")
        |> next_page()
        |> mes(" If a Joker is saying this, be careful. There is no cure for thoughtless fools. ")

      63 ->
        ctx
        |> mes(" The Hode can forgive others, but not those who hurt it. ")
        |> mes(" You should also only not forgive those who hurt you. ")
        |> next_page()
        |> mes(" A small territory will ensure great happiness. ")

      64 ->
        ctx
        |> mes(" The Hode is warning you of voracious eating that made it sluggish. ")
        |> mes(
          " Eating is good, but the wild is a dangerous place. Leave your stomach partially empty. "
        )
        |> next_page()
        |> mes(" So you can quickly respond to crises. ")

      65 ->
        ctx
        |> mes(" The Hode is warning you of voracious eating that made it sluggish. ")
        |> mes(
          " Eating is good, but the wild is a dangerous place. Leave your stomach partially empty."
        )
        |> next_page()
        |> mes(" So you can quickly respond to crises. ")

      66 ->
        ctx
        |> mes(
          " If you are to the point of being warned by a Hode.. you must be one considerable person. "
        )
        |> next_page()
        |> mes(" It says to do better.. I have no idea what it means. ")

      67 ->
        ctx
        |> mes(" The Bull warns of corruption. A lazy hedonist that is not diligent. ")
        |> mes(" He believes that is like a cancer cell that can't be removed. ")
        |> next_page()
        |> mes(" Be careful to not have that kind of cell stuck on you. ")

      68 ->
        ctx
        |> mes(" The bull is warning about ignorance about a crisis. ")
        |> mes(" Not knowing that a crisis is a crisis is the most dangerous of all. ")
        |> next_page()
        |> mes(" You will need to learn how to read danger. Accept the bull's advice. ")

      69 ->
        ctx
        |> mes(" The bull is warning of something that will make life sad. ")
        |> mes(" Sadness is a natural feeling, but don't let that put you down. ")
        |> next_page()
        |> mes(
          " A bull is an honest worker that cries even while it works. It knows that it must not be lazy about what it needs to do, even when expressing sadness. "
        )
        |> mes(" It seems like he wants to tell you this. ")

      70 ->
        ctx
        |> mes(" The bull is warning about meat from watered cows. ")
        |> mes(" Saying that, that type of behavior will surely bring upon monsters' curses. ")
        |> next_page()
        |> mes(
          " I don't know why he would warn you about it.. Do you raise cattle by any chance? "
        )
    end
  end
end
