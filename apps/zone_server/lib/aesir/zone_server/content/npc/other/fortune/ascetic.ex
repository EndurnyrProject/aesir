defmodule Aesir.ZoneServer.Content.Npc.Other.Fortune.Ascetic do
  @moduledoc """
  Kissy-Kissy tells visitors about training to become a fortune teller.

  ## Behavior

  - Greets passersby briefly and tells the full story when approached directly.

  ## Credits

  - Original from rAthena, authors and contributors
    - L0ne_W0lf
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/fortune.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "payon_in03",
        x: 118,
        y: 119,
        dir: 1,
        sprite: 101,
        name: "Ascetic",
        scope: :shared,
        trigger: {2, 2}
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Kissy-Kissy]")
    |> mes("NyangNyangNyang~")
    |> mes("NyaNyangNyaNyag~")
    |> next()
    |> mes("[Kissy-Kissy]")
    |> mes("I decided to become a fortune teller")
    |> mes("when I was young and came to the city")
    |> mes("and devoted myself to training.")
    |> mes("I was in agony because of my slow progress.")
    |> next()
    |> mes("[Kissy-Kissy]")
    |> mes("I came because I heard many ")
    |> mes("fortunetellers gather here in Payon,")
    |> mes("but nobody will tell me anything~")
    |> mes("Waaah~ so sad~")
    |> next()
    |> mes("[Kissy-Kissy]")
    |> mes("NyangNyangNyang~")
    |> mes("NyaNyangNyaNyang~")
    |> next()
    |> mes("[Kissy-Kissy]")
    |> mes("Kiss me~~")
    |> close()
  end

  @impl true
  def on_event("OnTouch_", ctx) do
    ctx
    |> mes("[Kissy-Kissy]")
    |> mes("NyangNyangNyang~")
    |> mes("NyaNyangNyaNyang~")
    |> mes("Kissy me~")
    |> close()
  end
end
