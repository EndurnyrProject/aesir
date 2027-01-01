defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.Arena1039 do
  @moduledoc """
  Poses for souvenir pictures in the Arena reward room.

  ## Behavior

  - Hides all thirteen subjects on initialization and when a photo session ends.
  - Shows the requested emotion on the individual subject addressed by the timer.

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
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1039,
        name: "",
        scope: :shared,
        unique_name: "#arena_1039"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 714,
        name: "",
        scope: :shared,
        unique_name: "#arena_6969"
      },
      %{
        map: "prt_are_in",
        x: 94,
        y: 26,
        dir: 5,
        sprite: 714,
        name: "",
        scope: :shared,
        unique_name: "#arena_ss_2"
      },
      %{
        map: "prt_are_in",
        x: 100,
        y: 28,
        dir: 3,
        sprite: 714,
        name: "",
        scope: :shared,
        unique_name: "#arena_ss_3"
      },
      %{
        map: "prt_are_in",
        x: 102,
        y: 26,
        dir: 3,
        sprite: 714,
        name: "",
        scope: :shared,
        unique_name: "#arena_ss_4"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1272,
        name: "",
        scope: :shared,
        unique_name: "#arena_1272"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1046,
        name: "",
        scope: :shared,
        unique_name: "#arena_1046"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1115,
        name: "",
        scope: :shared,
        unique_name: "#arena_1115"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1389,
        name: "",
        scope: :shared,
        unique_name: "#arena_1389"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1492,
        name: "",
        scope: :shared,
        unique_name: "#arena_1492"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1251,
        name: "",
        scope: :shared,
        unique_name: "#arena_1251"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 1159,
        name: "",
        scope: :shared,
        unique_name: "#arena_1159"
      },
      %{
        map: "prt_are_in",
        x: 1,
        y: 1,
        dir: 5,
        sprite: 811,
        name: "",
        scope: :shared,
        unique_name: "#arena_7777"
      }
    ]

  @impl true
  def on_talk(ctx), do: ctx

  @impl true
  def on_event("OnInit", ctx) do
    ctx
    |> disablenpc("#arena_6969")
    |> disablenpc("#arena_ss_2")
    |> disablenpc("#arena_ss_3")
    |> disablenpc("#arena_ss_4")
    |> disablenpc("#arena_1272")
    |> disablenpc("#arena_1046")
    |> disablenpc("#arena_1115")
    |> disablenpc("#arena_1389")
    |> disablenpc("#arena_1492")
    |> disablenpc("#arena_1251")
    |> disablenpc("#arena_1159")
    |> disablenpc("#arena_7777")
    |> disablenpc("#arena_1039")
  end

  def on_event("OnHeart", ctx), do: emotion(ctx, :throb)
  def on_event("OnSci", ctx), do: emotion(ctx, :scissor)
  def on_event("OnBest", ctx), do: emotion(ctx, :best)
  def on_event("OnOmg", ctx), do: emotion(ctx, :huk)
  def on_event("OnKik", ctx), do: emotion(ctx, :kik)
  def on_event("OnKis", ctx), do: emotion(ctx, :chup)
end
