defmodule Aesir.ZoneServer.Content.Npc.Other.HugelBingo.M1a do
  @moduledoc """
  Checks a player’s Bingo plate against a called number.

  ## Behavior

  - Counts completed rows, columns and diagonals.
  - From draw 16, players with five lines can type “Bingo” to claim the win.

  ## Credits

  - Original from rAthena by SinSloth
  - Contributors: Yommy, Samuray22, Kisuka and Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/hugel_bingo.txt`
  - LLM-assisted Elixir refactor
  - Uses the seat trigger’s draw number so queued touches cannot mark the next draw.
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "1a",
        scope: :shared,
        unique_name: "1a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "2a",
        scope: :shared,
        unique_name: "2a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "3a",
        scope: :shared,
        unique_name: "3a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "4a",
        scope: :shared,
        unique_name: "4a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "5a",
        scope: :shared,
        unique_name: "5a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "6a",
        scope: :shared,
        unique_name: "6a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "7a",
        scope: :shared,
        unique_name: "7a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "8a",
        scope: :shared,
        unique_name: "8a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "9a",
        scope: :shared,
        unique_name: "9a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "10a",
        scope: :shared,
        unique_name: "10a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "11a",
        scope: :shared,
        unique_name: "11a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "12a",
        scope: :shared,
        unique_name: "12a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "13a",
        scope: :shared,
        unique_name: "13a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "14a",
        scope: :shared,
        unique_name: "14a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "15a",
        scope: :shared,
        unique_name: "15a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "16a",
        scope: :shared,
        unique_name: "16a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "17a",
        scope: :shared,
        unique_name: "17a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "18a",
        scope: :shared,
        unique_name: "18a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "19a",
        scope: :shared,
        unique_name: "19a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "20a",
        scope: :shared,
        unique_name: "20a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "21a",
        scope: :shared,
        unique_name: "21a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "22a",
        scope: :shared,
        unique_name: "22a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "23a",
        scope: :shared,
        unique_name: "23a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "24a",
        scope: :shared,
        unique_name: "24a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 49,
        y: 125,
        dir: 0,
        sprite: 139,
        name: "25a",
        scope: :shared,
        unique_name: "25a#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "1b",
        scope: :shared,
        unique_name: "1b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "2b",
        scope: :shared,
        unique_name: "2b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "3b",
        scope: :shared,
        unique_name: "3b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "4b",
        scope: :shared,
        unique_name: "4b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "5b",
        scope: :shared,
        unique_name: "5b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "6b",
        scope: :shared,
        unique_name: "6b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "7b",
        scope: :shared,
        unique_name: "7b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "8b",
        scope: :shared,
        unique_name: "8b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "9b",
        scope: :shared,
        unique_name: "9b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "10b",
        scope: :shared,
        unique_name: "10b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "11b",
        scope: :shared,
        unique_name: "11b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "12b",
        scope: :shared,
        unique_name: "12b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "13b",
        scope: :shared,
        unique_name: "13b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "14b",
        scope: :shared,
        unique_name: "14b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "15b",
        scope: :shared,
        unique_name: "15b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "16b",
        scope: :shared,
        unique_name: "16b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "17b",
        scope: :shared,
        unique_name: "17b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "18b",
        scope: :shared,
        unique_name: "18b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "19b",
        scope: :shared,
        unique_name: "19b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "20b",
        scope: :shared,
        unique_name: "20b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "21b",
        scope: :shared,
        unique_name: "21b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "22b",
        scope: :shared,
        unique_name: "22b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "23b",
        scope: :shared,
        unique_name: "23b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "24b",
        scope: :shared,
        unique_name: "24b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 53,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "25b",
        scope: :shared,
        unique_name: "25b#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "1c",
        scope: :shared,
        unique_name: "1c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "2c",
        scope: :shared,
        unique_name: "2c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "3c",
        scope: :shared,
        unique_name: "3c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "4c",
        scope: :shared,
        unique_name: "4c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "5c",
        scope: :shared,
        unique_name: "5c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "6c",
        scope: :shared,
        unique_name: "6c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "7c",
        scope: :shared,
        unique_name: "7c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "8c",
        scope: :shared,
        unique_name: "8c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "9c",
        scope: :shared,
        unique_name: "9c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "10c",
        scope: :shared,
        unique_name: "10c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "11c",
        scope: :shared,
        unique_name: "11c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "12c",
        scope: :shared,
        unique_name: "12c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "13c",
        scope: :shared,
        unique_name: "13c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "14c",
        scope: :shared,
        unique_name: "14c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "15c",
        scope: :shared,
        unique_name: "15c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "16c",
        scope: :shared,
        unique_name: "16c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "17c",
        scope: :shared,
        unique_name: "17c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "18c",
        scope: :shared,
        unique_name: "18c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "19c",
        scope: :shared,
        unique_name: "19c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "20c",
        scope: :shared,
        unique_name: "20c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "21c",
        scope: :shared,
        unique_name: "21c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "22c",
        scope: :shared,
        unique_name: "22c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "23c",
        scope: :shared,
        unique_name: "23c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "24c",
        scope: :shared,
        unique_name: "24c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 51,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "25c",
        scope: :shared,
        unique_name: "25c#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "1d",
        scope: :shared,
        unique_name: "1d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "2d",
        scope: :shared,
        unique_name: "2d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "3d",
        scope: :shared,
        unique_name: "3d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "4d",
        scope: :shared,
        unique_name: "4d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "5d",
        scope: :shared,
        unique_name: "5d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "6d",
        scope: :shared,
        unique_name: "6d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "7d",
        scope: :shared,
        unique_name: "7d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "8d",
        scope: :shared,
        unique_name: "8d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "9d",
        scope: :shared,
        unique_name: "9d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "10d",
        scope: :shared,
        unique_name: "10d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "11d",
        scope: :shared,
        unique_name: "11d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "12d",
        scope: :shared,
        unique_name: "12d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "13d",
        scope: :shared,
        unique_name: "13d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "14d",
        scope: :shared,
        unique_name: "14d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "15d",
        scope: :shared,
        unique_name: "15d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "16d",
        scope: :shared,
        unique_name: "16d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "17d",
        scope: :shared,
        unique_name: "17d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "18d",
        scope: :shared,
        unique_name: "18d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "19d",
        scope: :shared,
        unique_name: "19d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "20d",
        scope: :shared,
        unique_name: "20d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "21d",
        scope: :shared,
        unique_name: "21d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "22d",
        scope: :shared,
        unique_name: "22d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "23d",
        scope: :shared,
        unique_name: "23d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "24d",
        scope: :shared,
        unique_name: "24d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 46,
        y: 116,
        dir: 0,
        sprite: 139,
        name: "25d",
        scope: :shared,
        unique_name: "25d#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "1e",
        scope: :shared,
        unique_name: "1e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "2e",
        scope: :shared,
        unique_name: "2e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "3e",
        scope: :shared,
        unique_name: "3e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "4e",
        scope: :shared,
        unique_name: "4e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "5e",
        scope: :shared,
        unique_name: "5e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "6e",
        scope: :shared,
        unique_name: "6e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "7e",
        scope: :shared,
        unique_name: "7e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "8e",
        scope: :shared,
        unique_name: "8e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "9e",
        scope: :shared,
        unique_name: "9e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "10e",
        scope: :shared,
        unique_name: "10e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "11e",
        scope: :shared,
        unique_name: "11e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "12e",
        scope: :shared,
        unique_name: "12e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "13e",
        scope: :shared,
        unique_name: "13e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "14e",
        scope: :shared,
        unique_name: "14e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "15e",
        scope: :shared,
        unique_name: "15e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "16e",
        scope: :shared,
        unique_name: "16e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "17e",
        scope: :shared,
        unique_name: "17e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "18e",
        scope: :shared,
        unique_name: "18e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "19e",
        scope: :shared,
        unique_name: "19e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "20e",
        scope: :shared,
        unique_name: "20e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "21e",
        scope: :shared,
        unique_name: "21e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "22e",
        scope: :shared,
        unique_name: "22e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "23e",
        scope: :shared,
        unique_name: "23e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "24e",
        scope: :shared,
        unique_name: "24e#bingo",
        trigger: {1, 1}
      },
      %{
        map: "que_bingo",
        x: 45,
        y: 121,
        dir: 0,
        sprite: 139,
        name: "25e",
        scope: :shared,
        unique_name: "25e#bingo",
        trigger: {1, 1}
      }
    ]

  alias Aesir.ZoneServer.Content.Npc.Functions.FuncBingo
  alias Aesir.ZoneServer.EtsTable

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    for seat <- ~w(a b c d e), number <- 1..25, reduce: ctx do
      ctx -> disablenpc(ctx, "#{number}#{seat}#bingo")
    end
  end

  def on_event("OnTouch", ctx) do
    {draw, _seat} = Integer.parse(strnpcinfo(ctx, 1))
    number = Enum.fetch!(get_server_var(ctx, "bingo", []), draw - 1)
    plate = get_temp_var(ctx, :bingoplate, [])

    if length(plate) == 25 do
      marked = Enum.map(plate, fn n -> if n == number, do: 99, else: n end)
      lines = completed_lines(marked)

      ctx =
        ctx
        |> set_temp_var(:bingoplate, marked)
        |> set_temp_var(:bingowin, lines)
        |> mes("[ #{num_suffix(ctx, draw)} Number - #{number} ]")
        |> FuncBingo.display(marked)
        |> mes("[Currently Finished Lines - #{lines} ]")

      if draw >= 16 and lines >= 5, do: ask_for_bingo(ctx, draw), else: close(ctx)
    else
      ctx
    end
  end

  defp completed_lines(plate) do
    rows = Enum.chunk_every(plate, 5)
    columns = Enum.zip_with(rows, & &1)
    diagonals = [Enum.take_every(plate, 6), Enum.map(4..20//4, &Enum.at(plate, &1))]
    Enum.count(rows ++ columns ++ diagonals, fn line -> Enum.all?(line, &(&1 == 99)) end)
  end

  defp ask_for_bingo(ctx, draw) do
    {ctx, answer} =
      ctx
      |> next()
      |> mes("We just have made 5 lines!")
      |> mes("Say ^ff0000Bingo^000000!")
      |> mes("W-we just matched")
      |> mes("5 numbers in a row!")
      |> mes("Quickly, say ''^FF0000Bingo^000000!''")
      |> mes("Remember, you'll only")
      |> mes("have one chance to say it!")
      |> input(:string)

    ctx = set_temp_var(ctx, :"bingoyell$", answer)

    cond do
      answer != "Bingo" ->
        ctx
        |> next()
        |> mes("I'm sorry, but you")
        |> mes("said it wrong. Next time,")
        |> mes("make sure that you yell")
        |> mes("out the word, ''^FF0000Bingo^000000,'' okay?")
        |> close()

      claim_win() ->
        ctx
        |> donpcevent("start2#bingo::OnStop")
        |> set_server_temp_var("bingowinner$", char_name(ctx, 0))
        |> set_server_temp_var("bingoresult", draw)
        |> donpcevent("win1a#bingo::OnWin")
        |> close()

      get_server_temp_var(ctx, "hu_bingoa", 0) == 6 ->
        ctx
        |> next()
        |> mes("Oh no! I'm sorry, but")
        |> mes("someone already yelled")
        |> mes("''bingo'' before you did.")
        |> mes("I'm sorry, but you missed")
        |> mes("your chance! Better luck,")
        |> mes("next time, alright?")
        |> close()

      true ->
        close(ctx)
    end
  end

  # Player interactions run concurrently. Only the first answer can advance a ready game.
  defp claim_win do
    table = EtsTable.table_for(:server_temp_vars)
    :ets.select_replace(table, [{{"hu_bingoa", 5}, [], [{{"hu_bingoa", 6}}]}]) == 1
  end
end
