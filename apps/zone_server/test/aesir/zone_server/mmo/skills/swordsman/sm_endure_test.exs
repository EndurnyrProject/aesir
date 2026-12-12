defmodule Aesir.ZoneServer.Mmo.Skills.Swordsman.SmEndureTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Swordsman.SmEndure
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  test "cast/4 applies SC_ENDURE with val1=level and correct duration" do
    {:ok, definition} = Catalog.by_id(8)
    caster = %PlayerState{character_id: 2000}

    expect(StatusInterpreter, :apply_status, fn :player, 2000, :sc_endure, params ->
      assert params[:val1] == 3
      assert params[:caster_id] == 2000
      assert params[:duration] == Enum.at(definition.duration, 2)
      :ok
    end)

    assert {:ok, ^caster} = SmEndure.cast(caster, :self, 3, definition)
  end
end
