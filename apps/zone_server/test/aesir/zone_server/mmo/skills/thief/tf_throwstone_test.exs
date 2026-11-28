defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfThrowstoneTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory, only: [build: 2]

  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfThrowstone
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @target_id 2000

  defp caster, do: %{character_id: 1000}

  defp definition do
    {:ok, definition} = Catalog.by_id(152)
    definition
  end

  test "cast/4 deals a fixed 50 misc damage in neutral element" do
    caster = caster()

    expect(Combat, :execute_misc_attack, fn ^caster, @target_id, opts ->
      assert opts[:skill_id] == definition().id
      assert opts[:skill_level] == 1
      assert opts[:base_damage] == 50
      assert opts[:element] == :neutral
      assert opts[:weapon_flag]
      assert opts[:report_hit]
      {:ok, %{hit?: true}}
    end)

    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)
    stub(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, _params -> :ok end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "a monster caster flings for 30 and can only stun" do
    caster = %{instance_id: 77}
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(Combat, :execute_misc_attack, fn ^caster, @target_id, opts ->
      assert opts[:base_damage] == 30
      {:ok, %{hit?: true}}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:success_rate] == 5
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "a hit the caster's own Gravitation Field suppressed rolls no status" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts ->
      {:ok, %{hit?: false, damage: 0, target_survives?: true, coma?: false}}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "renewal has a 100 ms after-cast delay and classic none" do
    assert TfThrowstone.definition(:renewal).after_cast_delay == [100]
    assert TfThrowstone.definition(:pre_renewal).after_cast_delay == [0]
  end

  @tag game_mode: :renewal
  test "applies sc_stun for 4500ms with a 3% chance, without applying blind" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:duration] == 4_500
      assert params[:success_rate] == 3
      :ok
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :pre_renewal
  test "classic applies sc_stun for 5000ms with a 3% chance, without applying blind" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:duration] == 5_000
      assert params[:success_rate] == 3
      :ok
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :renewal
  test "applies sc_blind for 20000ms only when stun is resisted" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:success_rate] == 3
      {:error, :resisted}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:duration] == 20_000
      assert params[:success_rate] == 3
      :ok
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  @tag game_mode: :pre_renewal
  test "classic applies sc_blind for 30000ms only when stun is resisted" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:success_rate] == 3
      {:error, :resisted}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:duration] == 30_000
      assert params[:success_rate] == 3
      :ok
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "forwards both status chances when stun is resisted" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:success_rate] == 3
      {:error, :resisted}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:success_rate] == 3
      {:error, :resisted}
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  test "propagates an attack error without rolling status" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts ->
      {:error, :target_out_of_range}
    end)

    reject(&StatusInterpreter.apply_status/4)

    assert {:error, :target_out_of_range} =
             TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end

  describe "a target already holding Blind" do
    setup :setup_ets_tables

    test "a level-one cast preserves its source and deadline" do
      stats = %{progression: %{base_level: 10}, combat_stats: %CombatStats{}}
      caster = build(:player_state, stats: stats)
      source = build(:player_state, stats: stats)
      target = build(:player_state, stats: Map.put(stats, :base_stats, %{vit: 0, int: 0, luk: 0}))

      target_id = target.character_id
      source_id = source.character_id

      for player <- [caster, source, target],
          do: :ok = UnitRegistry.register_player(player, self())

      assert :ok =
               StatusInterpreter.apply_status(:player, target_id, :sc_blind,
                 val1: 1,
                 caster_id: source_id,
                 duration: 45_000,
                 bypass_resistance: true
               )

      assert %{source_id: ^source_id, expires_at: deadline} =
               StatusStorage.get_status(:player, target_id, :sc_blind)

      stub(Combat, :execute_misc_attack, fn ^caster, {:player, ^target_id}, _opts ->
        {:ok, %{hit?: true}}
      end)

      stub(Resistance, :roll_rate, fn _blind_chance -> true end)
      expect(Resistance, :roll_rate, fn 300 -> false end)

      assert {:ok, ^caster} =
               TfThrowstone.cast(caster, {:unit, {:player, target_id}}, 1, definition())

      refute StatusStorage.get_status(:player, target_id, :sc_stun)

      assert %{val1: 1, source_id: ^source_id, expires_at: ^deadline} =
               StatusStorage.get_status(:player, target_id, :sc_blind)
    end
  end

  test "stun and blind carry the cast level" do
    caster = caster()

    stub(Combat, :execute_misc_attack, fn ^caster, @target_id, _opts -> {:ok, %{hit?: true}} end)
    stub(UnitRegistry, :unit_exists?, fn :mob, @target_id -> true end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_stun, params ->
      assert params[:val1] == 1
      {:error, :resisted}
    end)

    expect(StatusInterpreter, :apply_status, fn :mob, @target_id, :sc_blind, params ->
      assert params[:val1] == 1
      :ok
    end)

    assert {:ok, ^caster} = TfThrowstone.cast(caster, {:unit, @target_id}, 1, definition())
  end
end
