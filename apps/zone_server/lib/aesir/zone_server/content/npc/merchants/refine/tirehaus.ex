defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Tirehaus do
  @moduledoc """
  Sells tempering metals.

  ## Behavior

  - Offers Phracon and Emveretarcon in quantities of up to 500.

  ## Credits

  - Original from rAthena, authors and contributors:
    - Syrus22, dafide18, Skotlex, Xantara, Masao, Euphy, Atemo and Lemongrass

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "ein_in01", x: 15, y: 87, dir: 3, sprite: 86, name: "Tirehaus", scope: :shared}
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.Phramain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Phramain.call(ctx, ["Tirehaus"])
    ctx
  end
end
