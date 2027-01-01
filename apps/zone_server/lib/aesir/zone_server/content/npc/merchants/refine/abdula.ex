defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Abdula do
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
    spawn: [%{map: "morocc_in", x: 72, y: 32, dir: 6, sprite: 99, name: "Abdula", scope: :shared}]

  alias Aesir.ZoneServer.Content.Npc.Functions.Orimain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Orimain.call(ctx, ["Abdula"])
    ctx
  end
end
