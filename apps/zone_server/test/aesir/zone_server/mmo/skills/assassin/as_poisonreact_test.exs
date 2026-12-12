defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsPoisonreactTest do
  use ExUnit.Case, async: true
  use Mimic

  alias Aesir.ZoneServer.Mmo.Skills.Assassin.AsPoisonreact
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  setup :set_mimic_from_context
  setup :verify_on_exit!

  test "arms block mode with level-derived charges and a 50 percent chance" do
    caster = %PlayerState{character_id: 1_001, map_name: "prontera", x: 10, y: 10}
    definition = AsPoisonreact.definition()

    expect(StatusInterpreter, :apply_status, fn :player, 1_001, :sc_poisonreact, params ->
      assert params[:val1] == 7
      assert params[:duration] == 50_000
      assert params[:caster_id] == 1_001
      assert params[:source_type] == :player
      :ok
    end)

    assert {:ok, ^caster} = AsPoisonreact.cast(caster, :self, 7, definition)
  end
end
