defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Dietrich do
  @moduledoc """
  Purifies rough ores.

  ## Behavior

  - Exchanges five rough stones for one Oridecon or Elunium.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Syrus22, dafide18, Skotlex, Xantara, Masao, Euphy, Atemo and Lemongrass

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [%{map: "prt_in", x: 63, y: 69, dir: 3, sprite: 84, name: "Dietrich", scope: :shared}]

  alias Aesir.ZoneServer.Content.Npc.Functions.Orimain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Orimain.call(ctx, ["Dietrich"])
    ctx
  end
end
