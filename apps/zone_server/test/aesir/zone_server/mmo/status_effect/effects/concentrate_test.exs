defmodule Aesir.ZoneServer.Mmo.StatusEffect.Effects.ConcentrateTest do
  @moduledoc """
  Improve Concentration level 10 raises AGI and DEX by 12% of the player's own
  stat: 7 from 66, and 8 from 67.
  """
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @id 7_802
  @owls_eye 43
  @glove %InventoryItem{id: 1, nameid: 2604, amount: 1, equip: 8}
  # Two AGI of its own, one card slot.
  @garment %InventoryItem{id: 2, nameid: 2530, amount: 1, equip: 4}
  @agi_card 4009

  setup :setup_ets_tables

  # An Archer at job level 50 has 3 AGI and 7 DEX from the job; Owl's Eye 10
  # adds 10 DEX.
  setup do
    player =
      PlayerState.new(
        Aesir.Factory.build(:character,
          id: @id,
          account_id: @id,
          class: 3,
          base_level: 50,
          job_level: 50,
          agi: 61,
          dex: 48,
          learned_skills: %{@owls_eye => 10}
        )
      )

    :ok = UnitRegistry.register_player(player, self())

    :ok =
      Interpreter.apply_status(:player, @id, :sc_concentrate,
        val1: 10,
        val2: 12,
        duration: 60_000
      )

    %{stats: player.stats}
  end

  test "the percent counts job, passive skill and worn item bonuses", %{stats: stats} do
    # 48 + 7 + 10 + 2 = 67, plus 8
    assert effective(stats, [@glove], :dex) == 75
    # 48 + 7 + 10 = 65, plus 7
    assert effective(stats, [], :dex) == 72
  end

  test "the percent leaves out a card, even one put on while it lasts", %{stats: stats} do
    # 61 + 3 + 2 = 66, plus 7
    assert effective(stats, [@garment], :agi) == 73
    # The card's 1 counts in the stat only: 66 + 1 + 7
    assert effective(stats, [%{@garment | card0: @agi_card}], :agi) == 74
  end

  test "the percent leaves out a temporary card, a pet and a food", %{stats: stats} do
    :ok = StatusStorage.apply_status(:player, @id, :sc_itemscript, val1: @agi_card)
    assert effective(stats, [@garment], :agi) == 74
    :ok = StatusStorage.remove_status(:player, @id, :sc_itemscript)

    pet = %{program: EquipScript.parse!("bonus(ctx, :agi, 1)"), inputs: %{}, skill_bonus: nil}
    assert effective(%{stats | pet_bonus: pet}, [@garment], :agi) == 74

    :ok = StatusStorage.apply_status(:player, @id, :sc_agifood, val1: 1)
    assert effective(stats, [@garment], :agi) == 74
  end

  @tag game_mode: :renewal
  test "the percent leaves out a random option", %{stats: stats} do
    optioned = %{@garment | random_options: [%{id: 4, value: 1, param: 0}]}
    assert effective(stats, [optioned], :agi) == 74
  end

  test "Quagmire suppresses the percent", %{stats: stats} do
    :ok = StatusStorage.apply_status(:player, @id, :sc_quagmire, val1: 1, val2: 0)
    assert effective(stats, [@garment], :agi) == 66
    assert effective(stats, [@glove], :dex) == 67
  end

  defp effective(stats, worn, stat),
    do: stats |> Calculator.calculate_stats(@id, worn) |> Stats.get_effective_stat(stat)
end
