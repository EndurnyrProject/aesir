defmodule Aesir.ZoneServer.Mmo.Skills.Gunslinger.GunslingerBusterRidersTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsFullbuster
  alias Aesir.ZoneServer.Mmo.Skills.Gunslinger.GsPiercingshot
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @caster_id 101
  @target_id 7

  test "fullbuster_ammo_test" do
    amounts =
      for level <- 1..10, do: Definition.ammo_qty_at_level(GsFullbuster.definition(), level)

    assert amounts ==
             if(GameMode.mode() == :renewal,
               do: List.duplicate(2, 10),
               else: [2, 2, 4, 4, 6, 6, 8, 8, 10, 10]
             )
  end

  test "fullbuster_self_blind_test: the caster's own resistance decides" do
    caster = registered_caster()
    stub_fullbuster_attack()

    for {resist, blinded?} <- [{false, true}, {true, false}] do
      StatusStorage.remove_status(:player, @caster_id, :sc_blind)
      stub_resistance(resist)

      fullbuster(caster)
      assert :ok = GsFullbuster.deferred(5, caster)
      assert StatusStorage.has_status?(:player, @caster_id, :sc_blind) == blinded?
    end
  end

  test "fullbuster_self_blind_test: the cast blinds nobody before the landing notice" do
    caster = registered_caster()
    stub_resistance(false)
    stub_fullbuster_attack()
    reject(&StatusInterpreter.apply_status/4)

    fullbuster(caster)
  end

  test "fullbuster_self_blind_test: ten seconds at twice the level percent" do
    caster = registered_caster()
    stub_fullbuster_attack()

    expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_blind, opts ->
      assert opts[:success_rate] == 10
      assert opts[:duration] == 10_000
      assert opts[:caster_id] == @caster_id
      assert opts[:val1] == 5
      {:error, :resisted}
    end)

    fullbuster(caster)
    assert :ok = GsFullbuster.deferred(5, caster)
  end

  test "fullbuster_self_blind_test: the blind refreshes the caster's own stats" do
    caster = registered_caster()

    expect(StatusInterpreter, :apply_status, fn :player, @caster_id, :sc_blind, opts ->
      assert opts[:owner_refresh] == :notify
      :ok
    end)

    assert :ok = GsFullbuster.deferred(5, caster)
  end

  test "piercingshot_bleed_test: the target's resistance decides" do
    caster = registered_caster()
    stub(Combat, :execute_skill_attack, fn _caster, _target, _opts -> :ok end)
    stub_target_combatant()

    for {resist, bleeding?} <- [{false, true}, {true, false}] do
      StatusStorage.remove_status(:player, @target_id, :sc_bleeding)
      stub_resistance(resist)
      pierce(caster)
      assert StatusStorage.has_status?(:player, @target_id, :sc_bleeding) == bleeding?
    end
  end

  test "piercingshot_bleed_test: three percent per level with the mode's duration" do
    caster = registered_caster()
    stub(Combat, :execute_skill_attack, fn _caster, _target, _opts -> :ok end)
    stub_target_combatant()

    expect(StatusInterpreter, :apply_status, fn :player, @target_id, :sc_bleeding, opts ->
      assert opts[:success_rate] == 15
      assert opts[:duration] == if(GameMode.mode() == :renewal, do: 108_000, else: 120_000)
      {:error, :resisted}
    end)

    pierce(caster)
  end

  test "piercingshot_bleed_test: the cast bleeds nobody before the hit's survival notice" do
    caster = registered_caster()
    reject(&StatusInterpreter.apply_status/4)

    expect(Combat, :execute_skill_attack, fn _caster, {:player, @target_id}, opts ->
      assert opts[:notify_on_survive] == {self(), GsPiercingshot, {{:player, @target_id}, 5}}
      :ok
    end)

    assert {:ok, _caster} =
             GsPiercingshot.cast(
               caster,
               {:unit, {:player, @target_id}},
               5,
               GsPiercingshot.definition()
             )
  end

  defp pierce(caster) do
    assert {:ok, caster} =
             GsPiercingshot.cast(
               caster,
               {:unit, {:player, @target_id}},
               5,
               GsPiercingshot.definition()
             )

    assert :ok = GsPiercingshot.deferred({{:player, @target_id}, 5}, caster)
  end

  defp registered_caster do
    caster =
      PlayerStateFixture.build(%{
        character_id: @caster_id,
        x: 10,
        y: 10,
        map_name: "prontera",
        stats: %{combat_stats: %CombatStats{}}
      })

    :ok = UnitRegistry.register_unit(:player, @caster_id, PlayerState, caster, self())

    :ok =
      UnitRegistry.register_unit(
        :player,
        @target_id,
        PlayerState,
        %{caster | character_id: @target_id},
        self()
      )

    caster
  end

  defp fullbuster(caster) do
    assert {:ok, ^caster} =
             GsFullbuster.cast(caster, {:unit, {:mob, @target_id}}, 5, GsFullbuster.definition())
  end

  defp stub_fullbuster_attack do
    stub(Combat, :execute_skill_attack, fn _caster, {:mob, @target_id}, opts ->
      assert opts[:notify_on_landing] == {self(), GsFullbuster, 5}
      refute Keyword.has_key?(opts, :notify_on_survive)
      :ok
    end)
  end

  defp stub_target_combatant do
    stub(TargetResolver, :resolve_combatant, fn {:player, @target_id} ->
      {:ok, %{unit_type: :player, unit_id: @target_id}}
    end)
  end

  defp stub_resistance(resist) do
    stub(Resistance, :roll_rate, fn _rate -> not resist end)
    stub(Resistance, :roll_success, fn _rate -> not resist end)
  end
end
