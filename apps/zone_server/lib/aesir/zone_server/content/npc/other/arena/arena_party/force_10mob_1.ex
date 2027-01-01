defmodule Aesir.ZoneServer.Content.Npc.Other.Arena.ArenaParty.Force10mob1 do
  @moduledoc """
  First boss of the final room in the Izlude party arena.

  ## Behavior

  - Summons either an Evil Snake Lord or a Dracula, with equal chance, when a party enters.
  - Removes the boss without advancing the fight when the arena resets.
  - Starts the second boss wave once the boss is dead.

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
    spawn: [%{name: "force_10mob-1", scope: :shared, unique_name: "force_10mob-1#party"}]

  @death_event "force_10mob-1#party::OnMyMobDead"

  @impl true
  def on_event("OnEnable", ctx) do
    {mob_id, name, cell} =
      case Enum.random(1..2) do
        1 -> {1529, "Evil Snake Lord", {16, 179}}
        2 -> {1530, "Dracula", {24, 179}}
      end

    summon_mob(ctx,
      mob_id: mob_id,
      map: "force_1-2",
      at: cell,
      name: name,
      event: @death_event
    )
  end

  def on_event("OnReset", ctx), do: killmonster(ctx, "force_1-2", @death_event)

  def on_event("OnMyMobDead", ctx) do
    if mobcount(ctx, "force_1-2", @death_event) < 1,
      do: donpcevent(ctx, "force_10mob-2#party::OnEnable"),
      else: ctx
  end

  @impl true
  def on_talk(ctx), do: on_event("OnEnable", ctx)
end
