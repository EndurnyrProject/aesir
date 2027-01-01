defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.MoskDun.Soldier1 do
  @moduledoc """
  Csar's soldiers who guard Baba Yaga's hut when they are called out.

  ## Behavior

  - Hidden at startup; the entrance to the hut shows and hides each soldier by event.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Kisuka
    - $ephiroth
    - Capuche

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "mosk_dun02",
        x: 53,
        y: 215,
        dir: 3,
        sprite: 966,
        name: "Soldier1",
        scope: :shared,
        unique_name: "Soldier1#mos"
      },
      %{
        map: "mosk_dun02",
        x: 50,
        y: 217,
        dir: 3,
        sprite: 966,
        name: "Soldier2",
        scope: :shared,
        unique_name: "Soldier2#mos"
      },
      %{
        map: "mosk_dun02",
        x: 56,
        y: 217,
        dir: 5,
        sprite: 966,
        name: "Soldier3",
        scope: :shared,
        unique_name: "Soldier3#mos"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: hideonnpc(ctx, strnpcinfo(ctx, 0))
  def on_event("OnEnable", ctx), do: hideoffnpc(ctx, strnpcinfo(ctx, 0))

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Soldier]")
    |> mes("We're the Csar's soldiers.")
    |> mes("We're called out for emergencies,")
    |> mes("don't disturb us anymore.")
    |> close()
  end
end
