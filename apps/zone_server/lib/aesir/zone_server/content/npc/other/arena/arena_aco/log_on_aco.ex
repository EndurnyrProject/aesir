defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaAco.LogOnAco do
  @moduledoc """
  Lets a GM reset the best times of the Acolyte Class courses.

  ## Behavior

  - Requires GM level 99 and the control password.
  - Resets the Acolyte record or one of the four Priest level records to 8 minutes, held by
    "Default".
  - Reports an incorrect password when the input is zero or canceled, and ends silently on a
    wrong number.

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
        map: "arena_room",
        x: 195,
        y: 5,
        dir: 3,
        sprite: 802,
        name: "log-on-aco",
        scope: :shared,
        unique_name: "log-on-aco#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc
  alias Aesir.ZoneServer.Script.Rathena

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, -1} -> ctx |> mes("^3355FFIncorrect Password.^000000") |> close()
      {ctx, 0} -> ctx
      {ctx, _} -> choose_record(ctx)
    end
  end

  defp choose_record(ctx) do
    ctx =
      ctx
      |> mes("[!!CAUTION!!]")
      |> mes("^3355FFThe following menu")
      |> mes("the record for that")
      |> mes("particular mode in the")
      |> mes("Arena Acolyte Class Mode.^000000")
      |> next()

    max_level = if Rathena.truthy?(checkre(ctx, 0)), do: "160", else: "99"

    {ctx, choice} =
      select(ctx, [
        "Cancel",
        "Acolyte",
        "~level 70",
        "~level 80",
        "~level 90",
        "~level #{max_level}"
      ])

    case choice do
      1 -> ctx |> mes("^3355FFCommand has") |> mes("been canceled.^000000") |> close()
      2 -> reset_record(ctx, "arn_acotop", "arn_acotopn$")
      3 -> reset_record(ctx, "arn_pritop60", "arn_pritopn60$")
      4 -> reset_record(ctx, "arn_pritop70", "arn_pritopn70$")
      5 -> reset_record(ctx, "arn_pritop80", "arn_pritopn80$")
      6 -> reset_record(ctx, "arn_pritop90", "arn_pritopn90$")
      _ -> ctx
    end
  end

  defp reset_record(ctx, time_var, name_var) do
    ctx |> set_server_var(time_var, 480) |> set_server_var(name_var, "Default") |> close()
  end
end
