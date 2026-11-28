defmodule Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiverTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skills.Mage.MgFrostdiver
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter

  setup :set_mimic_from_context

  test "a monster's level 40 Frost Diver freezes for the 30 s its Duration2 holds past level 11" do
    caster = %{unit_id: 77, unit_type: :mob}
    test_pid = self()

    stub(Combat, :execute_magic_attack, fn ^caster, 2_000, opts ->
      opts[:additional_effect].(caster, {:player, 2_000})
      {:ok, make_ref()}
    end)

    stub(StatusInterpreter, :apply_status, fn :player, 2_000, :sc_freeze, params ->
      send(test_pid, {:freeze, params[:duration]})
      :ok
    end)

    for level <- [10, 40] do
      MgFrostdiver.cast(caster, {:unit, 2_000}, level, MgFrostdiver.definition())
    end

    assert_received {:freeze, 30_000}
    assert_received {:freeze, 30_000}
  end
end
