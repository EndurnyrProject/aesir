defmodule Aesir.ZoneServer.Content.Npc.Other.Fortune.PoringFortuneTeller do
  @moduledoc """
  Chocarle offers Poring card readings.

  ## Behavior

  - Charges 1,000 zeny before offering five topics, each with 33 possible readings.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/fortune.txt`
  - LLM-assisted Elixir refactor
  - Restored the card names from the CP949 source.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon_in03",
        x: 75,
        y: 129,
        dir: 5,
        sprite: 704,
        name: "Poring Fortune Teller",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Chocarle]")
      |> mes(" Welcome, welcome~!! #{char_name(ctx, 0)}~!")
      |> mes(" What brings you here today!? ")
      |> next()
      |> select([" I would like a Poring card reading. ", " What is a Poring card reading? "])

    if choice == 2 do
      ctx
      |> mes("[Chocarle]")
      |> mes(" Poring card readings focus on cards with cute Porings..! ")
      |> mes(
        " Poke~poke~ they tell you your fortune! It is not traditional, but the liveliness is the best! "
      )
      |> next_page()
      |> mes(
        " The fortunes are simple and refreshing. It is perfect when you would like your fortune told with a light heart and not be burdensome! "
      )
      |> close()
    else
      invite(ctx)
    end
  end

  defp invite(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Chocarle]")
      |> mes(" Ah~ is that so! ")
      |> mes(" Solving the wonders of the future with these cute and adorable Poring cards! ")
      |> mes(" It is 1000z for each fortune! Shall we begin? ")
      |> next()
      |> select([" Yes. ", " I would like to think about it once more. "])

    cond do
      choice == 2 ->
        ctx
        |> mes("[Chocarle]")
        |> mes(" Ok then! Come again next time! We'll do a good job! Bye-bye~! ")
        |> close()

      zeny(ctx) < 1000 ->
        ctx
        |> mes("[Chocarle]")
        |> mes("You don't even have 1000 zeny!")
        |> mes("Nope, I can read cards for you!")
        |> mes("Nope!")
        |> close()

      true ->
        reading(ctx)
    end
  end

  defp reading(ctx) do
    {ctx, topic} =
      ctx
      |> pay_zeny(1000)
      |> mes("[Chocarle]")
      |> mes(" Thank you~! Then we shall look into your fortune! ")
      |> mes(" First, clear your mind! Just like washing when you wash dishes! ")
      |> next_page()
      |> mes(" Then~ gently think of your wish! ")
      |> next()
      |> select([
        " (I'm curious about love!) ",
        " (I would like to do well in school!) ",
        " (Will my friendship be intact?) ",
        " (I want to know about my future self!) ",
        " (Will I make a lot of money?) "
      ])

    case topic do
      1 -> love(ctx)
      2 -> study(ctx)
      3 -> friendship(ctx)
      4 -> future(ctx)
      5 -> wealth(ctx)
      _ -> ctx
    end
  end

  defp next_page(ctx), do: ctx |> next() |> mes("[Chocarle]")

  defp poring_card(roll) do
    cond do
      roll < 4 -> "고스트링카드"
      roll < 7 -> "드롭프스카드"
      roll < 10 -> "맨티스카드"
      roll < 13 -> "무낙카드"
      roll < 16 -> "산타포링카드"
      roll < 19 -> "솔져스켈톤카드"
      roll < 22 -> "스켈레톤카드"
      roll < 25 -> "에드가카드"
      roll < 28 -> "엔젤링카드"
      roll < 31 -> "포링카드"
      true -> "포포링카드"
    end
  end

  defp love(ctx) do
    ctx =
      ctx
      |> mes("[Chocarle]")
      |> mes(" Ohh! Cute love fortune! Heh! Lets look at the cards! ")
      |> next()

    roll = Enum.random(1..33)

    ctx
    |> cutin(poring_card(roll), 4)
    |> mes("[Chocarle]")
    |> love_prediction(roll)
    |> next_page()
    |> mes(" A fortune of love was told! What do you think! Do you like it? ")
    |> mes(
      " Even if you did not get the fortune you wished for, don't be do upset and simply go for your love! "
    )
    |> cutin("", 255)
    |> next_page()
    |> mes(" Then, see you next time~~~~~ ")
    |> close()
  end

  defp love_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx |> mes(" Oh! Your lover is about to leave your side! Hold on tight! ")

      2 ->
        ctx
        |> mes(" Agh! You're about to give your soul to your loved one! Take it down a notch! ")

      3 ->
        ctx |> mes(" No! Your heart is about to leave your love! Catch it! ")

      4 ->
        ctx
        |> mes(
          " Love is like juice in the forest! It is refreshing! Take care of your loved one! "
        )

      5 ->
        ctx
        |> mes(
          " Uh! You didn't share your juice with your loved one! What a shame! Take care of your loved one! "
        )

      6 ->
        ctx
        |> mes(" Why not share with your loved one? Don't be too greedy and try to keep it all! ")

      7 ->
        ctx |> mes(" Your love is going to have a crisis! Protect your love! ")

      8 ->
        ctx |> mes(" Hee! Go after your love like a mole! Puhahaha! ")

      9 ->
        ctx |> mes(" Oh no! Your love is in danger! Run away from the menace! ")

      10 ->
        ctx |> mes(" Oh no! You lost your loved one. And, nobody similar around you. Cheer up! ")

      11 ->
        ctx |> mes(" Ah! A sexy rival has appeared! Don't get sidetracked! ")

      12 ->
        ctx
        |> mes(
          " You are desperately searching for love! If you go beyond this desert, you can find love! "
        )

      13 ->
        ctx |> mes(" Prepare an event of love! They will be flying with happiness! ")

      14 ->
        ctx |> mes(" Love is sweet! Be careful not to get cavities! ")

      15 ->
        ctx
        |> mes(
          " Prepare a present for your love! They might get a heart attack because they will be overwhelmed with happiness! "
        )

      16 ->
        ctx |> mes(" Don't be shy in front of your loved one! Love transcends everything! ")

      17 ->
        ctx |> mes(" Embrace every aspect of your loved one! That is true love! ")

      18 ->
        ctx |> mes(" Love will blossom with a totally different person! Wow, so cool! ")

      19 ->
        ctx
        |> mes(" No matter what other people say, run towards your loved one! One-track love! ")

      20 ->
        ctx |> mes(" Go to your loved one with a present! They will be very happy! ")

      21 ->
        ctx
        |> mes(
          " Love requires health and strength! Exercise to become stronger! Power and love! "
        )

      22 ->
        ctx
        |> mes(
          " Even if you wish to approach your loved one, your body is discomforted! Take a break and rest! "
        )

      23 ->
        ctx |> mes(" Love is bending yourself for someone! Service! Sacrifice! ")

      24 ->
        ctx |> mes(" You will be meeting your lover's parents! Prepare well! ")

      25 ->
        ctx
        |> mes(
          " Your relationship must be very happy as it seems you two are flying amongst the clouds! Very jealous! "
        )

      26 ->
        ctx
        |> mes(" Make an opportunity to be alone with each other! It will bring much happiness! ")

      27 ->
        ctx |> mes(" Uh oh! Someone is peeping at your love! Go scold them! ")

      28 ->
        ctx |> mes(" Love blossoms from the foundation! Be true to the basics! ")

      29 ->
        ctx |> mes(" When your loved one is hurt, be by them! They will be very happy! ")

      30 ->
        ctx |> mes(" One day, when you wake up, your loved one will leave a present! Be happy! ")

      31 ->
        ctx
        |> mes(
          " Give lots~~ of presents to your loved one! Then you will experience many~ many good things! "
        )

      32 ->
        ctx |> mes(" Lean against a wall and await your love! *Boom* Love will appear! ")

      33 ->
        ctx |> mes(" You must be lonely! It's ok, cheer up! ")
    end
  end

  defp study(ctx) do
    ctx =
      ctx
      |> mes("[Chocarle]")
      |> mes(" Issues about studying is a serious matter! Lets take a look! Yap! ")
      |> next()

    roll = Enum.random(1..33)

    ctx
    |> cutin(poring_card(roll), 4)
    |> mes("[Chocarle]")
    |> study_prediction(roll)
    |> next_page()
    |> mes(" You've been told your study fortune! Was it a good one? ")
    |> mes(" But in studying, effort is more important than any type of fortune! ")
    |> next()
    |> cutin("", 255)
    |> mes("[Chocarle]")
    |> mes(" Try your best. Then, see you again! Byyyyyyyyyyyyyyyyeeeee~~byyyyeeee~ ")
    |> close()
  end

  defp study_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(
          " Agh! Don't die from studying! Take breaks while you're at it! You need some rest! "
        )

      2 ->
        ctx |> mes(" Oh, no! You're missing the main points! Figure out the essentials! ")

      3 ->
        ctx |> mes(" Mmph! You're dying not to study! At times like this, a break is the best! ")

      4 ->
        ctx
        |> mes(
          " Studying is just like hunting a monster in the desert. Resting for a little is the best. Understand? "
        )

      5 ->
        ctx
        |> mes(
          " A nice cup of cold juice under the hot sun! Studying should be done like that, too! "
        )

      6 ->
        ctx
        |> mes(
          " Even though it is the desert, you seem to have a relaxed smile! Maybe you need to relax like this when studying as well! "
        )

      7 ->
        ctx |> mes(" Your grades are in danger! You must study harder! ")

      8 ->
        ctx
        |> mes(
          " There may be a big crisis! Don't get too stressed just because you can't study! "
        )

      9 ->
        ctx
        |> mes(
          " It is saying studying in the dark night can be dangerous! Careful when studying at night! "
        )

      10 ->
        ctx
        |> mes(
          " Studying came to a strange place! It needs to find its original path! You can do it! "
        )

      11 ->
        ctx
        |> mes(" You're gazing at a smart friend with the eyes of a Poring! Heehee! Doing good! ")

      12 ->
        ctx
        |> mes(
          " Eh? You're too smart! You're at a much higher level than your friends! Take a break! "
        )

      13 ->
        ctx |> mes(" You will be rewarded for your accomplishments! It was worth the effort! ")

      14 ->
        ctx
        |> mes(
          " Forget about studying for a moment and enjoy the party! It should be refreshing~! "
        )

      15 ->
        ctx |> mes(" Study something that will make people happy! Future set! ")

      16 ->
        ctx
        |> mes(
          " If you're not sure of something, ask a friend! It's not something to be ashamed about! You can do it! "
        )

      17 ->
        ctx
        |> mes(" Don't think that your head is empty! Because, you are smart! You can do it! ")

      18 ->
        ctx
        |> mes(
          " There's a phenomenon you don't understand! Do a little more research! You'll be able to figure it out soon! "
        )

      19 ->
        ctx
        |> mes(
          " Don't get lazy about studying wherever you go! Seek the road of truth and go down it to find the answer! "
        )

      20 ->
        ctx |> mes(" You need strength to study! Get stronger! Running is a start! ")

      21 ->
        ctx
        |> mes(
          " You will become an admirable person because of all the effort put into studying! You must feel very worth while! "
        )

      22 ->
        ctx
        |> mes(" Try studying the history of our country! From when the tiger started smoking! ")

      23 ->
        ctx
        |> mes(
          " You must be having a hard time studying because of all the pressure! Go out and get some fresh air! "
        )

      24 ->
        ctx
        |> mes(
          " Your head seems to be heavy because of studying! You need a diversion! Put studying aside for a moment! "
        )

      25 ->
        ctx |> mes(" Try studying aerospace or meteorology! Don't you think it would be fun? ")

      26 ->
        ctx |> mes(" How about studying theology? You even get to study about angels! ")

      27 ->
        ctx
        |> mes(
          " Study little by little and make yourself feel lighter! You can't study if you're overloaded with words! "
        )

      28 ->
        ctx
        |> mes(
          " When studying, you should have a snack! It may seem trivial, but it is rather important! "
        )

      29 ->
        ctx
        |> mes(
          " Even when you are sick, don't forget about studying! Where there is effort, there is bound to be good results! "
        )

      30 ->
        ctx
        |> mes(
          " Newton discovered gravity through a falling apple! Be wary of even the little things in your surroundings! "
        )

      31 ->
        ctx
        |> mes(
          " Green is good for studying! Color your walls green or get a green drink! The lucky color! Green! "
        )

      32 ->
        ctx
        |> mes(
          " There is a jewel in your mind! You need to bring all the wisdom to life! Don't study bad things! "
        )

      33 ->
        ctx
        |> mes(
          " You will receive good results from studying! You can focus on your current studies! "
        )
    end
  end

  defp friendship(ctx) do
    ctx =
      ctx
      |> mes("[Chocarle]")
      |> mes(
        " Relationships among friends is more difficult than people think! Let's use the cards to try and solve this complicated puzzle of friendship! "
      )
      |> next()

    roll = Enum.random(1..33)

    ctx
    |> cutin(poring_card(roll), 4)
    |> mes("[Chocarle]")
    |> friendship_prediction(roll)
    |> next_page()
    |> mes(" Poring fortunetelling works very well when it is about friendship! ")
    |> mes(" It is the heart of the poring card that earnestly hopes for good friendships! ")
    |> next()
    |> cutin("", 255)
    |> mes("[Chocarle]")
    |> mes(" Did you like it? Next time invite your friend! Then byebye!! ")
    |> close()
  end

  defp friendship_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx |> mes(" Ah! Your friend has gone crazy! They need the heal of friendship! ")

      2 ->
        ctx |> mes(" Mmm! You both have gone crazy. You must overcome it through conversations! ")

      3 ->
        ctx
        |> mes(
          " Agh! You are suffering because of your friend! Try opening your heart and be more lenient! "
        )

      4 ->
        ctx
        |> mes(
          " You even split a pea between friends! Don't be so cruel. Reflect upon yourself and apologize! "
        )

      5 ->
        ctx
        |> mes(
          " Oh no! Your friend is ignoring you! Offer a bottle of juice to your friend! Your friendship may come back? "
        )

      6 ->
        ctx |> mes(" Eh!? What kind of friendship is this?! Hurry up and make up! ")

      7 ->
        ctx |> mes("Oh no?! This person is not your friend, but an enemy! You must be careful! ")

      8 ->
        ctx |> mes(" Your friend is in danger! You must help your friend! ")

      9 ->
        ctx
        |> mes(
          " Your friendship is on the verge of falling apart! Cast a shield around your friendship! "
        )

      10 ->
        ctx |> mes(" One person is left out amongst your friends! Be more friendly! ")

      11 ->
        ctx |> mes(" Your friend hit you! Don't cry even if it may hurt! Hurry and make up! ")

      12 ->
        ctx
        |> mes(
          " You must be alone! It must be hard to make friends! Try putting on a brighter face! "
        )

      13 ->
        ctx |> mes(" Give your friends a present! Your friendship will become deeper! ")

      14 ->
        ctx
        |> mes(
          " Prepare a hat to cover your friend's large head! They will be moved by your care! "
        )

      15 ->
        ctx |> mes(" A friend is waiting for you! Be nice to your friend! ")

      16 ->
        ctx
        |> mes(
          " Being close friends despite differences is true friendship! Shelter each other's differences! "
        )

      17 ->
        ctx
        |> mes(
          " Your misunderstandings will be removed if you take the time to talk! Go have a conversation with your friend! "
        )

      18 ->
        ctx |> mes(" When a friend is sick, visit them! They will be happy! For sure! ")

      19 ->
        ctx
        |> mes(
          " Go out and have some fun with your friend! Your friendship will surely get stronger! "
        )

      20 ->
        ctx |> mes(" Give your friend a present! They'll go bragging around town?! ")

      21 ->
        ctx |> mes(" Share your bone with your friend! Sacrifices in friendship are beautiful! ")

      22 ->
        ctx
        |> mes(
          " Do anything for your friend! With all your heart and soul! Your friend will be delighted! "
        )

      23 ->
        ctx |> mes(" No smoking, even with a friend! Stop smoking for your health! ")

      24 ->
        ctx
        |> mes(
          " You and your friend will encounter hardships! Combine your powers and overcome it! "
        )

      25 ->
        ctx
        |> mes(
          " Go on a trip with your friend! Friendship can get stronger in new environments! "
        )

      26 ->
        ctx |> mes(" Give your friend a ride in a plane! They'll probably fly with joy!? ")

      27 ->
        ctx |> mes(" Don't forget your friend in heaven! Friendship is eternal! ")

      28 ->
        ctx |> mes(" Help your friend's scar. Your friend would greatly appreciate it! ")

      29 ->
        ctx
        |> mes(
          " You even split a slice of an apple among friends! Share more things with your friend! Something good will happen! "
        )

      30 ->
        ctx
        |> mes(
          " When your friend is sleeping, think of them! Then there will be progress in your friendship! What do you think~ it means~?! "
        )

      31 ->
        ctx
        |> mes(
          " Don't measure friendship with money! If you do, be careful for there will be a crack in your friendship! "
        )

      32 ->
        ctx
        |> mes(" It seems as if your friend will give you many presents! Look forward to it! ")

      33 ->
        ctx |> mes(" You must be lonely without a friend! A good friend will come along soon! ")
    end
  end

  defp future(ctx) do
    ctx =
      ctx
      |> mes("[Chocarle]")
      |> mes(
        " If you say fortunetelling! Of course it is about the future! Let's try to figure this out! "
      )
      |> next()

    roll = Enum.random(1..33)

    ctx
    |> cutin(poring_card(roll), 4)
    |> mes("[Chocarle]")
    |> future_prediction(roll)
    |> next_page()
    |> mes(" What do you think? Has your anxiety been relieved after hearing your fortune? ")
    |> mes(" This is only a small part of your future! You must discover the rest! ")
    |> next()
    |> cutin("", 255)
    |> mes("[Chocarle]")
    |> mes(" Am I cheesy? I'm just like that! Then, bye~~~~ye~~~ye~~~~!! ")
    |> close()
  end

  defp future_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx
        |> mes(
          " Oh no! You are not confident about the future! Trust yourself a little more! Hope! "
        )

      2 ->
        ctx
        |> mes(
          " Oh! Do you keep on thinking about your death in the future! First, forget about death and live your life! "
        )

      3 ->
        ctx
        |> mes(
          " Cut! You are filled with uncertainty about the future! Let's get rid of this! Wee! It's gone! "
        )

      4 ->
        ctx
        |> mes(
          " Life may seem like a hot and dry desert, but in the future, delicious juice and rest awaits you! "
        )

      5 ->
        ctx
        |> mes(
          " Even in a hot and dry desert, isn't the future happier since you can encounter sweet juice? Put forth your strength! "
        )

      6 ->
        ctx
        |> mes(
          " Don't your troubles disappear watching a poring smile? Your future must be filled with good things! "
        )

      7 ->
        ctx
        |> mes(
          " There is danger waiting ahead! You should avoid it for now! Take care of yourself! "
        )

      8 ->
        ctx
        |> mes(
          " You must be fearing your future!? Don't worry too much! Think of happy thoughts! "
        )

      9 ->
        ctx |> mes(" You may endanger someone in the future! Don't become a bad person~! ")

      10 ->
        ctx |> mes(" You may have to stand alone in the future! Prepare yourself right now! ")

      11 ->
        ctx |> mes(" Many hardships await you in the future! But you can overcome them! ")

      12 ->
        ctx
        |> mes(
          " You might not even be able to buy summer clothes in the future! Don't waste your money! "
        )

      13 ->
        ctx |> mes(" Something exciting may happen! What can it be? Fun! Fun! ")

      14 ->
        ctx
        |> mes(" Something good might happen on this nice day! You can look forward to it! Yay! ")

      15 ->
        ctx |> mes(" A splendid event will be held! Go get ready! Look forward to it! ")

      16 ->
        ctx |> mes(" You will meet someone new! It will be very interesting! ")

      17 ->
        ctx
        |> mes(
          " If you go little by little, something good will happen! Sit and take a look around you! "
        )

      18 ->
        ctx
        |> mes(
          " You get a headache from thinking about the future? Empty your mind! You will feel refreshed! "
        )

      19 ->
        ctx |> mes(" You will become a respectable person in the future! Good job! ")

      20 ->
        ctx |> mes(" I can see you working hard in the future! What a lively future! ")

      21 ->
        ctx |> mes(" You have a very busy future! Take care of your health! ")

      22 ->
        ctx
        |> mes(
          " Pick a job where you can work with other people! It will be very rewarding, right? "
        )

      23 ->
        ctx
        |> mes(
          " Try doing some volunteer work! It is worthwhile and you will feel good about it, too! "
        )

      24 ->
        ctx |> mes(" You may become a commander! Mmm~! Kind of scary! ")

      25 ->
        ctx |> mes(" Choose a job that involves flying! You show potential! ")

      26 ->
        ctx
        |> mes(
          " Scrumptious ice cream that could even be eaten in heaven! Challenge yourself and get involved in a job making things of that sort! "
        )

      27 ->
        ctx
        |> mes(
          " In the future, things that cannot be done right now will be accomplished! You can look forward to it! "
        )

      28 ->
        ctx
        |> mes(
          " Little things in life will bring you happiness and joy in the future! Even more than now! "
        )

      29 ->
        ctx
        |> mes(
          " Do what you have to do. Live life to the fullest, even though the world may end tomorrow! "
        )

      30 ->
        ctx |> mes(" You will deal with fruits in the future! How about preparing yourself? ")

      31 ->
        ctx
        |> mes(
          " Your future self will encounter a high wall! Although, I'm not sure what type of building it may be! "
        )

      32 ->
        ctx
        |> mes(
          " Green symbolizes peace! Your future seems as if it will be very peaceful! It's a good thing, right? "
        )

      33 ->
        ctx |> mes(" Romance lays ahead in your future! Relax yourself and prepare yourself! ")
    end
  end

  defp wealth(ctx) do
    ctx =
      ctx
      |> mes("[Chocarle]")
      |> mes(
        " Mmm! The long awaited time has come! Asking a question about money to the cute Poring! "
      )
      |> mes(" Ok! Let's try it! ")
      |> next()

    roll = Enum.random(1..33)

    ctx
    |> cutin(poring_card(roll), 4)
    |> mes("[Chocarle]")
    |> wealth_prediction(roll)
    |> next_page()
    |> mes(
      " There is something you need to keep in mind after being told a fortune about wealth! "
    )
    |> mes(
      " Money does not automatically come to one without effort! No matter how good the fortune, you must work diligently! "
    )
    |> next()
    |> cutin("", 255)
    |> mes("[Chocarle]")
    |> mes(" Bear that in mind! Then, until we meet again.. *poof*! ")
    |> close()
  end

  defp wealth_prediction(ctx, roll) do
    case roll do
      1 ->
        ctx |> mes(" Uh oh! You're about to be robbed! You must save a little first! ")

      2 ->
        ctx
        |> mes(
          " Kek! Your mind goes blank when you think about money! Think of other thoughts! Forget about money for a while! "
        )

      3 ->
        ctx
        |> mes(
          " Bah! This isn't a time to think about money. Calm down and put your mind at ease! "
        )

      4 ->
        ctx
        |> mes(
          " If you look carefully, it is not drinking juice, but underground water through a straw in the ground! Money is hidden where nobody expects! Good luck searching! "
        )

      5 ->
        ctx
        |> mes(
          " As you can quench your thirst in the dry desert, you can gather money even in this difficult world! "
        )

      6 ->
        ctx
        |> mes(
          " Just like the juice inside the needles of a cactus, you can still gather wealth though you may be in anguish. You can do it! "
        )

      7 ->
        ctx |> mes("Agh! Someone is after your possessions! Be careful! ")

      8 ->
        ctx |> mes(" Uh oh! Someone is after your money! Take good care of it! ")

      9 ->
        ctx
        |> mes(
          " It says you might be tempted to do something bad to gather money! Don't forget about a kind heart! "
        )

      10 ->
        ctx
        |> mes(
          " You have hidden money in your clothes! Hidden rich one! Be careful not to be caught! "
        )

      11 ->
        ctx
        |> mes(
          " In the future, it seems like you will be kicking money around with your feet like those Porings! Congratulations! "
        )

      12 ->
        ctx
        |> mes(
          " You must be exhausted! Making money is not the easiest thing to do! But it will be that much more valuable! "
        )

      13 ->
        ctx
        |> mes(
          " Your tendency to spend money is growing! Be careful! Don't be left empty-handed! "
        )

      14 ->
        ctx
        |> mes(" Use your money to buy something fun! Then good luck will be headed your way! ")

      15 ->
        ctx
        |> mes(
          " Use your money on something exciting! It looks as if good luck will be headed your way! "
        )

      16 ->
        ctx
        |> mes(
          " It seems like you will have two lucky offerings! Don't miss these two opportunities! "
        )

      17 ->
        ctx
        |> mes(
          " Doesn't it seem like there should be money in the small wallet? You will have some small income! Save money wisely! "
        )

      18 ->
        ctx
        |> mes(
          " So~ empty. Upsetting, but don't worry too much about money! Something better ought to happen! "
        )

      19 ->
        ctx |> mes(" Someone will return something you lost! What a relief! ")

      20 ->
        ctx
        |> mes(
          " No need to worry about osteoporosis! Wasn't it a good thing to eat so much calcium? Oops! This isn't about money?! "
        )

      21 ->
        ctx
        |> mes(
          " Seeing that you work so hard, seems like you will make lots of money! Congratz~! "
        )

      22 ->
        ctx
        |> mes(
          " Even if you save money, it disappears like smoke. Don't get too caught up with it! "
        )

      23 ->
        ctx
        |> mes(" It's hard to make money, isn't it? But don't forget the good deeds in life! ")

      24 ->
        ctx
        |> mes(
          " Going around to collect money might lead you to a scary person! Be very careful! "
        )

      25 ->
        ctx |> mes(" Forget about money and fly~fly! You will feel very refreshed! ")

      26 ->
        ctx |> mes(" Money is like clouds! Instead of money, think about a happy life! ")

      27 ->
        ctx
        |> mes(
          " Even if it may seem pointless, if you persist, you will be able to make lots of money! You can do it! "
        )

      28 ->
        ctx
        |> mes(
          " Don't neglect the trivial things on the floor! If you keep an open heart like that, you will be able to collect money! "
        )

      29 ->
        ctx
        |> mes(
          " If you work with something that is related to mushrooms or apples, a good fortune awaits you! What kind of work would that be? "
        )

      30 ->
        ctx
        |> mes(
          " How can you think of money looking at such a peaceful card! That's not nice! Sniff..sniffles! Anyhow, it seems like you will gather much fortune! "
        )

      31 ->
        ctx
        |> mes(
          " You have many fine stones! You will prosper if you are involved in this industry! "
        )

      32 ->
        ctx |> mes(" It is an indication that you will prosper! No need to worry now! ")

      33 ->
        ctx |> mes(" You will collect many treasures! But the problem is protecting all of it! ")
    end
  end
end
