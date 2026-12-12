defmodule Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandlerTest do
  @moduledoc """
  Covers the owner-directed self sync on initial map load: the spawn and
  visibility flows only carry a unit's sprite state and status icons to other
  observers, so the map-load ack must tell the owner about state restored at
  login (the cart re-mounted by `load_on_spawn`, persisted statuses).
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.NavigationEnded
  alias Aesir.Net.ParamChange
  alias Aesir.Net.QuestEntry
  alias Aesir.Net.QuestList
  alias Aesir.Net.StatusChange
  alias Aesir.Net.UnitStateChange
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Navigation.Session
  alias Aesir.ZoneServer.Npc.Warp
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Player.Handlers.MapLoadHandler
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.QuestLog
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  @char_id 7100

  setup do
    stub(SkillUnitManager, :snapshot_for, fn _observer_id, _map, _x, _y, _range ->
      MapSet.new()
    end)

    Registry.load_definitions()
    :ok = UnitRegistry.register_player(PlayerState.new(character()), self())
    :ok
  end

  defp character do
    %Character{
      id: @char_id,
      account_id: 2000,
      name: "Merchy",
      last_map: "prontera",
      last_x: 150,
      last_y: 150,
      sex: "M",
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10,
      base_level: 50,
      job_level: 50,
      class: 0,
      hp: 800,
      sp: 300
    }
  end

  defp session_state do
    %SessionState{
      game_state: PlayerState.new(character()),
      connection_pid: self()
    }
  end

  test "the initial load enters the map with the invincibility already published" do
    state = session_state()
    assert state.game_state.pending_map_load == :login

    {:noreply, loaded} = MapLoadHandler.handle_map_loaded(state)

    assert SpatialIndex.get_unit_position(:player, @char_id) == {:ok, {150, 150, "prontera"}}
    assert loaded.game_state.pending_map_load == nil
    assert Invincibility.active?({:player, @char_id})
    assert Invincibility.active?(loaded.game_state)
  end

  describe "guild castle regeneration on the login landing" do
    setup do
      :ok = CastleStore.init()
      {:ok, castle} = CastleDb.by_map("aldeg_cas01")

      :ok =
        CastleStore.hydrate(%{
          castle.id => %{
            guild_id: 10,
            economy: 0,
            defense: 0,
            invested_economy: 0,
            invested_defense: 0
          }
        })
    end

    test "landing in a castle the guild owns grants the bonus" do
      state = session_state()
      state = %{state | game_state: %{state.game_state | map_name: "aldeg_cas01", guild_id: 10}}

      {:noreply, loaded} = MapLoadHandler.handle_map_loaded(state)

      assert loaded.castle_regen_map == "aldeg_cas01"
    end

    test "the warp acknowledgement grants it for a relocation that carried only the game state" do
      state = session_state()

      game_state = %{
        state.game_state
        | map_name: "aldeg_cas01",
          guild_id: 10,
          pending_map_load: :warp
      }

      {:noreply, loaded} = MapLoadHandler.handle_map_loaded(%{state | game_state: game_state})

      assert loaded.castle_regen_map == "aldeg_cas01"
    end

    test "landing elsewhere grants nothing" do
      state = session_state()
      state = %{state | game_state: %{state.game_state | guild_id: 10}}

      {:noreply, loaded} = MapLoadHandler.handle_map_loaded(state)

      assert loaded.castle_regen_map == nil
    end
  end

  test "a warp re-entry is on the destination map before the acknowledgement returns" do
    state = session_state()
    game_state = %{state.game_state | map_name: "geffen", x: 120, y: 100, pending_map_load: :warp}

    {:noreply, _loaded} = MapLoadHandler.handle_map_loaded(%{state | game_state: game_state})

    assert SpatialIndex.get_unit_position(:player, @char_id) == {:ok, {120, 100, "geffen"}}
  end

  test "the player is on the map before the spawn-cell warp runs" do
    warp = %Warp{
      id: "spawn_warp",
      map: "prontera",
      to_map: "geffen",
      x: 150,
      y: 150,
      xs: 1,
      ys: 1,
      to_x: 120,
      to_y: 100
    }

    stub(Warps, :for_map, fn "prontera" -> {:ok, [warp]} end)

    {:noreply, _loaded} = MapLoadHandler.handle_map_loaded(session_state())

    assert SpatialIndex.get_unit_position(:player, @char_id) == {:ok, {150, 150, "prontera"}}
    assert_received {:"$gen_cast", {:movement, {:warp, "geffen", 120, 100}}}
  end

  test "an ack from a player already on its map changes nothing" do
    {:noreply, loaded} = MapLoadHandler.handle_map_loaded(session_state())
    timer = loaded.game_state.invincible_timer
    flush_mailbox()

    assert {:noreply, ^loaded} = MapLoadHandler.handle_map_loaded(loaded)

    assert loaded.game_state.invincible_timer == timer
    refute_received :refresh_quest_info
    refute_received {:send, _channel, _packet}
  end

  defp flush_mailbox do
    receive do
      _message -> flush_mailbox()
    after
      0 -> :ok
    end
  end

  test "initial load reports zero next cost at the primary cap and normal cost below it" do
    state = session_state()
    state = put_in(state.game_state.stats.base_stats.str, 99)
    {:noreply, _state} = MapLoadHandler.handle_map_loaded(state)

    ustr = StatusParams.ustr()
    uagi = StatusParams.uagi()
    assert_received {:send, _channel, {:param_change, %ParamChange{var_id: ^ustr, value: cost}}}
    assert cost == 0
    assert_received {:send, _channel, {:param_change, %ParamChange{var_id: ^uagi, value: 2}}}
  end

  test "the initial load sends the owner their zeny" do
    state = session_state()
    state = put_in(state.game_state.zeny, 12_345)
    {:noreply, _state} = MapLoadHandler.handle_map_loaded(state)

    zeny = StatusParams.zeny()
    assert_received {:send, _channel, {:param_change, %ParamChange{var_id: ^zeny, value: 12_345}}}
  end

  test "the initial load sends the owner their own restored sprite state" do
    :ok = StatusStorage.apply_status(:player, @char_id, :sc_push_cart, val1: 5, val2: 1)

    {:noreply, _state} = MapLoadHandler.handle_map_loaded(session_state())

    cart1_bit = Option.id(:cart1)

    assert_received {:send, _channel,
                     {:unit_state_change,
                      %UnitStateChange{unit_id: @char_id, effect_state: ^cart1_bit}}}
  end

  test "the initial load backfills the owner's own status icons" do
    :ok = StatusStorage.apply_status(:player, @char_id, :sc_blessing, val1: 10, duration: 60_000)

    {:noreply, _state} = MapLoadHandler.handle_map_loaded(session_state())

    assert_received {:send, _channel,
                     {:status_change, %StatusChange{unit_id: @char_id, on: true}}}
  end

  test "a player with no statuses gets an all-zero self state and no icons" do
    {:noreply, _state} = MapLoadHandler.handle_map_loaded(session_state())

    assert_received {:send, _channel,
                     {:unit_state_change, %UnitStateChange{unit_id: @char_id, effect_state: 0}}}

    refute_received {:send, _channel, {:status_change, _}}
  end

  test "the initial load sends the owner their loaded quest log" do
    state = session_state()

    quest_log = %{7393 => %QuestLog.Entry{state: :active, counts: [], deadline: nil}}
    game_state = %{state.game_state | quest_log: quest_log}

    {:noreply, _state} = MapLoadHandler.handle_map_loaded(%{state | game_state: game_state})

    assert_received {:send, _channel,
                     {:quest_list, %QuestList{quests: [%QuestEntry{quest_id: 7393, state: 1}]}}}
  end

  test "a quest-less character gets an empty quest list" do
    {:noreply, _state} = MapLoadHandler.handle_map_loaded(session_state())

    assert_received {:send, _channel, {:quest_list, %QuestList{quests: []}}}
  end

  test "the initial load replaces visible skill units with the manager snapshot" do
    expect(SkillUnitManager, :snapshot_for, fn @char_id, "prontera", 150, 150, range ->
      assert is_integer(range)
      MapSet.new([11, 12])
    end)

    # The entry's visibility pass reconciles the snapshot with the units in range.
    stub(SkillUnit, :in_range, fn "prontera", 150, 150, _range, @char_id, _party ->
      [%{group_id: 11}, %{group_id: 12}]
    end)

    reject(&SkillUnitManager.sync_view/3)

    {:noreply, state} = MapLoadHandler.handle_map_loaded(session_state())

    assert state.game_state.visible_skill_units == MapSet.new([11, 12])
  end

  test "the warp load branch advances an active navigation" do
    route =
      build(:navigation_route,
        legs: [
          build(:navigation_leg,
            index: 0,
            map: "prontera",
            cells: [{150, 150}],
            exit_portal: "prt_to_gef",
            next_map: "geffen"
          ),
          build(:navigation_leg,
            index: 1,
            map: "geffen",
            arrive: {10, 10}
          )
        ]
      )

    state = session_state()
    game_state = %{state.game_state | map_name: "geffen", x: 10, y: 10, pending_map_load: :warp}
    navigation = build(:navigation_session, target: {:map, "geffen"}, route: route)
    state = %{state | game_state: game_state, navigation: navigation}

    assert {:noreply, updated} = MapLoadHandler.handle_map_loaded(state)

    assert updated.game_state.pending_map_load == nil
    assert updated.navigation == nil
    assert_received {:send, :world, {:navigation_ended, %NavigationEnded{}}}
  end

  test "a same-map teleport reaches the navigation hook" do
    route =
      build(:navigation_route,
        legs: [
          build(:navigation_leg,
            index: 0,
            map: "prontera",
            cells: [{150, 150}],
            arrive: {151, 150}
          )
        ]
      )

    state = session_state()
    game_state = %{state.game_state | x: 151, pending_map_load: :warp}
    old_ref = make_ref()

    navigation =
      build(:navigation_session, ref: old_ref, target: {:map, "prontera"}, route: route)

    state = %{state | game_state: game_state, navigation: navigation}

    assert {:noreply, updated} = MapLoadHandler.handle_map_loaded(state)
    assert %Session{ref: new_ref, route: nil} = updated.navigation
    refute new_ref == old_ref
    assert_receive {:navigation, {:routed, ^new_ref, {:error, :already_there}}}
  end
end
