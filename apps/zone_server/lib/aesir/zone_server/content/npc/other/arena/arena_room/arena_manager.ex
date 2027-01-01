defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.ArenaManager do
  @moduledoc """
  Lets a GM restart the Izlude Arena stages and change their record times.

  ## Behavior

  - Requires GM level 99 and the control password.
  - Restarts the waiting room of a level stage or of the party stage after a confirmation.
  - Overwrites the minutes and seconds of a stage's top record with the values the GM enters.

  ## Credits

  - Original from rAthena, authors and Contributors
    - SinSloth
    - L0ne_W0lf
    - Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script other/arena/arena_room.txt
  - LLM-assisted Elixir refactor
  - Fixed the record variables of the level stages: the original writes `$top50min` and
    `$top50sec` (and the same for 60, 70 and 80), which nothing else reads, so the change never
    reached the record. The stages and the Arena Record Staff use `$top_50min` and `$top_50sec`,
    as the original already does for the party stage with `$top_ptmin` and `$top_ptsec`.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "sec_in02",
        x: 72,
        y: 180,
        dir: 3,
        sprite: 802,
        name: "Arena Manager",
        scope: :shared,
        unique_name: "Arena Manager#arena"
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FGmNpc

  @stages ["Lv 50", "Lv 60", "Lv 70", "Lv 80", "Party Mode"]

  @impl true
  def on_talk(ctx) do
    case FGmNpc.call(ctx, [1357, 0]) do
      {ctx, -1} -> cancel(ctx)
      {ctx, 0} -> ctx |> mes("Password is incorrect.") |> close()
      {ctx, _} -> main_menu(ctx)
    end
  end

  defp main_menu(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Arena Manager]")
      |> mes("Select an option.")
      |> next()
      |> select(["Restart arena", "Rearrange the Ranking Time"])

    case choice do
      1 -> choose_restart(ctx)
      2 -> confirm_rearrange(ctx)
      _ -> ctx
    end
  end

  defp choose_restart(ctx) do
    {ctx, choice} = select(ctx, @stages)

    case choice do
      1 -> confirm_restart(ctx, "Lv 50", "Lv50 Waiting Room::OnStart")
      2 -> confirm_restart(ctx, "Lv 60", "Lv60 Waiting Room::OnStart")
      3 -> confirm_restart(ctx, "Lv 70", "Lv70 Waiting Room::OnStart")
      4 -> confirm_restart(ctx, "Lv 80", "Lv80 Waiting Room::OnStart")
      5 -> confirm_restart(ctx, "party", "Ponox::OnStart")
      _ -> ctx
    end
  end

  defp confirm_restart(ctx, stage, event) do
    {ctx, choice} =
      ctx
      |> mes("[Arena Manager]")
      |> mes("== Caution ==")
      |> mes("You have chosen to restart #{stage} arena stage.")
      |> mes("Do you wish to proceed?")
      |> next()
      |> select(["Yes", "No"])

    case choice do
      1 ->
        ctx
        |> donpcevent(event)
        |> mes("[Arena Manager]")
        |> mes("The arena stage has been successfuly reactivated.")
        |> close()

      2 ->
        cancel(ctx)

      _ ->
        ctx
    end
  end

  defp confirm_rearrange(ctx) do
    {ctx, choice} =
      ctx
      |> mes("[Arena Manager]")
      |> mes("== Caution ==")
      |> mes(
        "^CE0000You have chosen to rearrange the ranking time. Make sure this is not a good decision unless if something serious was happened!^000000"
      )
      |> next()
      |> mes("[Arena Manager]")
      |> mes("Are you sure you want to rearrange the ranking time?")
      |> next()
      |> select(["No", "Yes"])

    case choice do
      1 -> ctx |> mes("[Arena Manager]") |> mes("Phew~ :)") |> close()
      2 -> choose_record(ctx)
      _ -> ctx
    end
  end

  defp choose_record(ctx) do
    {ctx, choice} = select(ctx, @stages)

    case choice do
      1 -> rearrange_record(ctx, "Lv 50", "$top_50min", "$top_50sec")
      2 -> rearrange_record(ctx, "Lv 60", "$top_60min", "$top_60sec")
      3 -> rearrange_record(ctx, "Lv 70", "$top_70min", "$top_70sec")
      4 -> rearrange_record(ctx, "Lv 80", "$top_80min", "$top_80sec")
      5 -> rearrange_record(ctx, "party", "$top_ptmin", "$top_ptsec")
      _ -> ctx
    end
  end

  defp rearrange_record(ctx, stage, min_var, sec_var) do
    {ctx, minutes} =
      ctx
      |> mes("[Arena Manager]")
      |> mes("Please enter a value for minutes first and then seconds.")
      |> next()
      |> input(:int)

    {ctx, seconds} = ctx |> setd(min_var, minutes) |> input(:int)
    ctx = setd(ctx, sec_var, seconds)

    ctx
    |> mes("[Arena Manager]")
    |> mes(
      "Current #{stage} ranker's play time has been rearranged to ^FF0000#{getd(ctx, min_var)}^000000 minutes and ^FF0000#{getd(ctx, sec_var)}^000000 seconds."
    )
    |> close()
  end

  defp cancel(ctx) do
    ctx |> mes("[Arena Manager]") |> mes("Command has been canceled.") |> close()
  end
end
