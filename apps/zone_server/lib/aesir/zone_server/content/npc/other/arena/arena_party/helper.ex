defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Helper do
  @moduledoc """
  Iriff, who starts the Party Arena battle from the staging room.

  ## Behavior

  - Talks to one player at a time and stays silent for the others.
  - On acceptance, leaves the room, prepares the battle map and opens the way in.
  - On refusal, waits for the next player.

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
        x: 76,
        y: 87,
        dir: 3,
        sprite: 67,
        name: "Helper",
        scope: :shared,
        unique_name: "Helper#party",
        trigger: {4, 4}
      }
    ]

  @impl true
  def on_talk(ctx) do
    if get_server_var(ctx, "arn_partywait", 0) == 0 do
      offer_battle(ctx)
    else
      ctx
    end
  end

  @impl true
  def on_event("OnEnter", ctx), do: enablenpc(ctx, "Helper#party")
  def on_event("OnStop", ctx), do: disablenpc(ctx, "Helper#party")
  def on_event("OnInit", ctx), do: set_server_var(ctx, "arn_partywait", 0)

  defp offer_battle(ctx) do
    {ctx, choice} =
      ctx
      |> set_server_var("arn_partywait", 1)
      |> emotion(:surprise)
      |> mes("[Helper Iriff]")
      |> mes("Good day, challengers!")
      |> mes("You are in the party arena waiting room.")
      |> next()
      |> mes("[Helper Iriff]")
      |> mes("Only one person at a time is allowed to stay in this waiting room.")
      |> mes("Would you like to start a battle now?")
      |> next()
      |> select(["No", "Yes"])

    case choice do
      1 ->
        ctx
        |> set_server_var("arn_partywait", 0)
        |> mes("[Helper Iriff]")
        |> mes("I see.")
        |> mes("However, please remember you have only a limited amount of time.")
        |> close()

      2 ->
        ctx
        |> mes("[Helper Iriff]")
        |> mes("Thank you, let me start a battle.")
        |> mes("A warp portal leading to the arena room will be open.")
        |> mes(
          "I hope you will survive until the end of the battle and engrave your name on the list of honor..."
        )
        |> close2()
        |> donpcevent("toarena#party::OnEnter")
        |> donpcevent("Helper#party::OnStop")
        |> donpcevent("arena_p::OnStart")

      _ ->
        ctx
    end
  end
end
