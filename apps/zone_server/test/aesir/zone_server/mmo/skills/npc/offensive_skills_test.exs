defmodule Aesir.ZoneServer.Mmo.Skills.Npc.OffensiveSkillsTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.TestMob
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    mob =
      build(:mob_state,
        instance_id: 1001,
        map_name: "prontera",
        x: 100,
        y: 100,
        mob_data: TestMob.definition()
      )
      |> MobState.set_target(2001)
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, 1001, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, 1001, 100, 100, mob.map_name)

    player =
      PlayerState.new(%Character{
        id: 2001,
        account_id: 2001,
        name: "Target",
        class: 0,
        base_level: 1,
        hp: 1000,
        sp: 100,
        last_map: "prontera",
        last_x: 101,
        last_y: 100
      })

    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(2001, player.x, player.y, player.map_name)
    {:ok, mob: mob}
  end

  test "Cross of Darkness splits 275% across two hits and only blinds after landing", %{mob: mob} do
    stub(Combat, :execute_skill_attack, fn _, _, opts ->
      assert opts[:hit_divisions] == -2 and opts[:skill_ratio] == 275
      assert opts[:element] == :shadow
      send(self(), opts[:notify_on_survive])
      :ok
    end)

    cast(mob, 338, "NPC_DARKCROSS", 5, :target)
    assert_received {_, module, payload}
    land(mob, module, payload, :sc_blind, 1500)
  end

  test "over-level Pulse Strike has a seven-cell blast and push, not a bleeding roll", %{mob: mob} do
    stub(Combat, :execute_splash_attack, fn _, {100, 100}, 7, opts ->
      send(self(), {:blast, opts[:skill_ratio], opts[:base_distance], opts[:notify_on_survive]})
      []
    end)

    cast(mob, 661, "NPC_PULSESTRIKE", 10, :self)
    assert_received {:blast, 1000, 7, nil}
  end

  test "Hell's Judgement curses surviving targets independently of the caster", %{mob: mob} do
    stub(Combat, :execute_splash_attack, fn _, {100, 100}, 14, opts ->
      assert opts[:skill_ratio] == 400
      send(self(), opts[:notify_on_survive])
      [2001]
    end)

    cast(mob, 662, "NPC_HELLJUDGEMENT", 4, :self)
    assert_received {_, module, payload}
    land(mob, module, {payload, {:player, 2001}}, :sc_curse, 10_000)
  end

  test "Grand Darkness hits players with shadow and always attempts Blind", %{mob: mob} do
    {module, group} = field(339, 5)
    {:ok, placement} = module.on_place(group)
    group = %{group | state: placement.state}
    {:ok, target} = Combat.resolve_combatant(:player, 2001)
    stub(Combat, :prepare_skill_unit_hit, fn _, _, 339 -> {:ok, %{target: target}} end)

    stub(Combat, :deliver_skill_unit_hit, fn _, _, opts ->
      assert opts[:element] == :shadow
      opts[:additional_effect].(MobState.to_combatant(mob), {:player, 2001})
    end)

    expect(Resistance, :defend, fn %{status: :sc_blind, rate: 10_000, tick: tick}, _ ->
      {:ok, tick}
    end)

    assert {:ok, _} = module.on_unit_hit(group, group.origin, {:player, 2001}, 0)
    assert StatusStorage.has_status?(:player, 2001, :sc_blind)
  end

  test "Grand Darkness spends three charges per cell and includes its caster" do
    {module, group} = field(339, 5)
    assert {:ok, placement} = module.on_place(group)
    assert length(placement.cells) == 29
    assert placement.duration == 950 and placement.interval == 300
    assert placement.state.hits_caster
    assert Enum.all?(placement.state.cell_charges, fn {_, count} -> count == 3 end)
    group = %{group | state: placement.state}
    stub(Combat, :prepare_skill_unit_hit, fn _, _, _ -> {:error, :miss} end)
    assert {:ok, second} = module.on_unit_hit(group, group.origin, {:player, 2001}, 0)
    assert {:ok, third} = module.on_unit_hit(second, group.origin, {:player, 2001}, 300)

    assert {:ok, _, [{:after_cell, {:remove_cells, 55, [{100, 100}]}}]} =
             module.on_unit_hit(third, group.origin, {:player, 2001}, 600)
  end

  for {level, range, base} <- [{1, 5, 100}, {7, 5, 666}, {9, 9, 666}, {10, 13, 666}] do
    test "Evil Land level #{level} strikes for the full heal amount and rolls Blind", %{mob: mob} do
      {module, group} = field(670, unquote(level))
      assert {:ok, placement} = module.on_place(group)
      assert length(placement.cells) == 9
      assert placement.unit_range == unquote(range)
      assert placement.duration == 2900 + 1000 * unquote(level)

      stub(Combat, :execute_misc_attack, fn _, {:player, 2001}, opts ->
        assert opts[:base_damage] == unquote(base)
        send(self(), opts[:notify_on_survive])
        :ok
      end)

      assert {:ok, _} = module.on_unit_hit(group, group.origin, {:player, 2001}, 0)
      assert_received {_, rider, payload}
      land(mob, rider, payload, :sc_blind, 500 * unquote(level))
    end
  end

  test "Evil Land heals an injured demon rather than hitting it" do
    demon =
      build(:mob_state,
        instance_id: 1002,
        hp: 100,
        map_name: "prontera",
        x: 101,
        y: 100,
        mob_data: TestMob.definition(race: :demon, hp: 2000)
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, 1002, MobState, demon, self())
    {module, group} = field(670, 7)
    reject(&Combat.execute_misc_attack/3)
    assert {:ok, _} = module.on_unit_hit(group, group.origin, {:mob, 1002}, 0)
    assert_received {:"$gen_cast", {:unit, {:heal, 666}}}
  end

  defp field(id, level) do
    assert {:ok, definition} = Catalog.by_id(id)
    assert {:ok, module} = Catalog.active_module_for(definition.name)

    {module,
     %Group{
       group_id: 55,
       skill_id: id,
       skill_name: definition.name,
       level: level,
       caster_id: 1001,
       caster_type: :mob,
       center: {100, 100},
       origin: {100, 100}
     }}
  end

  defp cast(mob, id, name, level, target) do
    row = %{skill: name, skill_id: id, level: level, target: target, condition: %{type: :always}}
    assert :ok = Executor.execute(mob, row)
  end

  defp land(mob, module, payload, status, rate) do
    duration = if GameMode.mode() == :renewal, do: 18_000, else: 30_000
    refute StatusStorage.has_status?(:player, 2001, status)

    expect(Resistance, :defend, fn %{status: ^status, rate: ^rate, tick: ^duration}, _ ->
      {:ok, duration}
    end)

    assert :ok = module.deferred(payload, mob)
    assert %{source_id: 1001} = StatusStorage.get_status(:player, 2001, status)
  end
end
