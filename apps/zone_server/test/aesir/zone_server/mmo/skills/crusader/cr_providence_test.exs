defmodule Aesir.ZoneServer.Mmo.Skills.Crusader.CrProvidenceTest do
  use ExUnit.Case, async: true
  import Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Crusader.CrProvidence
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    :ok
  end

  defp definition do
    {:ok, definition} = Catalog.by_name(:cr_providence)
    definition
  end

  defp player_state(job_id) do
    struct(PlayerState, %{
      character_id: 1,
      stats: %{progression: %{job_id: job_id}}
    })
  end

  describe "catalog registration" do
    test "casts in 1.5 seconds plus 1.5 fixed in renewal and a flat 3 seconds in classic" do
      assert CrProvidence.definition(:renewal).cast_time == List.duplicate(1_500, 5)
      assert CrProvidence.definition(:renewal).fixed_cast_time == List.duplicate(1_500, 5)
      assert CrProvidence.definition(:pre_renewal).cast_time == List.duplicate(3_000, 5)
      assert CrProvidence.definition(:pre_renewal).fixed_cast_time == []
    end
  end

  describe "validate/4" do
    test "a Crusader-class target fails inside the implementation, not here" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2000

      stub(UnitRegistry, :get_unit, fn :player, ^target_id ->
        {:ok, {PlayerState, player_state(14), self()}}
      end)

      assert :ok = CrProvidence.validate(caster, {:unit, target_id}, 1, definition())
    end

    test "a Paladin-class target fails inside the implementation, not here" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2001

      stub(UnitRegistry, :get_unit, fn :player, ^target_id ->
        {:ok, {PlayerState, player_state(4015), self()}}
      end)

      assert :ok = CrProvidence.validate(caster, {:unit, target_id}, 1, definition())
    end

    test "self passes validation even when the caster is Crusader-class" do
      caster = struct(PlayerState, character_id: 3000)

      stub(UnitRegistry, :get_unit, fn :player, 3000 ->
        {:ok, {PlayerState, player_state(14), self()}}
      end)

      assert :ok = CrProvidence.validate(caster, :self, 1, definition())
    end

    test "allows a non-Crusader ally" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2002

      stub(UnitRegistry, :get_unit, fn :player, ^target_id ->
        {:ok, {PlayerState, player_state(7), self()}}
      end)

      assert :ok = CrProvidence.validate(caster, {:unit, target_id}, 1, definition())
    end

    test "allows a mob target" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2003
      stub(UnitRegistry, :get_unit, fn :player, ^target_id -> {:error, :not_found} end)

      assert :ok = CrProvidence.validate(caster, {:unit, target_id}, 1, definition())
    end
  end

  describe "cast/4" do
    test "applies sc_providence to a player ally at level 1" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2000
      stub(UnitRegistry, :unit_exists?, fn :mob, ^target_id -> false end)

      expect(StatusInterpreter, :apply_status, fn :player, ^target_id, :sc_providence, params ->
        assert params[:val1] == 1
        assert params[:caster_id] == 1000
        assert params[:duration] == 180_000
        :ok
      end)

      assert {:ok, ^caster} = CrProvidence.cast(caster, {:unit, target_id}, 1, definition())
    end

    test "applies sc_providence to a mob at level 5" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2001
      stub(UnitRegistry, :unit_exists?, fn :mob, ^target_id -> true end)

      expect(StatusInterpreter, :apply_status, fn :mob, ^target_id, :sc_providence, params ->
        assert params[:val1] == 5
        assert params[:duration] == 180_000
        :ok
      end)

      assert {:ok, ^caster} = CrProvidence.cast(caster, {:unit, target_id}, 5, definition())
    end

    test "keeps the cast when the status is refused" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2002
      stub(UnitRegistry, :unit_exists?, fn :mob, ^target_id -> false end)

      expect(StatusInterpreter, :apply_status, fn :player, ^target_id, :sc_providence, _params ->
        {:error, :already_applied}
      end)

      assert {:ok, ^caster} = CrProvidence.cast(caster, {:unit, target_id}, 1, definition())
    end

    test "a Crusader-class target is a reported failure from the implementation" do
      caster = struct(PlayerState, character_id: 1000)
      target_id = 2002
      stub(UnitRegistry, :unit_exists?, fn :mob, ^target_id -> false end)

      stub(UnitRegistry, :get_unit, fn :player, ^target_id ->
        {:ok, {PlayerState, player_state(14), self()}}
      end)

      assert {:failed, ^caster, :invalid_target} =
               CrProvidence.cast(caster, {:unit, target_id}, 1, definition())
    end
  end
end
