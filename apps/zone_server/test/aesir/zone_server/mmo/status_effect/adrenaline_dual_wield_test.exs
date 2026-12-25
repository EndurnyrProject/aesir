defmodule Aesir.ZoneServer.Mmo.StatusEffect.AdrenalineDualWieldTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @knife 1201
  @axe 1301
  @bow 1701
  @archer 3
  @right_hand 0x02
  @left_hand 0x20

  setup :setup_ets_tables
  setup :set_mimic_from_context

  setup do
    stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
    stub(StatusSync, :send_stat_updates, fn _pid, _stats -> :ok end)
    stub(StatusSync, :send_params, fn _pid, _params -> :ok end)
    :ok
  end

  test "a dual-wielder starts Adrenaline Rush through its left-hand axe" do
    player = wielding(right: @knife, left: @axe)

    assert :ok = apply_status(player, :sc_adrenaline)
  end

  test "Advanced Adrenaline Rush refuses a player wielding a bow" do
    player = wielding(right: @bow, job_id: @archer)

    assert {:error, :wrong_weapon} = apply_status(player, :sc_adrenaline2)
    refute StatusStorage.has_status?(:player, player.character_id, :sc_adrenaline2)
  end

  test "Adrenaline Rush stays on a dual-wielder whose right-hand knife is destroyed" do
    player = wielding(right: @knife, left: @axe)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_adrenaline, val1: 5)

    left_only = Map.delete(player.inventory, 0)
    destroyed = EquipmentHandler.committed_refine(player, left_only, 0, :recalculate)

    assert destroyed.stats.equipment.right_hand == nil
    assert StatusStorage.has_status?(:player, player.character_id, :sc_adrenaline)
  end

  defp apply_status(player, status) do
    Interpreter.apply_status(:player, player.character_id, status,
      caster_id: player.character_id,
      val1: 1,
      duration: 30_000
    )
  end

  defp wielding(hands) do
    rows =
      [right: @right_hand, left: @left_hand]
      |> Enum.filter(fn {hand, _bit} -> Keyword.has_key?(hands, hand) end)
      |> Enum.with_index(fn {hand, bit}, index ->
        {index,
         Aesir.Factory.build(:inventory_item, id: 90 + index, nameid: hands[hand], equip: bit)}
      end)
      |> Map.new()

    progression = %{base_level: 20, job_level: 20, job_id: Keyword.get(hands, :job_id, 0)}
    player = build(:player_state, stats: %{progression: progression})
    player = %{player | inventory: rows}
    stats = Calculator.calculate_stats(player.stats, player.character_id, Map.values(rows))
    player = %{player | stats: stats}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    player
  end
end
