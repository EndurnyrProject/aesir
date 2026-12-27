defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.UnionHpTest do
  use ExUnit.Case, async: true
  use Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Fusion
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.UnitRegistry
  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "Union does not break Sleep on its own caster" do
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)

    player =
      build(:player_state,
        stats: %{
          combat_stats: %Aesir.ZoneServer.Unit.Stats.CombatStats{},
          current_state: %{hp: 100},
          derived_stats: %{max_hp: 100}
        }
      )

    UnitRegistry.register_player(player, self())
    StatusStorage.apply_status(:player, player.character_id, :sc_sleep, val1: 1)
    state = %SessionState{game_state: player, connection_pid: self()}
    {:noreply, charged} = HealthHandler.fusion_loss(:mob, state)
    assert charged.game_state.stats.current_state.hp == 98
    assert StatusStorage.has_status?(:player, player.character_id, :sc_sleep)
  end

  test "a queued heal cannot overtake the current attack's charge" do
    send(self(), :later_heal)
    PlayerSession.fusion_loss(self(), :player)
    assert_receive message
    assert message == {:fusion_loss, :player}
    assert_received :later_heal
  end

  test "each charge uses the current HP and an inclusive one-fifth boundary" do
    assert Fusion.loss(:mob, 260, 1300) == 26
    assert Fusion.loss(:player, 261, 1300) == 100
    assert Fusion.loss(:player, 260, 1300) == 260
    assert Fusion.loss(:player, 161, 1300) == 161
    assert Fusion.loss(:player, 262, 1309) == 100
    assert Fusion.loss(:player, 261, 1309) == 261
    assert Fusion.loss(:homunculus, 10, 1349) == 26
  end

  test "a block still charges, a perfect dodge or plant does not" do
    player = build(:player_state)
    attacker = build(:player_combatant, unit_id: player.character_id)
    UnitRegistry.register_player(player, self())
    StatusStorage.apply_status(:player, player.character_id, :sc_fusion, val1: 1)
    Fusion.charge(attacker, :mob, :perfect_dodge, nil)
    Fusion.charge(attacker, :mob, :hit, %{plant: :plant})
    refute_received {:fusion_loss, _}
    Fusion.charge(attacker, :mob, :hit, %{damage: 0})
    assert_received {:fusion_loss, :mob}
  end
end
