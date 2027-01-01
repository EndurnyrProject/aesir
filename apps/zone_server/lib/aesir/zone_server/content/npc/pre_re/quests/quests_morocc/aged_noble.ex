defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.AgedNoble do
  @moduledoc """
  An aged noble of the Richard family, one of the two conspirators in the castle.

  ## Behavior

  - Hidden until an appraiser overhears the conspiracy, and hidden again when it ends.
  - Brushes off anyone who talks to him.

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
        x: 157,
        y: 323,
        dir: 3,
        sprite: 880,
        name: "Aged Noble",
        scope: :pre_renewal,
        unique_name: "Aged Noble#rihart"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Aged Noble#rihart")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Aged Noble#rihart")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Aged Noble#rihart")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Aged Noble Richard]")
    |> mes("Hmm-hmm.")
    |> mes("What an indecorous person!")
    |> close()
  end
end
