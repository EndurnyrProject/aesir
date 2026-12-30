defmodule Aesir.ZoneServer.Mmo.Combat.DelayedHitMapChangeTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Impact
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit.Landing
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables

  setup do
    owner = build(:player_state, map_name: "prontera")

    hom =
      build(:homunculus_state,
        world_gid: 7101,
        owner_character_id: owner.character_id,
        owner_session_pid: self(),
        lifecycle: :active,
        map_name: "prontera",
        x: 100,
        y: 100
      )

    target = build(:mob_state, instance_id: 9601, map_name: "prontera", x: 101, y: 100)
    :ok = UnitRegistry.register_unit(:homunculus, 7101, HomunculusState, hom, self())
    :ok = SpatialIndex.add_unit(:homunculus, 7101, 100, 100, "prontera")
    :ok = UnitRegistry.register_unit(:mob, 9601, MobState, target, self())
    :ok = SpatialIndex.add_unit(:mob, 9601, 101, 100, "prontera")
    now = System.monotonic_time(:millisecond)

    impact = %Impact{
      token: make_ref(),
      target: {:mob, 9601},
      target_pid: self(),
      started_at: now,
      max_distance: 15
    }

    landing = %Landing{
      at: now + 500,
      caster: {:homunculus, 7101},
      impact: impact,
      land: fn source, _target ->
        send(self(), :landed)
        source
      end
    }

    :ok = DelayedHit.track(landing)
    {:ok, session: build(:session_state, game_state: owner, homunculus: hom), landing: landing}
  end

  test "an active companion's hit drops when its owner leaves the map", %{
    session: session,
    landing: landing
  } do
    detached = StateCommit.detach(session)
    moved = put_in(detached.game_state.map_name, "geffen")
    {:noreply, _} = CombatActionHandler.land_hits(moved, landing.at)
    refute_received :landed
    refute DelayedHit.pending?()
  end

  for lifecycle <- [:rested, :dead] do
    test "a #{lifecycle} companion's hit lands from the old map", %{
      session: session,
      landing: landing
    } do
      offline = %{session.homunculus | lifecycle: unquote(lifecycle)}
      departed = StateCommit.clear_presence(session, offline)
      moved = put_in(departed.game_state.map_name, "geffen")
      {:noreply, _} = CombatActionHandler.land_hits(moved, landing.at)
      assert_received :landed
      refute DelayedHit.pending?()
    end
  end

  test "the ledger stays pending through the final callback", %{
    session: session,
    landing: landing
  } do
    last = %{
      landing
      | at: landing.at + 1,
        land: fn source, _ ->
          assert DelayedHit.pending?()
          send(self(), :last)
          source
        end
    }

    :ok = DelayedHit.track(last)
    {:noreply, session} = CombatActionHandler.land_hits(session, landing.at)
    assert_received :landed
    assert DelayedHit.pending?()
    {:noreply, _} = CombatActionHandler.land_hits(session, last.at)
    assert_received :last
    refute DelayedHit.pending?()
  end
end
