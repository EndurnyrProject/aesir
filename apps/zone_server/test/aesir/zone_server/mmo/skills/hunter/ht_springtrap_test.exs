defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtSpringtrapTest do
  use ExUnit.Case, async: true

  import Mimic
  import Aesir.TestEtsSetup

  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtSpringtrap
  alias Aesir.ZoneServer.TrapTestHelper
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :setup_ets_tables
  setup :verify_on_exit!

  setup do
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
    Process.put({Manager, :server}, manager)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  defp caster(option \\ 0) do
    %PlayerState{
      character_id: 1000,
      map_name: "prontera",
      x: 50,
      y: 50,
      option: option,
      inventory: %{}
    }
  end

  test "requires an equipped Falcon before effects" do
    definition = HtSpringtrap.definition()

    assert {:error, :falcon_required} =
             HtSpringtrap.begin_attempt(caster(), {:ground, 51, 50}, 1, definition)

    assert {:ok, _caster} =
             HtSpringtrap.begin_attempt(
               caster(Option.id(:falcon)),
               {:ground, 51, 50},
               1,
               definition
             )
  end

  test "springs the targeted eligible trap without changing inventory" do
    definition = HtSpringtrap.definition()
    caster = caster(Option.id(:falcon))
    group_id = place({51, 50}, %{trap: TrapTestHelper.armed_trap()})

    expect(Manager, :spring_trap_group, fn ^group_id ->
      {:ok, %{group_id: group_id, expires_at: 11_500}}
    end)

    assert {:ok, updated} = HtSpringtrap.cast(caster, {:ground, 51, 50}, 3, definition)
    assert updated == caster
  end

  test "an ineligible spring is a silent no-op" do
    definition = HtSpringtrap.definition()
    caster = caster(Option.id(:falcon))
    place({52, 50}, %{trap: TrapTestHelper.armed_trap(phase: :used)})
    place({53, 50}, %{})

    reject(&Manager.spring_trap_group/1)

    for x <- 51..53 do
      assert {:ok, ^caster} = HtSpringtrap.cast(caster, {:ground, x, 50}, 1, definition)
    end
  end

  defp place(position, state) do
    group_id = System.unique_integer([:monotonic, :positive])

    :ok =
      Manager.register(%Group{
        group_id: group_id,
        skill_id: 0,
        skill_name: :fake_unit,
        level: 1,
        caster_id: 1000,
        caster_type: :player,
        map_name: "prontera",
        center: position,
        cells: [position],
        interval: 1_000,
        next_tick_at: System.monotonic_time(:millisecond) + 60_000,
        state: state
      })

    group_id
  end
end
