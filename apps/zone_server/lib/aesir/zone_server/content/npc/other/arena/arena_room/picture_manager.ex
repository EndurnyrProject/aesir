defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.PictureManager do
  @moduledoc """
  Lets a GM free Givu's souvenir picture service when it is stuck as in use.

  ## Behavior

  - Requires GM level 99 and the control password.
  - Clears the flag that makes Givu turn players away while a picture is in progress.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "sec_in02",
        x: 72,
        y: 171,
        dir: 3,
        sprite: 802,
        name: "Picture Manager",
        scope: :shared,
        unique_name: "Picture Manager#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, -1} -> say_and_close(ctx, "Command has been canceled.")
      {ctx, 0} -> say_and_close(ctx, "Password is incorrect.")
      {ctx, _} -> reset_menu(ctx)
    end
  end

  defp reset_menu(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Picture Manager]")
      |> mes("Would you like to reset Picture Reward variable to 0?")
      |> next()
      |> select(["Cancel", "Yes"])

    case choice do
      1 ->
        say_and_close(ctx, "You have canceled your request.")

      2 ->
        ctx
        |> mes("[Picture Manager]")
        |> mes("Picture rewarding reseted.")
        |> set_server_temp_var("arena_picture", 0)
        |> close()

      _ ->
        ctx
    end
  end

  defp say_and_close(ctx, line) do
    ctx |> mes("[Picture Manager]") |> mes(line) |> close()
  end
end
