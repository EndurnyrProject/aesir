defmodule Aesir.ZoneServer.EntryMetricsTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.SessionAuth
  alias Aesir.ZoneServer
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Placement
  alias Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  setup do
    ref = :telemetry_test.attach_event_handlers(self(), [[:aesir, :entry]])
    on_exit(fn -> :telemetry.detach(ref) end)
    %{ref: ref}
  end

  describe "map acknowledgements" do
    setup :setup_ets_tables

    test "only completed login counts, not a repeat or a warp", %{ref: ref} do
      stub(SkillUnitManager, :snapshot_for, fn _, _, _, _, _ -> MapSet.new() end)
      Registry.load_definitions()

      player =
        PlayerState.new(%Character{
          id: 7101,
          account_id: 2000,
          name: "Visitor",
          last_map: "prontera",
          last_x: 150,
          last_y: 150,
          sex: "M"
        })

      :ok = UnitRegistry.register_player(player, self())
      state = %SessionState{game_state: player, connection_pid: self()}

      assert {:noreply, loaded} = MapLoadHandler.handle_map_loaded(state)
      assert_received {_, ^ref, %{count: 1}, %{stage: :world_entry, outcome: :success}}
      assert {:noreply, ^loaded} = MapLoadHandler.handle_map_loaded(loaded)
      warp = %{loaded.game_state | pending_map_load: :warp, map_name: "geffen"}
      assert {:noreply, _} = MapLoadHandler.handle_map_loaded(%{loaded | game_state: warp})
      refute_received {_, ^ref, _, _}
    end
  end

  @tag :capture_log
  test "unavailable map is an error, not a session rejection", %{ref: ref} do
    auth = %SessionAuth{account_id: 100, char_id: 50}
    stub(SessionManager, :validate_session, fn _, _, _ -> {:error, :session_not_found} end)
    assert {:error, :session_not_found} = ZoneServer.handle_message(auth, :control, %{})
    assert_received {_, ^ref, _, %{stage: :zone_auth, outcome: :rejected}}

    Placement.reload(maps: ["elsewhere"])
    on_exit(fn -> Placement.reload(maps: []) end)
    stub(SessionManager, :validate_session, fn _, _, _ -> {:ok, %{}} end)
    stub(SessionManager, :consume_zone_token, fn _, _, _ -> :ok end)

    stub(CharacterLoader, :load_character, fn _, _ -> {:ok, %Character{last_map: "elsewhere"}} end)

    assert {:error, :map_unavailable} = ZoneServer.handle_message(auth, :control, %{})
    assert_received {_, ^ref, _, %{stage: :zone_auth, outcome: :error}}
    refute_received {_, ^ref, _, _}
  end
end
