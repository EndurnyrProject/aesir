defmodule Aesir.ZoneServer.Mmo.Skill.TrapRelationshipRereadTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Field do
    @behaviour Aesir.ZoneServer.Mmo.Skill.Ground

    @impl true
    def on_place(group),
      do:
        {:ok,
         %{cells: [group.center], state: %{}, interval: 1000, duration: 5000, announce: false}}

    @impl true
    def on_interval(group, _now), do: {:ok, group}
  end

  setup :set_mimic_from_context
  setup :setup_ets

  defp setup_ets(_) do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
    Process.put({Manager, :server}, manager)
    stub(Catalog, :ground_module_for, fn :ht_anklesnare -> {:ok, Field} end)
    :ok
  end

  test "target category is fixed at placement when versus mode changes" do
    caster = build(:player_state, character_id: 12_001, party_id: 42)
    ally = build(:player_state, character_id: 12_002, party_id: 42)
    enemy = build(:player_state, character_id: 12_003)
    :ok = UnitRegistry.register_player(caster, self())

    group = %Group{
      group_id: 12_001,
      skill_id: 117,
      skill_name: :ht_anklesnare,
      level: 1,
      caster_type: :player,
      caster_id: 12_001,
      map_name: "prontera",
      center: {100, 120}
    }

    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    assert {:ok, versus_group} = Unit.place_group(group, {100, 120})
    :ok = MapFlags.set_runtime("prontera", :pvp, false)
    assert :ok = Targeting.validate_field_target(versus_group, caster, ally)
    assert :ok = Targeting.validate_field_target(versus_group, caster, caster)
    assert Trap.enemy?(versus_group, {:player, 12_001})

    assert {:ok, normal_group} =
             Unit.place_group(%{group | group_id: 12_002, center: {102, 120}}, {102, 120})

    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    assert {:error, :invalid_target} = Targeting.validate_field_target(normal_group, caster, ally)
    assert :ok = Targeting.validate_field_target(normal_group, caster, enemy)
  end
end
