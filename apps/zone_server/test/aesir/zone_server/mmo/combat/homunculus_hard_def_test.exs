defmodule Aesir.ZoneServer.Mmo.Combat.HomunculusHardDefTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Factory, as: RowFactory
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Homunculus.Stats
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Homunculus.StateRestore

  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  test "homunculus hard DEF wraps after the VIT gain and before equipment ignore" do
    {vit, rank, base_def, ignored_def} =
      case GameMode.mode() do
        # Gospel takes 99 to 123, then Mental Change takes it to 141, stored as -115.
        :pre_renewal -> {450, 3, 99, -87}
        # Gospel caps at 32_767; rank 1 adds 6 DEF without overflowing VIT.
        :renewal -> {32_710, 1, 32_767, -24_573}
      end

    row = RowFactory.build(:homunculus, id: 1, character_id: 2, level: 99, vit: vit)
    assert {:ok, homunculus} = StateRestore.restore(row)

    assert hard_def_after_ignore(homunculus, rank) == ignored_def
    assert homunculus.combat_stats.def == base_def
  end

  test "homunculus hard DEF uses stored signed VIT in the share" do
    row = RowFactory.build(:homunculus, id: 1, character_id: 2, level: 99, vit: 32_710)
    assert {:ok, homunculus} = StateRestore.restore(row)

    # Rank 3 stores -32_736 VIT, so the share is -6547 - 6542 = -13_089.
    expected = if GameMode.mode() == :pre_renewal, do: 68, else: 14_759
    assert hard_def_after_ignore(homunculus, 3) == expected
  end

  defp hard_def_after_ignore(homunculus, rank) do
    gid = 1_001
    :ok = StatusStorage.apply_status(:homunculus, gid, :sc_incdefrate, val1: 25)

    :ok =
      StatusStorage.apply_status(:homunculus, gid, :sc_change,
        val1: rank,
        val2: 30 * rank,
        val3: 20 * rank
      )

    modifiers = ModifierCalculator.get_all_modifiers(:homunculus, gid, %{})

    target =
      %{homunculus | world_gid: gid}
      |> Stats.recompute(modifiers, StatusStorage.get_unit_statuses(:homunculus, gid))
      |> HomunculusState.to_combatant()

    attacker = build(:player_combatant, equip_modifiers: %{{:ignore_def_race, :all} => 25})

    {hard, _soft} =
      DamageInputs.physical_defense(
        target,
        attacker,
        :apply_status_def,
        :apply_equipment_def_ignore
      )

    hard
  end
end
