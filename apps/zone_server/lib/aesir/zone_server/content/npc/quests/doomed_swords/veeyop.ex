defmodule Aesir.ZoneServer.Content.Npc.Quests.DoomedSwords.Veeyop do
  @moduledoc """
  Veeyop shares the legend of Mysteltainn.

  ## Behavior

  - Records the Mysteltainn rumor needed to commission that sword.
  - Lets a player who already met Ghatu's introduction approach the blacksmith.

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
        map: "prontera",
        x: 197,
        y: 188,
        dir: 2,
        sprite: 50,
        name: "Veeyop",
        scope: :shared,
        unique_name: "Veeyop#magum"
      }
    ]

  @rumor 1

  @impl true
  def on_talk(ctx) do
    if :erlang.band(get_char_var(ctx, :dmdswrd_Q2, 0), @rumor) != 0 do
      ctx
      |> mes("[Veeyop]")
      |> mes("You know, talking")
      |> mes("about Mysteltainn and")
      |> mes("the death of Baldur just...")
      |> mes("It didn't occur to me until")
      |> mes("now just how morbid it all")
      |> mes("sounds. Yeah, yeah, I know.")
      |> close()
    else
      ctx
      |> mes("[Veeyop]")
      |> mes("Have you heard the")
      |> mes("legend of Mysteltainn?")
      |> mes("It's a tree, known for being")
      |> mes("the only thing able to harm")
      |> mes("Baldur, god of light. In fact,")
      |> mes("just a twig from it killed him.")
      |> next()
      |> mes("[Veeyop]")
      |> mes("Now, I'm not sure if this")
      |> mes("is true, but I've heard that")
      |> mes("someone actually forged")
      |> mes("a sword so powerful, it's")
      |> mes("worthy of the name,")
      |> mes("''Mysteltainn.''")
      |> next()
      |> mes("[Veeyop]")
      |> mes("There's only one person")
      |> mes("in the world who can forge")
      |> mes("that Mysteltainn sword. I...")
      |> mes("I think he used to live in")
      |> mes("Prontera, but then he moved")
      |> mes("away for some weird reason.")
      |> learn_about_blacksmith()
      |> record_rumor()
      |> close()
    end
  end

  defp learn_about_blacksmith(ctx) do
    if get_char_var(ctx, :event_magum, 0) == 1,
      do: set_char_var(ctx, :event_magum, 5),
      else: ctx
  end

  defp record_rumor(ctx) do
    rumors = get_char_var(ctx, :dmdswrd_Q2, 0)
    set_char_var(ctx, :dmdswrd_Q2, :erlang.bor(rumors, @rumor))
  end
end
