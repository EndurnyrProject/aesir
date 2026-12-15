defmodule Aesir.ZoneServer.Unit.Player.Handlers.ForcedSitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Broadcast, :to_in_range, fn _, _, _, _, packet ->
      send(self(), packet)
      :ok
    end)

    player =
      build(:player_state,
        stats: %{
          progression: %{job_id: 4046, base_level: 45, job_level: 20, learned_skills: %{422 => 1}}
        }
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    {:ok, state: build(:session_state, game_state: player)}
  end

  test "Banana Bomb stops a chase and cancels the next swing before sitting", %{state: state} do
    timer = Process.send_after(self(), :swing, 60_000)

    chasing = %{
      state.game_state
      | action_state: :combat_moving,
        movement_state: :moving,
        walk_path: [{151, 150}],
        combat_target_id: 7,
        continuous_attack_timer: timer
    }

    {:reply, :ok, seated} =
      StatusManager.handle_apply_status(:sc_banana_bomb_sitdown, [duration: 5000], %{
        state
        | game_state: chasing
      })

    assert seated.game_state.action_state == :sitting
    assert seated.game_state.movement_state == :standing
    assert seated.game_state.walk_path == []
    assert seated.game_state.combat_target_id == nil
    refute Process.read_timer(timer)
  end

  test "a forced sit leaves an existing cast running", %{state: state} do
    {:ok, casting} = PlayerState.transition_to(state.game_state, :casting, %{skill_id: 19})

    {:reply, :ok, seated} =
      StatusManager.handle_apply_status(:sc_sitdown_force, [duration: 5000], %{
        state
        | game_state: casting
      })

    assert seated.game_state.action_state == :sitting
    assert seated.game_state.casting == casting.casting
  end

  test "overlapping effects sit once and only the last end allows standing", %{state: state} do
    {:reply, :ok, seated} =
      StatusManager.handle_apply_status(:sc_sitdown_force, [duration: 5000], state)

    assert seated.game_state.action_state == :sitting
    assert_received %DamageDealt{type: 2}
    assert {:noreply, ^seated} = SitHandler.handle_stand_request(seated)

    {:reply, :ok, both} =
      StatusManager.handle_apply_status(:sc_banana_bomb_sitdown, [duration: 5000], seated)

    refute_received %DamageDealt{type: 2}
    {:reply, :ok, held} = StatusManager.handle_remove_status(:sc_sitdown_force, both)
    assert held.game_state.action_state == :sitting
    assert {:noreply, ^held} = SitHandler.handle_stand_request(held)
    refute_received %DamageDealt{type: 3}

    {:reply, :ok, standing} = StatusManager.handle_remove_status(:sc_banana_bomb_sitdown, held)
    assert standing.game_state.action_state == :idle
    assert_received %DamageDealt{type: 3}
  end
end
