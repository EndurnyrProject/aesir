defmodule Aesir.ZoneServer.Content.Npc.PreRe.Quests.QuestsMorocc.YoungNoble do
  @moduledoc """
  A young noble of the Walter family, one of the two conspirators in the castle.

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
        x: 156,
        y: 325,
        dir: 4,
        sprite: 86,
        name: "Young Noble",
        scope: :pre_renewal,
        unique_name: "Young Noble#valter"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: disablenpc(ctx, "Young Noble#valter")
  def on_event("OnEnable", ctx), do: enablenpc(ctx, "Young Noble#valter")
  def on_event("OnDisable", ctx), do: disablenpc(ctx, "Young Noble#valter")

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Young Noble Walter]")
    |> mes("Step aside.")
    |> mes("How dare you talk to him.")
    |> close()
  end
end
