defmodule Aesir.ZoneServer.Mmo.Skills.Npc.WideAilmentTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition()
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 100, 100, mob.map_name)
    stub(Resistance, :defend, fn %{rate: 10_000, tick: tick}, _mode -> {:ok, tick - 500} end)
    {:ok, mob: mob}
  end

  for {id, name, status, level, radius, renewal, classic} <- [
        {664, "NPC_WIDEFREEZE", :sc_freeze, 1, 2, 27_000, 12_000},
        {666, "NPC_WIDESTONE", :sc_stonewait, 5, 14, 17_000, 20_000},
        {668, "NPC_WIDESLEEP", :sc_sleep, 10, 29, 18_000, 30_000},
        {678, "NPC_WIDESTUN", :sc_stun, 3, 8, 4_500, 5_000}
      ] do
    test "#{name} reaches the corner and applies the resisted duration", %{mob: mob} do
      corner = player(2001, unquote(radius))
      outside = player(2002, unquote(radius) + 1)

      row = %{
        skill: unquote(name),
        skill_id: unquote(id),
        level: unquote(level),
        target: :self,
        condition: %{type: :always}
      }

      status = unquote(status)
      assert :ok = Executor.execute(mob, row)
      refute StatusStorage.has_status?(:player, outside, status)
      assert entry = StatusStorage.get_status(:player, corner, status)
      assert entry.source_type == :mob
      assert entry.source_id == mob.instance_id
      assert entry.val1 == row.level
      assert entry.val2 == mob.instance_id
      base = if GameMode.mode() == :renewal, do: unquote(renewal), else: unquote(classic)
      assert_duration(status, entry, base - 500)
    end
  end

  defp assert_duration(:sc_stonewait, entry, total) do
    assert entry.expires_at - entry.started_at == 100
    assert entry.val3 == total - 100
  end

  defp assert_duration(_status, entry, total),
    do: assert(entry.expires_at - entry.started_at == total)

  defp player(id, offset) do
    player =
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Wide#{id}",
        class: 0,
        base_level: 1,
        hp: 100,
        sp: 100,
        last_map: "prontera",
        last_x: 100 + offset,
        last_y: 100 + offset
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(id, player.x, player.y, player.map_name)
    id
  end
end
