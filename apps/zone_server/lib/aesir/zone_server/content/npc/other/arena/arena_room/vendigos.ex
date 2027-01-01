defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaRoom.Vendigos do
  @moduledoc """
  Vendigos answers Arena questions and announces new records to the lobby.

  ## Behavior

  - Explains solo and party stages, how Arena Points work, and the player's current balance.
  - Returns to the help menu after each answer until the player cancels.
  - Announces new records for all four solo stages and the party stage.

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
      %{map: "arena_room", x: 94, y: 93, dir: 5, sprite: 97, name: "Vendigos", scope: :shared}
    ]

  @impl true
  def on_event("OnLineRec_50", ctx), do: announce_record(ctx, 50)
  def on_event("OnLineRec_60", ctx), do: announce_record(ctx, 60)
  def on_event("OnLineRec_70", ctx), do: announce_record(ctx, 70)
  def on_event("OnLineRec_80", ctx), do: announce_record(ctx, 80)

  def on_event("OnLineRec_pt", ctx) do
    party_name = get_server_var(ctx, "arena_pttopn$", "")

    mapannounce(
      ctx,
      "arena_room",
      "Party #{party_name} has renewed the top record in the Arena Time Force Battle. Congratulations!",
      0
    )
  end

  @impl true
  def on_talk(ctx) do
    ctx
    |> mes("[Vendigos]")
    |> mes("Welcome to the world of Arena, the battle against a time limit.")
    |> mes("My name is Vendigos, I am here to help you.")
    |> next()
    |> mes("[Vendigos]")
    |> mes("If you have any questions, feel free to ask me.")
    |> next()
    |> help_menu()
  end

  defp announce_record(ctx, level) do
    holder = get_server_var(ctx, "arena_#{level}topn$", "")

    mapannounce(
      ctx,
      "arena_room",
      "#{holder} has renewed the top record in the Arena Time Force Battle level #{level}. Congratulations!",
      0
    )
  end

  defp help_menu(ctx) do
    {ctx, choice} =
      select(ctx, ["How to challenge", "About Arena Points", "My Current Arena Points", "Cancel"])

    case choice do
      1 ->
        ctx
        |> mes("[Vendigos]")
        |> mes(
          "There are two different kinds of arena mode such as ^3131FFPlayer Mode^000000 and ^3131FFParty Mode^000000."
        )
        |> next()
        |> mes("[Vendigos]")
        |> mes(
          "^3131FFPlayer Mode^000000 consists of 4 different stages based on character level from 50~80."
        )
        |> mes("For a party with 5 members, they can participate in ^3131FFParty Mode^000000.")
        |> next()
        |> mes("[Vendigos]")
        |> mes(
          "For ^3131FFeach Player Mode Stage^000000, characters who are 20 levels higher than the level requirement on each stage cannot enter. This is to prevent high level characters preoccupying a low level stage."
        )
        |> next()
        |> mes("[Vendigos]")
        |> mes(
          "There are the NPCs for Player Mode Stages from 12 o'clock direction to the reversed clock direction."
        )
        |> mes(
          "While you're waiting in a chat room, you will be automatically guided to an arena room by the waiting order."
        )
        |> offer_more_help()

      2 ->
        ctx
        |> mes("[Vendigos]")
        |> mes("Let me explain about the ^3131FFArena Point^000000.")
        |> mes(
          "It is a reward point for players who ^3131FFsuccessfully cleared a arena stage^000000, a player can possess the maximum 30,000 points."
        )
        |> next()
        |> mes("[Vendigos]")
        |> mes(
          "Even if you did not clear a stage due to time-over or other errors, you will be given a very small amount of arena points."
        )
        |> next()
        |> mes("[Vendigos]")
        |> mes("Regarding the use of Arena Points,")
        |> mes(
          "we are providing various services such as souvenir photograph services through an NPC named Givu."
        )
        |> offer_more_help()

      3 ->
        ctx = mes(ctx, "[Vendigos]")

        ctx =
          ctx
          |> mes("Let me check #{char_name(ctx, 0)}'s current arena points.")
          |> next()
          |> mes("[Vendigos]")

        ctx
        |> mes(
          "#{char_name(ctx, 0)} has total ^3131FF#{get_char_var(ctx, :arena_point, 0)}^000000 points."
        )
        |> next()
        |> mes("[Vendigos]")
        |> mes(
          "If you wish to know how to use arena points, please refer to the 2nd menu ^3131FF'About Arena Points'^000000."
        )
        |> offer_more_help()

      4 ->
        ctx
        |> mes("[Vendigos]")
        |> mes("Okay then,")
        |> mes("please have")
        |> mes("a good time.")
        |> close()

      _ ->
        ctx
    end
  end

  defp offer_more_help(ctx) do
    ctx
    |> next()
    |> mes("[Vendigos]")
    |> mes("Is there anything")
    |> mes("more I can help you with?")
    |> next()
    |> help_menu()
  end
end
