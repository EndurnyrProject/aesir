defmodule Aesir.ZoneServer.Mmo.StatusEffect.MutePermissionsTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Gm.Dispatcher
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Permissions
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingShopHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WaitingRoomHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @id 3819
  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Registry.load_definitions()
    :ok
  end

  test "each restored filter restricts only its own actions, never item-cast skills" do
    :ok =
      UnitRegistry.register_player(
        PlayerState.new(%Aesir.Commons.Models.Character{id: @id}),
        self()
      )

    for {mask, denied} <- [
          {1, [:chat]},
          {2, [:skill]},
          {4, [:command]},
          {8, [:item, :pickup]},
          {16, [:room]},
          {0, []}
        ] do
      :ok = Interpreter.apply_status(:player, @id, :sc_nochat, loaded: true, val1: mask)

      gates = [
        chat: not Interpreter.can_chat?(:player, @id),
        skill: not Interpreter.can_use_skill?(:player, @id, 28),
        command: Permissions.manner_blocks?(@id, :command),
        item: not Interpreter.can_use_item?(:player, @id),
        pickup: Interpreter.has_active_flag?(:player, @id, :no_pick_item),
        room: Permissions.manner_blocks?(@id, :room)
      ]

      assert for({action, true} <- gates, do: action) == denied
      assert Interpreter.can_use_skill?(:player, @id, 28, true)
      Interpreter.remove_status(:player, @id, :sc_nochat)
    end
  end

  test "unknown commands fail before lookup, and independent blocks survive lifting a mute" do
    player = %PlayerState{character_id: @id}
    ctx = %{game_state: player, connection_pid: self()}
    :ok = StatusStorage.apply_status(:player, @id, :sc_nochat, val1: 4)
    Dispatcher.dispatch("Unknown", ctx, %{})
    assert_receive {:send, :world, {:chat_notice, %{text: "@Unknown failed."}}}
    StatusStorage.clear_unit_statuses(:player, @id)
    Dispatcher.dispatch("Unknown", put_in(ctx.game_state.action_blocks, 0x080), %{})
    assert_receive {:send, :world, {:chat_notice, %{text: "@Unknown failed."}}}
  end

  test "the room bit refuses a qualified host and a prepared shop" do
    player =
      PlayerStateFixture.build(%{
        character_id: @id,
        map_name: "test_map",
        x: 100,
        y: 100,
        stats: %{progression: %{learned_skills: %{1 => 9}}}
      })

    state = %SessionState{
      game_state: player,
      connection_pid: self(),
      vending_setup: %{setup_id: "prepared", level: 1, sp_spent: 0}
    }

    :ok = StatusStorage.apply_status(:player, @id, :sc_nochat, val1: 16)
    assert {:noreply, ^state} = WaitingRoomHandler.create(state, "Room", "", 5, true)
    assert_receive {:send, :world, {:waiting_room_create_result, %{result: 1}}}
    assert {:error, :room_restricted} = VendingShopHandler.open_shop(state, "Shop", [])
  end

  test "a mute on a corpse keeps its original mask and timer through cleansing and reapplication" do
    player = PlayerState.new(%Aesir.Commons.Models.Character{id: @id, hp: 0})
    :ok = UnitRegistry.register_player(%{player | action_state: :dead}, self())
    assert :ok = Interpreter.apply_status(:player, @id, :sc_nochat, val1: 0)

    assert %{val1: 15, tick: 60_000, expires_at: nil} =
             held = StatusStorage.get_status(:player, @id, :sc_nochat)

    Interpreter.remove_on_death(:player, @id)
    ClearBuffs.clear({:player, @id}, [:buffs, :debuffs])
    Dispel.dispel({:player, @id})
    assert {:error, _} = Interpreter.apply_status(:player, @id, :sc_nochat, [])
    assert ^held = StatusStorage.get_status(:player, @id, :sc_nochat)
  end
end
