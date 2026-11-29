defmodule Aesir.ZoneServer.Unit.Mob.CastingHandlerHpBroadcastTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.UnitHp
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.Handlers.CastingHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  defmodule SetCasterHp do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(_caster, _target, _level, _definition), do: {:error, :unexpected_cast}

    @impl Active
    def mob_cast(caster, _target, _level, _definition, _row), do: {:ok, %{caster | hp: 100}}
  end

  setup do
    definition = build(:skill_definition, id: 9_000, target_type: :self)
    stub(Catalog, :by_id, fn 9_000 -> {:ok, definition} end)
    stub(Catalog, :active_module_for, fn :test_skill -> {:ok, SetCasterHp} end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(self(), {:broadcast, packet})
      :ok
    end)

    %{row: %{skill_id: 9_000, target: :self, cast_time: 0, level: 1, delay: 0}}
  end

  for cast_time <- [0, 1_000], hp <- [500, 100] do
    test "cast time #{cast_time}, starting HP #{hp}: only an HP change broadcasts", %{row: row} do
      mob =
        build(:mob_state,
          hp: unquote(hp),
          ai_awake: false,
          mob_data: %{TestMob.definition() | hp: 1_000}
        )

      id = mob.instance_id
      max_hp = mob.calculated.max_hp
      :ok = UnitRegistry.register_unit(:mob, id, MobState, mob)
      row = %{row | cast_time: unquote(cast_time)}

      assert {:ok, started} = CastingHandler.begin_cast(mob, row, 0)

      updated =
        if row.cast_time == 0 do
          started
        else
          refute_received {:broadcast, %UnitHp{}}
          Process.cancel_timer(started.casting.timer_ref)
          {:noreply, completed} = CastingHandler.handle_cast_complete(started)
          Process.cancel_timer(completed.ai_timer_ref)
          completed
        end

      assert updated.hp == 100
      assert {:ok, {MobState, %MobState{hp: 100}, _pid}} = UnitRegistry.get_unit(:mob, id)

      if mob.hp != 100 do
        assert_received {:broadcast, %UnitHp{id: ^id, hp: 100, max_hp: ^max_hp}}
      end

      refute_received {:broadcast, %UnitHp{}}
    end
  end
end
