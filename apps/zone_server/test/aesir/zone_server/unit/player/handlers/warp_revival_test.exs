defmodule Aesir.ZoneServer.Unit.Player.Handlers.WarpRevivalTest do
  use ExUnit.Case, async: false
  use Mimic
  import Aesir.TestEtsSetup
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"away", MapData.new("away", 300, 300)})
    on_exit(fn -> Placement.reload(maps: []) end)
    Placement.reload(config: [zones: %{"elsewhere" => ["away"]}])

    stub(CharacterPersistence, :update_stats, fn _, v, _ ->
      send(self(), {:saved, v})
      :ok
    end)

    :ok
  end

  test "only a known map triggers recovery, even when its zone is down" do
    for {job, hp} <- [{0, 51}, {1, 2}] do
      before = corpse(job)
      assert {:error, :map_not_found, ^before} = WarpHandler.warp(before, "unknown", 1, 1)
      assert {:error, :map_unavailable, after_warp} = WarpHandler.warp(before, "away", 1, 1)
      assert after_warp.game_state.action_state == :idle
      assert after_warp.game_state.map_name == "prontera"
      assert after_warp.game_state.stats.current_state.hp == hp
      assert_received {:saved, %{hp: ^hp, sp: 37}}
      assert {:error, :map_unavailable, ^after_warp} = WarpHandler.warp(after_warp, "away", 1, 1)
      refute_received {:saved, _}
    end
  end

  test "no fee is charged for an unavailable destination" do
    state = put_in(corpse(1).game_state.zeny, 100)
    assert {:noreply, updated} = WarpHandler.handle_warp_with_fee("away", 1, 1, 50, state)
    assert updated.game_state.zeny == 100
    assert updated.game_state.action_state == :idle
  end

  test "disabled revival preserves the corpse" do
    stub(Config, :revive_onwarp?, fn -> false end)
    before = corpse(0)
    assert {:error, :map_unavailable, ^before} = WarpHandler.warp(before, "away", 1, 1)
    refute_received {:saved, _}
  end

  defp corpse(job) do
    stats = %Stats{
      progression: %PlayerProgression{job_id: job, base_level: 1},
      current_state: %CurrentState{hp: 0, sp: 37, ap: 0},
      derived_stats: %DerivedStats{max_hp: 100, max_sp: 50, max_ap: 0}
    }

    %SessionState{
      game_state: %PlayerState{
        character_id: 1000,
        account_id: 2000,
        character_name: "Host",
        sex: "M",
        map_name: "prontera",
        x: 150,
        y: 150,
        dir: 0,
        stats: stats,
        action_state: :dead
      },
      connection_pid: self()
    }
  end
end
