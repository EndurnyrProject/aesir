defmodule Aesir.ZoneServer.Mmo.Skill.ResurrectionPermissionsTest do
  # Sync: the tests flip the runtime PvP flag of the shared "prontera" map.
  use ExUnit.Case, async: false

  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok
  end

  describe "Resurrection on an undead corpse" do
    test "a :pvp-banned priest's Resurrection fails on an undead corpse, sparing the gemstone" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> MapFlags.clear_runtime("prontera", :pvp) end)
      undead = corpse(calculated_player(), {:undead, 1})
      plain = corpse(calculated_player(), nil)

      %{character_id: priest_id} =
        priest = calculated_player(combat_bans: MapSet.new([:pvp]))

      reject(&Combat.execute_magic_attack/3)
      expect(PlayerSession, :resurrect, fn _pid, ^priest_id, 30 -> :ok end)

      assert {:failed, ^priest, :invalid_target, :spare_items} =
               resurrect(priest, undead.character_id)

      assert {:ok, ^priest} = resurrect(priest, plain.character_id)
    end

    test "Resurrection on an enemy undead corpse ends with no effect, sparing the gemstone" do
      :ok = MapFlags.set_runtime("prontera", :pvp, true)
      on_exit(fn -> MapFlags.clear_runtime("prontera", :pvp) end)
      undead = corpse(calculated_player(), {:undead, 1})
      priest = calculated_player()
      reject(&Combat.execute_magic_attack/3)
      reject(&PlayerSession.resurrect/3)

      assert {:ok, ^priest, :no_consume} = resurrect(priest, undead.character_id)
    end
  end

  defp resurrect(caster, target_id),
    do: AllResurrection.cast(caster, {:unit, target_id}, 2, AllResurrection.definition())

  defp corpse(player, element) do
    corpse = put_in(player.stats.current_state.hp, 0)

    corpse =
      if element,
        do: put_in(corpse.stats.modifiers.status_effects[:element_override], element),
        else: corpse

    corpse = %{corpse | action_state: :dead}
    :ok = UnitRegistry.update_unit_state(:player, corpse.character_id, corpse)
    corpse
  end

  defp calculated_player(attrs \\ []) do
    stats = build(:player_stats, progression: %{base_level: 50, job_level: 1})
    player = build(:player_state, Map.new([stats: stats] ++ attrs))
    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id, [])}
    :ok = UnitRegistry.register_player(player, self())
    SpatialIndex.add_unit(:player, player.character_id, 150, 150, "prontera")
    player
  end
end
