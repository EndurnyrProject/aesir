defmodule Aesir.ZoneServer.Mmo.Skills.Paladin.PaSacrificeTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Paladin.PaSacrifice
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup {Aesir.TestEtsSetup, :setup_ets_tables}

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  @tag game_mode: :renewal
  test "renewal has no after-cast delay" do
    assert {:ok, definition} = Catalog.by_name(:pa_sacrifice)
    assert definition.after_cast_delay == [0, 0, 0, 0, 0]
    assert_cast(definition)
  end

  @tag game_mode: :pre_renewal
  test "classic adds a two second after-cast delay" do
    assert {:ok, definition} = Catalog.by_name(:pa_sacrifice)
    assert definition.after_cast_delay == List.duplicate(2_000, 5)
    assert_cast(definition)
  end

  test "a monster starts five untimed swings on itself" do
    mob = build(:mob_state, instance_id: 9)
    :ok = UnitRegistry.register_unit(:mob, 9, MobState, mob, self())

    assert {:ok, ^mob} = PaSacrifice.cast(mob, :self, 1, PaSacrifice.definition())

    assert %{val1: 1, val2: 5, source_type: :mob, source_id: 9, expires_at: nil} =
             StatusStorage.get_status(:mob, 9, :sc_sacrifice)
  end

  defp assert_cast(definition) do
    assert definition.id == 368
    assert definition.sp_cost == List.duplicate(100, 5)
    assert definition.target_type == :self

    player = %PlayerState{character_id: 5_301}

    expect(Interpreter, :apply_status, fn :player, 5_301, :sc_sacrifice, params ->
      assert params[:val1] == 4
      assert params[:val2] == 5
      assert params[:caster_id] == 5_301
      refute Keyword.has_key?(params, :duration)
      :ok
    end)

    assert {:ok, ^player} = PaSacrifice.cast(player, :self, 4, definition)
  end
end
