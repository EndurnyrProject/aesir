defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwords.Ghatu do
  @moduledoc """
  Ghatu tells adventurers about the blacksmith behind the doomed swords.

  ## Behavior

  - Introduces the blacksmith to players who already heard a sword rumor.
  - Recounts the blacksmith's past, which lets the player commission a sword from him.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Lupus

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_in",
        x: 162,
        y: 11,
        dir: 2,
        sprite: 86,
        name: "Ghatu",
        scope: :shared,
        unique_name: "Ghatu#magum"
      }
    ]

  @any_rumor_or_order 63

  @impl true
  def on_talk(ctx) do
    case get_char_var(ctx, :event_magum, 0) do
      0 -> if heard_rumor?(ctx), do: introduce_blacksmith(ctx), else: recount_past(ctx)
      1 -> recount_past(ctx)
      _ -> wonder_about_weapons(ctx)
    end
  end

  defp heard_rumor?(ctx),
    do: :erlang.band(get_char_var(ctx, :dmdswrd_Q2, 0), @any_rumor_or_order) != 0

  defp introduce_blacksmith(ctx) do
    ctx
    |> mes("[Ghatu]")
    |> mes("I've heard of a strange")
    |> mes("blacksmith who lives in")
    |> mes("seclusion deep in the")
    |> mes("Payon Forest. The man")
    |> mes("was once famous for his")
    |> mes("legendary smithing skill...")
    |> next()
    |> mes("[Ghatu]")
    |> mes("Rumor has it that he's")
    |> mes("hiding in the mountains")
    |> mes("since too many people want to use his talents for the wrong")
    |> mes("purposes. Apparently, there is a godly quality to his weapons...")
    |> set_char_var(:event_magum, 1)
    |> close()
  end

  defp recount_past(ctx) do
    ctx
    |> mes("[Ghatu]")
    |> mes("Remember that blacksmith")
    |> mes("I told you about last time? It")
    |> mes("seems that his weapons were")
    |> mes("in such great demand because")
    |> mes("he would enchant them with ")
    |> mes("tremendously powerful magic.")
    |> next()
    |> mes("[Ghatu]")
    |> mes("However, the man was forced")
    |> mes("by the power hungry and the")
    |> mes("oppressive to create weapons")
    |> mes("for selfish and immoral ends.")
    |> mes("It's no surprise that he went")
    |> mes("into hiding in the end...")
    |> next()
    |> mes("[Ghatu]")
    |> mes("It's sad, really.")
    |> mes("That smith used to be")
    |> mes("a pretty easy going guy")
    |> mes("until he was forced to work")
    |> mes("against his will. Slowly, he became gloomy and intimidating...")
    |> next()
    |> mes("[Ghatu]")
    |> mes("But I suppose blacksmiths")
    |> mes("can never really give up the")
    |> mes("hammer. If you can manage to")
    |> mes("find him, perhaps you can ask")
    |> mes("him to forge something for you?")
    |> set_char_var(:event_magum, 5)
    |> close()
  end

  defp wonder_about_weapons(ctx) do
    ctx
    |> mes("[Ghatu]")
    |> mes("That mysterious blacksmith...")
    |> mes("I wonder how he made those")
    |> mes("enchanted weapons of his.")
    |> mes("I've heard that he might have")
    |> mes("been dabbling in the dark arts,")
    |> mes("but that doesn't seem right...")
    |> close()
  end
end
