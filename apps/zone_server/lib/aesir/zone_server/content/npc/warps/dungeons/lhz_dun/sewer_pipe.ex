defmodule Aesir.ZoneServer.Content.Npc.Warps.Dungeons.LhzDun.SewerPipe do
  @moduledoc """
  Sewage pipe in Lighthalzen that leads to the cube rooms under the city.

  ## Behavior

  - Describes the pipe to everyone.
  - Offers to enter only to players whose quest progress has opened this way in.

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
        map: "lighthalzen",
        x: 313,
        y: 301,
        dir: 0,
        sprite: 111,
        name: "Sewer Pipe",
        scope: :shared,
        unique_name: "Sewer Pipe#lt"
      }
    ]

  @entrance_opened 512

  @impl true
  def on_talk(ctx) do
    ctx = describe_pipe(ctx)

    if entrance_opened?(ctx), do: offer_entry(ctx), else: close(ctx)
  end

  defp describe_pipe(ctx) do
    ctx
    |> mes("^3355FFYou found some sort")
    |> mes("of large sewage pipe.")
    |> mes("Naturally, the stench")
    |> mes("emanating from inside")
    |> mes("the pipe is barely endurable.^000000")
  end

  defp entrance_opened?(ctx),
    do: :erlang.band(get_char_var(ctx, :MISC_QUEST, 0), @entrance_opened) != 0

  defp offer_entry(ctx) do
    {ctx, choice} = ctx |> next() |> select(["Enter", "Cancel"])

    if choice == 1, do: warp(ctx, "lhz_cube", 231, 17), else: close(ctx)
  end
end
