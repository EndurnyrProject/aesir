defmodule Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHealKaiteTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Mmo.Skills.Homunculus.HlifHeal
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler
  alias Aesir.ZoneServer.Unit.Homunculus.Runtime
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  test "Healing Touch spends the owner's charge and restores Lif after the potion settles" do
    owner = build(:player_state, stats: %{combat_stats: %CombatStats{}})
    :ok = UnitRegistry.register_player(owner, self())

    caster =
      build(:homunculus_state,
        level: 20,
        int: 5,
        learned_skills: %{8_003 => 3},
        world_gid: 4_000,
        owner_character_id: owner.character_id,
        lifecycle: :active,
        map_name: "prontera",
        x: 50,
        y: 50,
        hp: 100,
        max_hp: 1_000
      )

    caster = %{caster | combat_stats: %{caster.combat_stats | matk_min: 77, matk_max: 77}}

    session = %SessionState{
      connection_pid: self(),
      game_state: owner,
      homunculus: caster,
      homunculus_runtime: %Runtime{private_dirty: false}
    }

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), {:packet, packet})
      :ok
    end)

    :ok = StatusStorage.apply_status(:player, owner.character_id, :sc_kaite, val1: 1, val2: 1)
    definition = HlifHeal.definition()

    assert {:local_effects, ^caster, [{:owner_item_cost, 545, 1} | effects]} =
             HlifHeal.cast(caster, :self, 5, definition)

    assert %{val2: 1} = StatusStorage.get_status(:player, owner.character_id, :sc_kaite)
    refute_received {:packet, %SkillEffect{}}
    assert {:noreply, finished} = CommandHandler.local_effects(effects, session)

    healed = if GameMode.mode() == :renewal, do: 156, else: 139
    assert finished.homunculus.hp == 100 + healed
    assert finished.game_state == owner

    assert_received {:packet,
                     %SkillEffect{
                       skill_id: 8_001,
                       src_id: 4_000,
                       target_id: 4_000,
                       level: ^healed,
                       result: 1
                     }}

    refute StatusStorage.has_status?(:player, owner.character_id, :sc_kaite)
  end
end
