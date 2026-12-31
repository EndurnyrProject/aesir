defmodule Aesir.ZoneServer.Unit.Player.Handlers.ForcedSitTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.DamageDealt
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SitHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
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

  test "a viewer coming into range is shown seated only a player who sits then", ctx do
    id = ctx.state.game_state.character_id
    refute shown(id).sitting
    {:noreply, seated} = SitHandler.handle_sit(ctx.state)
    assert shown(id).sitting
    {:noreply, _standing} = SitHandler.handle_stand(seated)
    refute shown(id).sitting
  end

  describe "leaving the map beside another seated Break holder" do
    setup %{state: state} do
      state = put_in(state.game_state.sex, "M")
      player = state.game_state

      for map <- [player.map_name, "geffen"],
          do: :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 300, 300)})

      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)
      stub(StatusPersistence, :save_statuses, fn _ -> :ok end)
      stub(SkillCooldownPersistence, :save_cooldowns, fn _ -> :ok end)

      neighbor =
        build(:player_state, x: player.x + 1, action_state: :sitting, stats: player.stats)

      id = neighbor.character_id
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, neighbor, self())
      :ok = SpatialIndex.add_player(id, neighbor.x, neighbor.y, neighbor.map_name)
      %{state: state}
    end

    for status <- [:sc_sitdown_force, :sc_banana_bomb_sitdown], map <- ["prontera", "geffen"] do
      test "#{status} keeps the player seated and both rests on a warp to #{map}", ctx do
        seated = sit(ctx.state, unquote(status))
        assert seated.game_state.taekwon_rest

        assert {:ok, moved} = WarpHandler.warp(seated, unquote(map), 100, 120)

        {:noreply, moved} = MapLoadHandler.handle_map_loaded(moved)

        assert %{x: 100, action_state: :sitting, taekwon_rest: true, pending_map_load: nil} =
                 moved.game_state

        refute_received %DamageDealt{type: 3}
        refute_received {:"$gen_cast", {:action, {:taekwon_rest, :end}}}

        {:reply, :ok, standing} = StatusManager.handle_remove_status(unquote(status), moved)
        assert standing.game_state.action_state == :idle
        assert_received %DamageDealt{type: 3}
      end
    end

    test "an arriving seated player and one seated there are shown so to each other", %{
      state: state
    } do
      state = put_in(state.game_state.pending_map_load, nil)
      id = state.game_state.character_id

      %{character_id: there} =
        resident =
        build(:player_state, map_name: "geffen", x: 101, y: 120, action_state: :sitting)

      :ok = UnitRegistry.register_unit(:player, there, PlayerState, resident, self())
      :ok = SpatialIndex.add_player(there, 101, 120, "geffen")

      {:ok, moved} = state |> sit(:sc_sitdown_force) |> WarpHandler.warp("geffen", 100, 120)
      refute_received {:"$gen_cast", {:visibility, {:player_entered_view, _}}}
      {:noreply, _arrived} = MapLoadHandler.handle_map_loaded(moved)

      for entrant <- [id, there] do
        assert_received {:"$gen_cast", {:visibility, {:player_entered_view, ^entrant}}}
        assert shown(entrant).sitting
      end
    end

    for load <- [:login, nil] do
      test "its own client is told after a #{load || :warp} load only that the player sits",
           %{state: state} do
        state = put_in(state.game_state.pending_map_load, unquote(load))
        id = state.game_state.character_id
        {:ok, loading} = WarpHandler.warp(state, "geffen", 100, 120)
        seated = sit(loading, :sc_sitdown_force)
        refute_received {:send, _, {:damage_dealt, _}}

        {:noreply, _loaded} = MapLoadHandler.handle_map_loaded(seated)
        assert_received {:send, :gameplay, {:damage_dealt, %{src_id: ^id, type: 2}}}

        {:reply, :ok, stood} = StatusManager.handle_remove_status(:sc_sitdown_force, seated)
        {:noreply, _loaded} = MapLoadHandler.handle_map_loaded(stood)
        refute_received {:send, _, {:damage_dealt, _}}
      end
    end

    test "a logout stands the player once the hold it does not save has ended", ctx do
      seated = sit(ctx.state, :sc_banana_bomb_sitdown)
      :ok = PlayerSession.terminate(:normal, seated)
      assert_received %DamageDealt{type: 3}
      assert_received {:"$gen_cast", {:action, {:taekwon_rest, :end}}}
    end

    test "a logout leaves the player seated under a hold it saves", ctx do
      seated = ctx.state |> sit(:sc_banana_bomb_sitdown) |> sit(:sc_sitdown_force)
      :ok = PlayerSession.terminate(:normal, seated)
      refute_received %DamageDealt{type: 3}
      refute_received {:"$gen_cast", {:action, {:taekwon_rest, :end}}}
    end
  end

  # The spawn a player who has `id` come into view is sent.
  defp shown(id) do
    observer = build(:session_state, game_state: build(:player_state), connection_pid: self())
    {:noreply, _observer} = VisibilityHandler.entered_view(id, observer)
    assert_received {:send, :world, {:unit_spawn, %{gid: ^id} = spawn}}
    spawn
  end

  defp sit(state, status) do
    {:reply, :ok, seated} = StatusManager.handle_apply_status(status, [duration: 5000], state)
    seated
  end
end
