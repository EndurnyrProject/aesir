defmodule Aesir.ZoneServer.Content.Npc.Functions.Randomw do
  @moduledoc """
  Sends the player to a random room of the Lighthalzen cube room maze.

  ## Behavior

  - Picks one of three rooms with equal chances, which can be the room the player is leaving.
  - Always ends the calling script.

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

  import Aesir.ZoneServer.Script.Dsl

  alias Aesir.ZoneServer.Script.Ctx

  @rooms [{67, 193}, {66, 136}, {66, 74}]

  @doc "Callable rAthena global function `randomw`; throws `{:script_end, ctx}` after the warp."
  @spec call(Ctx.t(), [term()]) :: no_return()
  def call(ctx, _args) do
    {x, y} = Enum.random(@rooms)
    throw({:script_end, warp(ctx, "lhz_cube", x, y)})
  end
end
