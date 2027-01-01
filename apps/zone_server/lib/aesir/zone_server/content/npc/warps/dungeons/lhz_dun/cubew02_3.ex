defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.LhzDun.Cubew023 do
  @moduledoc """
  West exit of room 2 in the Lighthalzen cube room maze.

  ## Behavior

  - Sends the player to one of three maze rooms at random.

  ## Credits

  - Original from rAthena, authors and Contributors
    - Sara-chan
    - Lupus
    - Azazel
    - Justin84
    - Daegaladh
    - Poki#3
    - Vicious
    - MasterOfMuppets
    - Toms
    - L0ne_W0lf

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script warps/dungeons/lhz_dun.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "lhz_cube",
        x: 59,
        y: 136,
        dir: 0,
        sprite: 45,
        name: "cubew02-3",
        scope: :shared,
        trigger: {1, 1}
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Randomw
  alias Aesir.ZoneServer.Script.Ctx

  @impl true
  @spec on_talk(Ctx.t()) :: no_return()
  def on_talk(ctx), do: Randomw.call(ctx, [])
end
