defmodule Aesir.ZoneServer.Unit.Player.DirectedEventsTest do
  # A supervised session uses the shared sandbox and unseeded registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory, only: [insert: 2]
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Gm.Commands.ResetStat
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.StatusEffect.Notifications
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CombatHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerEvents
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  test "a kill, a status change and a GM command each reach the player once" do
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)
    stub(Coordinator, :mob_died, fn _, _, _ -> :ok end)
    id = System.unique_integer([:positive])

    player =
      build(:player_state,
        character_id: id,
        map_name: "prontera",
        stats: %{current_state: %{hp: 100}, progression: %{base_level: 50}}
      )

    :ok = UnitRegistry.register_player(player, self())
    on_exit(fn -> UnitRegistry.unregister_player(id) end)
    DirectoryHelpers.receive_as(id)
    mob = build(:mob_state, mob_id: 1002, map_name: "prontera", hp: 1)

    {:noreply, %{is_dead: true}} = CombatHandler.handle_apply_damage(10, {:player, id}, mob)
    :ok = Notifications.maybe_refresh_owner(:player, id, [{:sc_poison, :removed}], [])

    :ok =
      Notifications.maybe_refresh_owner(:player, id, [{:sc_blind, :removed}],
        owner_refresh: :notify
      )

    {:ok, _reply} = ResetStat.execute([], %{game_state: player})

    assert Enum.frequencies(events()) == %{
             {:progression, :mob_kill_exp} => 1,
             {:loot, :mob_killed} => 1,
             {:loot, :mission_kill} => 1,
             {:loot, :quest_kill} => 1,
             {:stats, :status_changed} => 1,
             {:progression, :reset_stats} => 1
           }
  end

  test "a live session applies a directed reward once" do
    character = insert(:character, base_level: 60, last_map: "prontera")

    {:ok, session} =
      PlayerSupervisor.start_player(character: character, connection_pid: self())

    before = PlayerSession.get_state(session).game_state.stats.progression

    :ok =
      PlayerEvents.notify(
        character.id,
        {:progression, {:mob_kill_exp, 12, 6, :formless, :normal}}
      )

    rewarded = PlayerSession.get_state(session).game_state.stats.progression
    GenServer.stop(session)

    assert {rewarded.base_exp - before.base_exp, rewarded.job_exp - before.job_exp} == {12, 6}
  end

  test "an event for an offline player is ignored" do
    assert :ok = PlayerEvents.notify(System.unique_integer([:positive]), :inventory_changed)
  end

  defp events do
    receive do
      {kind, event} when kind in [:progression, :loot, :stats, :combat] ->
        [{kind, elem(event, 0)} | events()]

      _other ->
        events()
    after
      0 -> []
    end
  end
end
