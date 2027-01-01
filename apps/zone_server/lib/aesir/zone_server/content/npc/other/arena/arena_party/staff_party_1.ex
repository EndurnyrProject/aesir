defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.StaffParty1 do
  @moduledoc """
  Staff member who sees off parties who failed the Party Arena stage.

  ## Behavior

  - Gives 1 Arena Point, unless the balance is exactly 30,000.
  - Sends the player back to the Arena lobby.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - Samuray22
    - Inkfish
    - L0ne_w0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_party.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 181,
        y: 135,
        dir: 3,
        sprite: 67,
        name: "Staff",
        scope: :shared,
        unique_name: "Staff#party-1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("You did a good job.")
    |> mes(
      "Even if you have failed to clear a time attack battle, I will reward you with a small amount of arena points."
    )
    |> next()
    |> award_point()
    |> mes("[Staff]")
    |> mes("Let me guide you outside. I hope you had a good time.")
    |> close2()
    |> specialeffect2(:hit5)
    |> warp("arena_room", 100, 75)
  end

  defp award_point(ctx) do
    points = get_char_var(ctx, :arena_point, 0)

    if points == 30_000 do
      ctx
      |> mes("[Staff]")
      |> mes("Uh huh!")
      |> mes("You already have enough arena points.")
      |> mes(
        "Please spend some arena points later. When I see you next time, I will make sure to give you some reward."
      )
      |> next()
    else
      set_char_var(ctx, :arena_point, points + 1)
    end
  end
end
