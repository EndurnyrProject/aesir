defmodule Aesir.ZoneServer.Content.Npc.Quests.Newgears.M2004Headgears.AlarmMaskMan2 do
  @moduledoc """
  One of the masked figures that stay hidden until the Muscle Man poses.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Dj-Yhn
    - Qwadrat
    - Lupus
    - Evera
    - KarLaeda
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "alde_alche",
        x: 89,
        y: 184,
        dir: 0,
        sprite: 1193,
        name: " ",
        scope: :shared,
        unique_name: " #Alarm Mask Man2"
      }
    ]

  @impl true
  def on_event("OnInit", ctx), do: hide(ctx)

  @impl true
  def on_talk(ctx), do: hide(ctx)

  defp hide(ctx), do: disablenpc(ctx, " #Alarm Mask Man2")
end
