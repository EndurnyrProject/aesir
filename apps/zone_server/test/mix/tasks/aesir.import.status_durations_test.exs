defmodule Mix.Tasks.Aesir.Import.StatusDurationsTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Aesir.Import.StatusDurations

  test "reads each status's lookup skill table, keeping the last declared fields" do
    statuses = [
      %{"Status" => "Blessing", "DurationLookup" => "AL_BLESSING"},
      %{"Status" => "Gospel", "DurationLookup" => "PA_GOSPEL"},
      %{"Status" => "Stun", "DurationLookup" => "NPC_STUNATTACK"},
      %{"Status" => "Provoke", "DurationLookup" => "SM_PROVOKE"},
      %{"Status" => "Provoke", "Icon" => "EFST_PROVOKE"},
      %{"Status" => "Weight50"},
      %{"Status" => "Missing", "DurationLookup" => "XX_UNKNOWN"}
    ]

    skills = [
      %{
        "Name" => "AL_BLESSING",
        "Duration1" => [%{"Level" => 1, "Time" => 60_000}, %{"Level" => 3, "Time" => 100_000}]
      },
      %{"Name" => "PA_GOSPEL", "Duration1" => 60_000},
      %{"Name" => "PA_GOSPEL", "Duration2" => 10_000},
      %{"Name" => "SM_PROVOKE", "Duration1" => 30_000},
      %{"Name" => "NPC_STUNATTACK"}
    ]

    assert StatusDurations.convert(statuses, skills) == [
             %{
               "id" => "sc_blessing",
               "skill" => "AL_BLESSING",
               "durations" => [60_000, 0, 100_000]
             },
             %{"id" => "sc_gospel", "skill" => "PA_GOSPEL", "durations" => [60_000]},
             %{"id" => "sc_gospel_neutral", "skill" => "PA_GOSPEL", "durations" => [60_000]},
             %{"id" => "sc_gospel_slow", "skill" => "PA_GOSPEL", "durations" => [60_000]},
             %{"id" => "sc_provoke", "skill" => "SM_PROVOKE", "durations" => [30_000]},
             %{"id" => "sc_stun", "skill" => "NPC_STUNATTACK", "durations" => []}
           ]
  end
end
