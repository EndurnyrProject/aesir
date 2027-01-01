defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2008Headgears.Trainee do
  @moduledoc """
  Trainee Elgo, a Morroc dyer's apprentice who recolors Cute Ribbons for practice.

  ## Behavior

  - Turns a yellow, white, blue, red or green Cute Ribbon into any of the other four colors
  - Uses up the ribbon and one Dyestuffs of the new color, and charges no Zeny
  - Names the missing ribbon or Dyestuffs when the player does not have it

  ## Credits

  - Original from rAthena, authors and Contributors
    - Masao
    - Muad_Dib

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "morocc_in",
        x: 137,
        y: 102,
        dir: 5,
        sprite: 82,
        name: "Trainee",
        scope: :shared,
        unique_name: "Trainee#2008hat01"
      }
    ]

  @colors %{
    yellow: %{
      label: "Yellow",
      ribbon: 2250,
      dyestuffs: 976,
      new_colors: [:white, :blue, :red, :green],
      confirmation: "Ok Ok, Yellow Cute Ribbon, huh?",
      no_ribbon: "Yellow is the basic color of a Cute Ribbon.",
      no_dyestuffs: "If you want to dye it yellow, bring me ^4d4dff1 yellow Dyestuffs^000000.",
      cheer: "Basic Yellow!",
      start: "Let's do it!"
    },
    white: %{
      label: "White",
      ribbon: 5441,
      dyestuffs: 982,
      new_colors: [:yellow, :blue, :red, :green],
      confirmation: "Ok Ok, This white Cute Ribbon, huh?",
      no_ribbon: "You want to dye a white Cute Ribbon, right?",
      no_dyestuffs: "If you want to dye it white, bring me ^4d4dff1 White Dyestuffs^000000.",
      cheer: "Wow, pure and innocent white!",
      start: "Ok, let's do it."
    },
    blue: %{
      label: "Blue",
      ribbon: 5440,
      dyestuffs: 978,
      new_colors: [:white, :yellow, :red, :green],
      confirmation: "Ok Ok, This blue Cute Ribbon, huh?",
      no_ribbon: "You want to dye a blue Cute Ribbon, right?",
      no_dyestuffs: "If you want to dye it blue, bring me ^4d4dff1 Blue Dyestuffs^000000.",
      cheer: "Cool blue!!",
      start: "Let's do it!"
    },
    red: %{
      label: "Red",
      ribbon: 5439,
      dyestuffs: 975,
      new_colors: [:white, :blue, :yellow, :green],
      confirmation: "Ok Ok, This Red Cute Ribbon, huh?",
      no_ribbon: "You want to dye a red Cute Ribbon, right?",
      no_dyestuffs: "If you want to dye it red, bring me ^4d4dff1 Red Dyestuffs^000000.",
      cheer: "Cute Red!",
      start: "Let's do it!"
    },
    green: %{
      label: "Green",
      ribbon: 5438,
      dyestuffs: 979,
      new_colors: [:white, :blue, :red, :yellow],
      confirmation: "Ok Ok, This Green Cute Ribbon, huh?",
      no_ribbon: "You want to dye a Green Cute Ribbon, right?",
      no_dyestuffs: "If you want to dye it green, bring me ^4d4dff1 Green Dyestuffs^000000.",
      cheer: "Nature's Green!",
      start: "Let's do it!"
    }
  }

  @impl true
  def on_talk(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Trainee Elgo]")
      |> mes("Welcome.")
      |> mes("Please talk to our teacher if you are here to make a dyes.")
      |> mes("And talk to my friend next to me if it is about the delivery.")
      |> next()
      |> select(["And just what are you doing?", "I see."])

    case choice do
      1 -> explain_dyeing(ctx)
      2 -> return_to_work(ctx)
      _ -> ctx
    end
  end

  defp explain_dyeing(ctx) do
    ctx =
      ctx
      |> mes("[Elgo]")
      |> mes("Well, I dye clothes.")
      |> mes("like handkerchiefs, or ribbons.")
      |> next()
      |> mes("[Elgo]")
      |> mes("I can dye small things really pretty..")
      |> mes("Such as a ^4d4dffCute Ribbon^000000.")
      |> mes("Bring me a Cute Ribbon if you want to dye it.")
      |> next()
      |> mes("[Elgo]")
      |> mes("It'd be a good chance for me to practice one,")
      |> mes("and you won't have to pay a single zeny.")
      |> mes("Oh yeah, but I will at least need the required^4d4dffdyestuffs^000000.")
      |> next()
      |> mes("[Elgo]")
      |> mes("Of course, I won't fail.")
      |> mes("I will put all my efforts into it.")
      |> mes("I want to challenge my skills!!")
      |> next()

    if has_ribbon?(ctx), do: consider_dyeing(ctx), else: return_to_work(ctx)
  end

  defp has_ribbon?(ctx) do
    Enum.any?(@colors, fn {_color, %{ribbon: ribbon}} -> count_item(ctx, ribbon) > 0 end)
  end

  defp return_to_work(ctx) do
    ctx
    |> mes("[Elgo]")
    |> mes("Uh..Would you please leave?")
    |> mes("I need to get back to work...")
    |> close()
  end

  defp consider_dyeing(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[#{char_name(ctx, 0)}]")
      |> mes("(I have a Cute Ribbon...what should I do..?)")
      |> next()
      |> select(["Ask Elgo to dye it.", "Leave it alone."])

    case choice do
      1 ->
        choose_ribbon(ctx)

      2 ->
        ctx
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("Hmm, I will bring you one next time.")
        |> mes("Take Care.")
        |> next()
        |> mes("[Elgo]")
        |> mes("Ok, Good bye!")
        |> close()

      _ ->
        ctx
    end
  end

  defp choose_ribbon(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Elgo]")
      |> mes("Oh, So you want to dye your Cute Ribbon, aren't you?")
      |> mes("What colour is your Cute Ribbon?")
      |> mes("Which one is the one you want to be dyed?")
      |> next()
      |> select([
        "Yellow one..",
        "White one..",
        "Blue one..",
        "Red one..",
        "Green one..",
        "Never mind."
      ])

    case choice do
      1 ->
        check_ribbon(ctx, @colors.yellow)

      2 ->
        check_ribbon(ctx, @colors.white)

      3 ->
        check_ribbon(ctx, @colors.blue)

      4 ->
        check_ribbon(ctx, @colors.red)

      5 ->
        check_ribbon(ctx, @colors.green)

      6 ->
        ctx
        |> mes("[#{char_name(ctx, 0)}]")
        |> mes("Ah, I'm not sure this time. I will come back next time.")
        |> mes("Take Care.")
        |> next()
        |> mes("[Elgo]")
        |> mes("Ok. It's fine. I will see you later~ Bye Bye~!")
        |> close()

      _ ->
        ctx
    end
  end

  defp check_ribbon(ctx, old) do
    if count_item(ctx, old.ribbon) > 0 do
      choose_color(ctx, old)
    else
      ctx
      |> mes("[Elgo]")
      |> mes(old.no_ribbon)
      |> mes("But you don't even have one.")
      |> close()
    end
  end

  defp choose_color(ctx, old) do
    new_colors = Enum.map(old.new_colors, &Map.fetch!(@colors, &1))

    {ctx, choice} =
      ctx
      |> mes("[Elgo]")
      |> mes(old.confirmation)
      |> mes("What color do you want it to be dyed?")
      |> next()
      |> select(Enum.map(new_colors, & &1.label))

    case Enum.at(new_colors, choice - 1) do
      nil -> ctx
      new -> dye_ribbon(ctx, old, new)
    end
  end

  defp dye_ribbon(ctx, old, new) do
    if count_item(ctx, new.dyestuffs) > 0 do
      ctx
      |> mes("[Elgo]")
      |> mes(new.cheer)
      |> mes(new.start)
      |> next()
      |> mes(
        "- Elgo starts to dissolve dyes and chemicals in water, then he begins to dye the Cute Ribbon. -"
      )
      |> next()
      |> mes("[Elgo]")
      |> mes(".. Hmm..")
      |> mes("This should do it.")
      |> mes("What do you think?")
      |> mes("Did this color came out nicely?")
      |> delitem(old.ribbon, 1)
      |> delitem(new.dyestuffs, 1)
      |> give_item(new.ribbon, 1)
      |> close()
    else
      ctx
      |> mes("[Elgo]")
      |> mes(new.no_dyestuffs)
      |> close()
    end
  end
end
