defmodule Aesir.ZoneServer.Unit.Player.Handlers.JailLifecycleTest do
  use ExUnit.Case, async: false
  import Mimic
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @id 3822
  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Registry.load_definitions()

    player =
      PlayerState.new(%Character{
        id: @id,
        last_map: "prontera",
        last_x: 44,
        last_y: 51,
        save_map: "geffen",
        save_x: 10,
        save_y: 17
      })

    :ok = UnitRegistry.register_player(player, self())

    stub(WarpHandler, :warp, fn state, map, x, y ->
      refute held()
      {:ok, %{state | game_state: PlayerState.relocate(state.game_state, map, x, y)}}
    end)

    %{state: %SessionState{game_state: player, connection_pid: self()}}
  end

  defp held, do: StatusStorage.get_status(:player, @id, :sc_jailed)

  test "each deadline is served once, including indefinite and final minutes", %{state: state} do
    {state, {:ok, 2_147_483_647, :moved}} = SanctionHandler.jail(state, :jail)
    state = minute(state)
    assert held().val1 == 2_147_483_647
    {state, {:ok, 2, :unchanged}} = SanctionHandler.jail(state, {:jailfor, 2})
    state = minute(state)
    assert held().val1 == 1
    assert minute(state).game_state.map_name == "prontera"
    refute held()
  end

  test "failed placement keeps the sentence and does not return from outside prison", %{
    state: state
  } do
    stub(WarpHandler, :warp, fn state, "sec_pri", _, _ -> {:error, :map_unavailable, state} end)
    {state, {:ok, _, {:failed, :map_unavailable}}} = SanctionHandler.jail(state, :jail)
    assert held().return_map == "prontera"
    {_, {:ok, 0, :unchanged}} = SanctionHandler.jail(state, :unjail)
    refute held()
  end

  test "starting inside prison uses the save point and failed return never reimposes jail", %{
    state: state
  } do
    state = put_in(state.game_state.map_name, "sec_pri")
    {state, {:ok, _, :unchanged}} = SanctionHandler.jail(state, :jail)
    stub(WarpHandler, :warp, fn state, "geffen", 10, 17 -> {:error, :map_not_found, state} end)
    {_, {:ok, 0, {:failed, :map_not_found}}} = SanctionHandler.jail(state, :unjail)
    refute held()
  end

  defp minute(state) do
    at = System.monotonic_time(:millisecond)
    StatusStorage.update_next_tick(:player, @id, :sc_jailed, at)

    StatusTickManager.handle_info(
      :tick,
      %StatusTickManager.State{}
    )

    assert_receive {:sanction_tick, :sc_jailed, generation, ^at}
    state = SanctionHandler.tick(state, :sc_jailed, generation, at)
    assert state == SanctionHandler.tick(state, :sc_jailed, generation, at)
    state
  end

  test "old release cannot end a newer sentence", %{state: state} do
    assert {state, {:ok, 1, :moved}} = SanctionHandler.jail(state, {:jailfor, 1})
    assert %{map_name: "sec_pri", x: x, y: 75} = state.game_state
    assert x in [24, 49]
    old = held()
    assert {state, {:ok, 3, :unchanged}} = SanctionHandler.jail(state, {:jailfor, 2})
    assert %{val1: 3, return_map: "prontera", val2: 44, val3: 51} = current = held()
    assert current.generation != old.generation
    assert state == SanctionHandler.tick(state, :sc_jailed, old.generation, old.next_tick_at)
    assert held() == current
    assert {state, {:ok, 0, :moved}} = SanctionHandler.jail(state, {:jailfor, -4})
    assert %{map_name: "prontera", x: 44, y: 51} = state.game_state
    refute held()
  end
end
