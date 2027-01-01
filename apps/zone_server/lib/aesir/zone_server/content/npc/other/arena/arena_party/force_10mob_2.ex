defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force10mob2 do
  @moduledoc """
  Second and last boss wave of the final room in the Izlude party arena.

  ## Behavior

  - Summons a Samurai Spector with five Shinobis once the first boss is dead.
  - Removes the survivors without clearing the stage when the arena resets.
  - Once every monster is dead, opens the exit route, announces the cleared stage and restarts
    the arena's progress counter.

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
    spawn: [%{name: "force_10mob-2", scope: :shared, unique_name: "force_10mob-2#party"}]

  @death_event "force_10mob-2#party::OnMyMobDead"

  @monsters [{1542, "Samurai Spector"} | List.duplicate({1560, "Shinobi"}, 5)]

  @impl true
  def on_event("OnEnable", ctx) do
    Enum.reduce(@monsters, ctx, fn {mob_id, name}, ctx ->
      summon_mob(ctx,
        mob_id: mob_id,
        map: "force_1-2",
        at: {16, 179},
        name: name,
        event: @death_event
      )
    end)
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, "force_1-2", @death_event) < 1, do: clear_stage(ctx), else: ctx
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)

  defp clear_stage(ctx) do
    ctx
    |> donpcevent("arena_p::OnExit")
    |> donpcevent("Slipslowrun#party::On10_End")
    |> set_server_var("arn_partyc", 0)
  end
end
