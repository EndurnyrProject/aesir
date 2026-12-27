defmodule Aesir.ZoneServer.Unit.Player.HatEffectsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.UnitHatEffects
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.VisibilityHandler
  alias Aesir.ZoneServer.Unit.Player.HatEffects
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    player = build(:player_state, pending_map_load: nil)
    :ok = UnitRegistry.register_player(player, self())
    %{state: %SessionState{connection_pid: self(), game_state: player}}
  end

  test "a change is shown once and its repeat is not", %{state: state} do
    gid = state.game_state.character_id

    on = HatEffects.set(state, 12, true)
    assert_received {:send, :world, {:unit_hat_effects, packet}}
    assert packet == %UnitHatEffects{gid: gid, enabled: true, effect_ids: [12]}
    assert HatEffects.set(on, 12, true) == on
    refute_received {:send, :world, {:unit_hat_effects, _}}

    off = HatEffects.set(on, 12, false)
    assert_received {:send, :world, {:unit_hat_effects, %{enabled: false, effect_ids: [12]}}}
    assert off.game_state.hat_effects == []
  end

  @tag game_mode: :renewal
  test "a costume turns its effect on when worn and off when taken off", %{state: state} do
    character = %Character{id: 77_001, name: "Wearer", class: 0, base_level: 99, job_level: 1}
    # Costume Flutter Butterfly, whose effect is HAT_EF_FLUTTER_BUTTERFLY (12).
    costume = %InventoryItem{id: 1, nameid: 5914, amount: 1, identify: 1}
    player = %{PlayerState.new(character) | inventory: %{0 => costume}, pending_map_load: nil}
    :ok = UnitRegistry.register_player(player, self())
    stub(InventoryOps, :apply_change, fn 77_001, _old, new, _change -> {:ok, new} end)

    {:noreply, worn} = EquipmentHandler.handle_equip(0, 4096, %{state | game_state: player})
    assert worn.game_state.inventory[0].equip > 0
    assert_received {:send, :world, {:unit_hat_effects, %{enabled: true, effect_ids: [12]}}}
    assert {:ok, {_module, %{hat_effects: [12]}, _pid}} = UnitRegistry.get_unit(:player, 77_001)

    {:noreply, bare} = EquipmentHandler.handle_unequip(0, worn)
    assert_received {:send, :world, {:unit_hat_effects, %{enabled: false, effect_ids: [12]}}}
    refute_received {:send, :world, {:unit_hat_effects, _}}
    assert bare.game_state.hat_effects == []
  end

  test "an observer gets every active effect after the spawn", %{state: state} do
    worn = state |> HatEffects.set(12, true) |> HatEffects.set(40, true)
    observer = %{state | game_state: build(:player_state, pending_map_load: nil)}
    flush()

    VisibilityHandler.entered_view(worn.game_state.character_id, observer)

    assert {:messages, messages} = Process.info(self(), :messages)
    bodies = for {:send, :world, {tag, body}} <- messages, do: {tag, body}
    assert [{:unit_spawn, _}, {:unit_hat_effects, packet} | _] = bodies
    assert packet.effect_ids == [12, 40]
  end

  test "the login change waits for the map load", %{state: state} do
    loading = put_in(state.game_state.pending_map_load, :login)

    assert HatEffects.set(loading, 12, true).game_state.hat_effects == [12]
    refute_received {:send, :world, {:unit_hat_effects, _}}
  end

  test "a nocostume map records the effect without showing it", %{state: state} do
    :ok = MapFlags.set_runtime("hat_effects_test", :nocostume, true)
    state = put_in(state.game_state.map_name, "hat_effects_test")

    on = HatEffects.set(state, 12, true)
    assert on.game_state.hat_effects == [12]
    assert HatEffects.send_active(self(), on.game_state) == :ok
    refute_received {:send, :world, {:unit_hat_effects, _}}

    :ok = HatEffects.send_active(self(), %{on.game_state | map_name: "prontera"})
    assert_received {:send, :world, {:unit_hat_effects, %{effect_ids: [12]}}}
  end

  defp flush do
    receive do
      _message -> flush()
    after
      0 -> :ok
    end
  end
end
