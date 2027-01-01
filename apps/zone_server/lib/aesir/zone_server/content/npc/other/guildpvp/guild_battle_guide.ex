defmodule Aesir.ZoneServer.Content.Npc.Other.Guildpvp.GuildBattleGuide do
  @moduledoc """
  Sends players to one of five guild battle maps.

  ## Behavior

  - Players choose a map and a team. The team determines which side they enter from.
  - Confirming moves the player after the dialogue closes. Declining leaves them in the lobby.

  ## Credits

  - Original from rAthena by L0ne_W0lf, optimized by Euphy

  ## Adaptation

  - Transpiled by mix aesir.import.npcs from rAthena script `other/guildpvp.txt`
  - LLM-assisted Elixir refactor
  """

  use Aesir.ZoneServer.Npc,
    scope: :shared,
    spawn: [
      %{
        map: "pvp_y_room",
        x: 77,
        y: 85,
        dir: 4,
        sprite: 105,
        name: "Guild Battle Guide",
        scope: :shared
      }
    ]

  @impl true
  def on_talk(ctx) do
    {ctx, arena} =
      ctx
      |> mes("[Guild Battle Guide]")
      |> mes("How are you doing?")
      |> mes("I'm the Guild Battle Guide")
      |> mes("for the new PvP maps.")
      |> mes("Let me know to which map")
      |> mes("you want me to move you.")
      |> next()
      |> select(["Map 1", "Map 2", "Map 3", "Map 4", "Map 5"])

    {ctx, team} =
      ctx
      |> mes("[Guild Battle Guide]")
      |> mes("You've chosen Map #{arena}.")
      |> mes("Now, which team are")
      |> mes("you on? You can choose")
      |> mes("either Team 1 or Team 2.")
      |> next()
      |> select(["Team 1", "Team 2"])

    {ctx, choice} =
      ctx
      |> mes("[Guild Battle Guide]")
      |> mes("Alright, I'll move you")
      |> mes("to Map #{arena} as a member")
      |> mes("of Team #{team}. Are you ready")
      |> mes("to be transported there now?")
      |> next()
      |> select(["Yes", "No"])

    if choice == 1 do
      {x, y} = landing(arena, team)

      ctx
      |> mes("[Guild Battle Guide]")
      |> mes("Great! Have a good time~")
      |> close2()
      |> warp("guild_vs#{arena}", x, y)
    else
      ctx
      |> mes("[Guild Battle Guide]")
      |> mes("Alright, I hope to")
      |> mes("see you again on")
      |> mes("the PvP fields!")
      |> close()
    end
  end

  defp landing(arena, team) do
    {team_one_x, team_two_x, y} =
      case arena do
        1 -> {7, 91, 49}
        2 -> {9, 90, 49}
        3 -> {16, 83, 50}
        4 -> {8, 91, 49}
        5 -> {20, 79, 50}
      end

    {if(team == 1, do: team_one_x, else: team_two_x), y}
  end
end
