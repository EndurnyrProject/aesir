defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjRaigekisaiTest do
  use ExUnit.Case, async: true
  import Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Ninja.NjRaigekisai

  setup :set_mimic_from_context

  defp group(level) do
    %Group{
      group_id: 1,
      skill_id: 541,
      skill_name: :nj_raigekisai,
      level: level,
      caster_id: 1000,
      caster_type: :player,
      map_name: "prontera",
      center: {150, 150},
      cells: [],
      interval: 1_000,
      state: %{}
    }
  end

  defp side(%{cells: cells}), do: cells |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length()

  describe "the field" do
    @tag game_mode: :renewal
    test "renewal reaches 1, 1, 2, 2, 3 cells around its centre" do
      sides = for level <- 1..5, {:ok, p} = NjRaigekisai.on_place(group(level)), do: side(p)
      assert sides == [3, 3, 5, 5, 7]
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal reaches 2, 2, 3, 3, 4 cells around its centre" do
      sides = for level <- 1..5, {:ok, p} = NjRaigekisai.on_place(group(level)), do: side(p)
      assert sides == [5, 5, 7, 7, 9]
    end

    test "lives 100 ms on a 1000 ms interval, one range-0 path-checked unit per cell" do
      assert {:ok, %{duration: 100, interval: 1_000, unit_range: 0, path_check: true}} =
               NjRaigekisai.on_place(group(1))
    end
  end

  describe "the strike" do
    @tag game_mode: :renewal
    test "renewal strikes for 100 + 100 * level split into three floored divisions" do
      test_pid = self()
      stub(Combat, :resolve_combatant, fn :player, 1000 -> {:ok, %{unit_id: 1000}} end)

      stub(Combat, :apply_skill_unit_damage, fn _c, :mob, 7, 541, 5, :wind, ratio, opts ->
        send(test_pid, {:hit, ratio, opts[:hit_divisions]})
        :ok
      end)

      assert {:ok, _group} = NjRaigekisai.on_unit_hit(group(5), {150, 150}, {:mob, 7}, 0)
      assert_received {:hit, 600, -3}
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal strikes once for 160 + 40 * level" do
      test_pid = self()
      stub(Combat, :resolve_combatant, fn :player, 1000 -> {:ok, %{unit_id: 1000}} end)

      stub(Combat, :apply_skill_unit_damage, fn _c, :mob, 7, 541, 1, :wind, ratio, opts ->
        send(test_pid, {:hit, ratio, opts[:hit_divisions]})
        :ok
      end)

      assert {:ok, _group} = NjRaigekisai.on_unit_hit(group(1), {150, 150}, {:mob, 7}, 0)
      assert_received {:hit, 200, 1}
    end
  end

  describe "empty footprint at cast end" do
    setup :setup_ets_tables

    test "the actual cast keeps its SP payment and spends one Wind Stone" do
      manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
      Process.put({Manager, :server}, manager)
      stub(Cell, :traversable?, fn _, _, _ -> false end)
      allow(Cell, self(), manager)

      caster =
        build(:player_state,
          stats: %{progression: %{learned_skills: %{541 => 1}}},
          inventory: %{1 => %InventoryItem{nameid: 7523, amount: 2, identify: 1}}
        )

      target = if GameMode.mode() == :renewal, do: {:ground, caster.x, caster.y}, else: :self
      assert {:ok, paid} = Interpreter.complete_cast(caster, 541, 1, target)
      assert paid.stats.current_state.sp == caster.stats.current_state.sp - 16
      assert paid.inventory[1].amount == 1
      assert Storage.get_groups_by_caster(:player, caster.character_id) == []
    end
  end

  describe "cast/4" do
    setup do
      caster = build(:player_state, x: 40, y: 50)
      test_pid = self()

      stub(Unit, :place, fn _caster, :nj_raigekisai, _level, cell ->
        send(test_pid, {:placed, cell})
        {:error, :no_walkable_cells}
      end)

      %{caster: caster}
    end

    @tag game_mode: :renewal
    test "renewal centres on the ground cell", %{caster: caster} do
      NjRaigekisai.cast(caster, {:ground, 44, 47}, 3, NjRaigekisai.definition())
      assert_received {:placed, {44, 47}}
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal centres on the caster", %{caster: caster} do
      NjRaigekisai.cast(caster, :self, 3, NjRaigekisai.definition())
      assert_received {:placed, {40, 50}}
    end

    test "an empty footprint is a paid cast that spends the stone", %{caster: caster} do
      assert {:ok, ^caster} = NjRaigekisai.cast(caster, :self, 1, NjRaigekisai.definition())
    end
  end
end
