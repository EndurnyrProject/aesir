defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.StaffAco1 do
  @moduledoc """
  Staff member who sees off players who failed the Acolyte class Arena stage.

  ## Behavior

  - Gives 1 Arena Point, unless the balance is exactly 30,000.
  - Sends the player back to the Arena lobby.

  ## Credits

  - Original from rAthena, authors and Contributors
    - L0ne_W0lf
    - Kisuka
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_aco.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "prt_are_in",
        x: 181,
        y: 83,
        dir: 3,
        sprite: 67,
        name: "Staff",
        scope: :shared,
        unique_name: "Staff#aco-1"
      }
    ]

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Staff]")
    |> mes("Nice work!")
    |> mes("You might have failed")
    |> mes("the Time Attack battle,")
    |> mes("but you still earned a")
    |> mes("small Arena Point reward~")
    |> next()
    |> give_consolation_point()
    |> mes("[Staff]")
    |> mes("Well, let me guide")
    |> mes("you back outside.")
    |> mes("I hope you enjoyed")
    |> mes("your battle in the area~")
    |> close2()
    |> specialeffect2(:exit)
    |> warp("arena_room", 100, 75)
  end

  defp give_consolation_point(ctx) do
    case get_char_var(ctx, :arena_point, 0) do
      30_000 ->
        ctx
        |> mes("[Staff]")
        |> mes("Wait, I'm sorry, but you")
        |> mes("have too many Arena Points.")
        |> mes("Since you've reached the point")
        |> mes("limitation, I can't give you any point rewards until you spend")
        |> mes("some of your Arena Points.")
        |> next()

      points ->
        set_char_var(ctx, :arena_point, points + 1)
    end
  end
end
