defmodule Aesir.ZoneServer.Unit.Player.Handlers.MuteLifecycleTest do
  use Aesir.DataCase, async: false
  import Aesir.Factory, only: [insert: 2]
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.SanctionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Registry.load_definitions()
    character = insert(:castle_owner_character, name: "Quiet", class: 7)
    player = PlayerState.new(character)
    :ok = UnitRegistry.register_player(player, self())
    %{state: %SessionState{game_state: player, connection_pid: self()}, id: character.id}
  end

  @tag :capture_log
  test "a failed character write leaves chat available", %{state: state, id: id} do
    Repo.delete!(Repo.get!(Character, id))
    assert {^state, {:error, :save_failed}} = SanctionHandler.mute(state, {:mute, 5})
    refute StatusStorage.has_status?(:player, id, :sc_nochat)
  end

  test "adjustment keeps the pending minute", %{state: state, id: id} do
    {state, {:ok, -3}} = SanctionHandler.mute(state, {:mute, 3})
    at = System.monotonic_time(:millisecond)
    StatusStorage.update_next_tick(:player, id, :sc_nochat, at)
    pending = StatusStorage.get_status(:player, id, :sc_nochat)
    {state, {:ok, -2}} = SanctionHandler.mute(state, {:mute, -1})
    assert pending == StatusStorage.get_status(:player, id, :sc_nochat)
    state = SanctionHandler.tick(state, :sc_nochat, pending.generation, at)
    assert state.game_state.manner == -1
    assert Repo.get!(Character, id).manner == -1
    {state, {:ok, 0}} = SanctionHandler.mute(state, :unmute)
    assert {^state, {:error, :not_muted}} = SanctionHandler.mute(state, :unmute)
    {state, {:ok, -1}} = SanctionHandler.mute(state, {:mute, 1})
    assert ^state = SanctionHandler.tick(state, :sc_nochat, pending.generation, at)
    generation = StatusStorage.get_status(:player, id, :sc_nochat).generation
    StatusStorage.update_next_tick(:player, id, :sc_nochat, at)
    state = SanctionHandler.tick(state, :sc_nochat, generation, at)
    assert state.game_state.manner == 0
    refute StatusStorage.has_status?(:player, id, :sc_nochat)
  end
end
