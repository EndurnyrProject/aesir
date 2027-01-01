defmodule Aesir.ZoneServer.Content.Npc.Merchants.Refine.Krugg do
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
    spawn: [%{map: "lhz_in02", x: 278, y: 24, dir: 3, sprite: 86, name: "Krugg", scope: :shared}]

  alias Aesir.ZoneServer.Content.Npc.Functions.Phramain

  @impl true
  def on_talk(ctx) do
    {ctx, _} = Phramain.call(ctx, ["Krugg"])
    ctx
  end
end
