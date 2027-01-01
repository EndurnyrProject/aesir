defmodule Aesir.ZoneServer.Content.Npc.Other.MonsterMuseum.MuseumGuide do
  @moduledoc """
  Cenia welcomes visitors to the Monster Museum.

  ## Behavior

  - Explains who founded the museum and how its glass tubes protect visitors.
  - Offers a display tip for seeing the monsters more clearly.

  ## Credits

  - Original from rAthena by Muad_Dib (The Prometheus Project) and L0ne_W0lf
  - Contributors: Lance, Haplo, Samuray22, Dr.Evil and Paradox924X

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/monster_museum.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "yuno_in03", x: 32, y: 15, dir: 3, sprite: 67, name: "Museum Guide", scope: :shared}
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, topic} =
      ctx
      |> mes("[Cenia]")
      |> mes("Welcome to the Monster Museum.")
      |> next()
      |> select(["Monster Museum?", "Tips"])

    case topic do
      1 -> ctx |> museum_history() |> farewell()
      2 -> ctx |> viewing_tip() |> farewell()
      _ -> ctx
    end
  end

  defp museum_history(ctx) do
    ctx
    |> mes("[Cenia]")
    |> mes("The Monster Museum was founded by")
    |> mes("the Sages of the Schweicherbil")
    |> mes("Magic Academy after researching")
    |> mes("every creature dwelling in the")
    |> mes("Midgard continent.")
    |> next()
    |> mes("[Cenia]")
    |> mes("In this museum, you can see every")
    |> mes("single monster in Midgard,")
    |> mes("even the ones you hardly ever encounter.")
    |> next()
    |> mes("[Cenia]")
    |> mes("The glass tubes holding monsters")
    |> mes("was developed with the latest")
    |> mes("technology as a part of the")
    |> mes("Schwarz Project. Rest assured,")
    |> mes("you'll be well protected.")
    |> next()
  end

  defp viewing_tip(ctx) do
    ctx
    |> mes("[Cenia]")
    |> mes("Please check on the Opaque option")
    |> mes("on your option windows by")
    |> mes("pressing ALT + O, if you want to")
    |> mes("see the monsters better.")
    |> next()
  end

  defp farewell(ctx) do
    ctx |> mes("[Cenia]") |> mes("Feel free to talk to me anytime.") |> close()
  end
end
