defmodule Aesir.ZoneServer.Content.Npc.Other.ComodoGambling.Devellin do
  @moduledoc """
  Devellin explains why Kachua is willing to trade her valuables for diamonds.

  ## Credits

  - Original from rAthena by Reddozen, Cypress and Zefris
  - Contributors: MasterOfMuppets, Lupus, ultramage, Paradox924X, L0ne_W0lf, Kisuka, Masao,
    Euphy and Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/comodo_gambling.txt`
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "comodo", x: 204, y: 148, dir: 7, sprite: 90, name: "Devellin", scope: :shared}
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Devellin]")
    |> mes("It seems some traveller showed")
    |> mes(
      "a huge diamond to Kachua a while ago. Ever since then, all she's been talking about is diamonds and how much she wants them."
    )
    |> next()
    |> mes("[Devellin]")
    |> mes(
      "She's been getting pretty obsessive about it, which scares me. It seems she's more than willing to sacrifice anything she owns for a diamond."
    )
    |> next()
    |> mes("[Devellin]")
    |> mes(
      "She's the type of person who'll do anything to get what she wants. I'm worried that she might give away something far more valuable than a diamond in exchange..."
    )
    |> close()
  end
end
