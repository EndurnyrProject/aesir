defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AlIncagiTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlIncagi
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "cast/4 applies SC_INCREASEAGI with val1=level, val2=2+level" do
    {:ok, definition} = Catalog.by_id(29)
    caster = %PlayerState{character_id: 1000, map_name: "prontera", x: 150, y: 150}

    expect(StatusInterpreter, :apply_status, fn :player, 1000, :sc_increaseagi, params ->
      assert params[:val1] == 5
      assert params[:val2] == 7
      assert params[:caster_id] == 1000
      assert params[:duration] == Enum.at(definition.duration, 4)
      :ok
    end)

    assert {:ok, ^caster} = AlIncagi.cast(caster, :self, 5, definition)
  end
end
