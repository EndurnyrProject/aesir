defmodule Aesir.ZoneServer.Content.Npc.Merchants.WanderPetFood.BerryToe do
  @moduledoc """
  Companion of the Pet Enthusiast who plays a dark visual effect when clicked.

  ## Credits

  - Original from rAthena, authors and Contributors
    - rAthena Dev Team

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{map: "prontera", x: 220, y: 218, dir: 3, sprite: 955, name: "Berry Toe", scope: :shared}
    ]

  @impl true
  def on_talk(ctx), do: specialeffect(ctx, :changedark)
end
