defmodule Aesir.ZoneServer.Unit.Mob.CastSensorTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.MobSkill.Db, as: MobSkillDb
  alias Aesir.ZoneServer.Unit.Mob.Handlers.AiHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(MobSkillDb, :rows_for, fn _mob_id -> [] end)
    %{caster: player()}
  end

  defp player do
    player = build(:player_state, x: 101, y: 100)
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    {:player, player.character_id}
  end

  defp mob(modes, attrs \\ []) do
    data = build(:mob_definition, modes: modes)
    build(:mob_state, [instance_id: 1, mob_data: data] ++ attrs)
  end

  defp sense(mob, caster) do
    {:noreply, updated} =
      AiHandler.handle_skill_event(mob, caster, :casttargeted, System.system_time(:millisecond))

    updated
  end

  test "idle and walking sensors need no reaction skill", %{caster: caster} do
    for state <- [:idle, :walk] do
      mob = mob([:cast_sensor_idle], skill_state: state, aggressive: true)

      sensed = sense(mob, caster)

      assert sensed.target_ref == caster
      refute sensed.aggressive
      assert sensed.skill_state == state
    end
  end

  test "a chase sensor switches targets only after the reaction pins its target", %{
    caster: caster
  } do
    {:player, previous_id} = player()
    modes = [:can_attack, :cast_sensor_chase, :angry]
    row = build(:mob_skill_row, state: :any, cast_time: 5_000, condition: %{type: :casttargeted})
    stub(MobSkillDb, :rows_for, fn _mob_id -> [row] end)

    for state <- [:rush, :follow] do
      mob = mob(modes, skill_state: state, target_ref: {:player, previous_id}, aggressive: false)

      sensed = sense(mob, caster)

      assert %{unit_target: {:unit, :player, ^previous_id}, timer_ref: timer} = sensed.casting
      Process.cancel_timer(timer)
      assert sensed.target_ref == caster
      assert sensed.aggressive
      assert sensed.skill_state == state
    end
  end

  test "a sensor only responds in its own states", %{caster: caster} do
    previous = player()
    both = [:cast_sensor_idle, :cast_sensor_chase]

    for {state, modes} <- [
          idle: [:cast_sensor_chase],
          rush: [:cast_sensor_idle],
          berserk: both,
          angry: both,
          loot: both
        ] do
      mob = mob(modes, skill_state: state, target_ref: previous)
      assert sense(mob, caster).target_ref == previous
    end
  end

  test "a skill hit is not a cast start", %{caster: caster} do
    {:noreply, hit} =
      AiHandler.handle_skill_event(mob([:cast_sensor_idle]), caster, {:skillused, 19}, 0)

    assert hit.target_ref == nil
  end

  test "an immune caster cannot divert a chasing monster", %{caster: {:player, id} = caster} do
    previous = player()
    mob = mob([:cast_sensor_chase], skill_state: :rush, target_ref: previous)

    assert sense(mob, caster).target_ref == caster
    :ok = UnitRegistry.put_combat_flags(id, self(), MapSet.new([:immune]))
    assert sense(mob, caster).target_ref == previous
  end

  test "a summon senses only enemies its owner may fight", %{caster: caster} do
    {:player, owner} = player()
    summon = mob([:cast_sensor_idle], owner_player_id: owner)

    assert sense(summon, caster).target_ref == nil
    :ok = MapFlags.set_runtime(summon.map_name, :pvp, true)
    assert sense(summon, caster).target_ref == caster
    :ok = UnitRegistry.put_combat_flags(owner, self(), MapSet.new([:pvp]))
    assert sense(summon, caster).target_ref == nil
  end
end
