defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.Calbern do
  @moduledoc """
  Calbern waits on Prince Helmut, who only ever wants more beer.

  ## Credits

  - Original from rAthena, authors and Contributors
    - kobra_k88
    - L0ne_W0lf
    - Euphy
    - Capuche
    - zackdreaver

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :pre_renewal,
    spawn: [
      %{
        map: "prt_castle",
        x: 288,
        y: 208,
        dir: 4,
        sprite: 962,
        name: "Calbern",
        scope: :pre_renewal
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Calbern]")
    |> mes("How are you doing, sir?")
    |> mes("I am the servant of Prince Helmut...")
    |> mes("Calbern.")
    |> next()
    |> mes("[Helmut]")
    |> mes("Hey Calbern!")
    |> mes("Bring beer! Beer!")
    |> next()
    |> mes("[Calbern]")
    |> mes("Oops, I am so sorry.")
    |> mes("I got business...")
    |> close()
  end
end
