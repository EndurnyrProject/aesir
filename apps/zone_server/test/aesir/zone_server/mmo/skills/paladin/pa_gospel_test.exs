defmodule Aesir.ZoneServer.Mmo.Skills.Paladin.PaGospelTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Paladin.PaGospel
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Gospel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @caster_id 45_001

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Mimic.copy(ClearBuffs)
    Mimic.copy(Unit)

    caster =
      PlayerStateFixture.build(%{
        character_id: @caster_id,
        x: 120,
        y: 80,
        map_name: "prontera",
        stats: %{current_state: %{sp: 500}}
      })

    {:ok, definition} = Catalog.by_name(:pa_gospel)
    %{caster: caster, definition: definition}
  end

  test "definition: 10 levels, 80/100 SP, 60 s, self-targeted ground skill", %{
    definition: definition
  } do
    assert definition.id == 369
    assert definition.max_level == 10
    assert definition.sp_cost == [80, 80, 80, 80, 80, 100, 100, 100, 100, 100]
    assert definition.duration == List.duplicate(60_000, 10)
    assert definition.target_type == :self
    assert {:ok, PaGospel} = Catalog.ground_module_for(:pa_gospel)
  end

  test "the footprint is a 33-cell thick cross centred on the caster" do
    cells = PaGospel.thick_cross({120, 80})

    assert length(cells) == 33
    assert length(Enum.uniq(cells)) == 33
    assert {120, 80} in cells
    assert {117, 80} in cells and {123, 80} in cells
    assert {120, 77} in cells and {120, 83} in cells
    assert {121, 78} in cells
    refute {122, 78} in cells
    refute {118, 77} in cells
  end

  test "on_place describes a 60 s field ticking every 10 s", %{caster: _caster} do
    group = %Group{group_id: 1, skill_name: :pa_gospel, center: {120, 80}, level: 3}

    assert {:ok,
            %{
              cells: cells,
              interval: 10_000,
              duration: 60_000,
              state: %{},
              unit_range: 0,
              no_overlap: true
            }} = PaGospel.on_place(group)

    assert length(cells) == 33
  end

  test "casting plants the field and starts the chant", %{
    caster: caster,
    definition: definition
  } do
    group = %Group{group_id: 501, skill_name: :pa_gospel}

    expect(Unit, :place, fn ^caster, :pa_gospel, 4, {120, 80} -> {:ok, group} end)

    expect(Interpreter, :apply_status, fn :player, @caster_id, :sc_gospel, params ->
      assert params[:val1] == 4
      assert params[:val2] == 501
      assert params[:duration] == 60_000
      assert params[:caster_id] == @caster_id
      :ok
    end)

    assert {:ok, ^caster} = PaGospel.cast(caster, :self, 4, definition)
  end

  test "the chant's start wipes the caster's buffs, debuffs and chemical protection" do
    expect(ClearBuffs, :clear, fn {:player, @caster_id}, [:buffs, :debuffs, :chem_protect] ->
      :ok
    end)

    entry = %StatusEntry{type: :sc_gospel, val1: 4}
    assert {:ok, ^entry} = Gospel.on_apply({:player, @caster_id}, entry, %{loaded: false})
  end

  test "casting ends a Gospel held from someone else's field, whatever its level", %{
    caster: caster,
    definition: definition
  } do
    :ok = StatusStorage.apply_status(:player, @caster_id, :sc_gospel_neutral, val1: 10)

    stub(Unit, :place, fn _c, _n, _l, _cell ->
      {:ok, %Group{group_id: 505, skill_name: :pa_gospel}}
    end)

    stub(Interpreter, :apply_status, fn :player, @caster_id, :sc_gospel, _params -> :ok end)

    assert {:ok, ^caster} = PaGospel.cast(caster, :self, 1, definition)
    refute StatusStorage.has_status?(:player, @caster_id, :sc_gospel_neutral)
  end

  test "a refused chant status keeps the field and leaves the caster's statuses alone", %{
    caster: caster,
    definition: definition
  } do
    stub(Unit, :place, fn _c, _n, _l, _cell ->
      {:ok, %Group{group_id: 502, skill_name: :pa_gospel}}
    end)

    stub(Interpreter, :apply_status, fn :player, _id, :sc_gospel, _p -> {:error, :prevented} end)
    reject(&ClearBuffs.clear/3)
    reject(&Unit.destroy_async/1)

    assert {:ok, ^caster} = PaGospel.cast(caster, :self, 1, definition)
  end

  test "a dropped footprint plants nothing and starts no chant", %{
    caster: caster,
    definition: definition
  } do
    stub(Unit, :place, fn _c, _n, _l, _cell -> {:error, :no_walkable_cells} end)
    reject(&Interpreter.apply_status/4)
    reject(&ClearBuffs.clear/3)

    assert {:ok, ^caster} = PaGospel.cast(caster, :self, 1, definition)
  end

  test "a refused reiteration still raises the placement error", %{
    caster: caster,
    definition: definition
  } do
    stub(Unit, :place, fn _c, _n, _l, _cell -> {:error, :unit_placement_refused} end)
    reject(&Interpreter.apply_status/4)

    assert {:error, :unit_placement_refused} = PaGospel.cast(caster, :self, 1, definition)
  end

  test "recasting while chanting ends the chant and spares the skill's items", %{
    caster: caster,
    definition: definition
  } do
    :ok = StatusStorage.apply_status(:player, @caster_id, :sc_gospel, val1: 1, val2: 503)
    reject(&ClearBuffs.clear/3)
    reject(&Unit.place/4)
    expect(Interpreter, :remove_status, fn :player, @caster_id, :sc_gospel -> :ok end)

    assert {:ok, ^caster, :no_consume} = PaGospel.cast(caster, :self, 1, definition)
  end

  test "the field ending removes the caster lock" do
    group = %Group{group_id: 504, skill_name: :pa_gospel, caster_id: @caster_id}

    expect(Interpreter, :remove_status, fn :player,
                                           @caster_id,
                                           :sc_gospel,
                                           owner_refresh: :notify ->
      :ok
    end)

    assert :ok = PaGospel.on_expire(group)
  end

  test "the field stays while its Paladin is in the world and expires once they are gone", %{
    caster: caster
  } do
    group = %Group{
      group_id: 505,
      skill_name: :pa_gospel,
      caster_type: :player,
      caster_id: @caster_id
    }

    assert {:expire, ^group} = PaGospel.on_interval(group, 10_000)

    :ok = UnitRegistry.register_player(%{caster | account_id: @caster_id}, self())

    assert {:ok, ^group} = PaGospel.on_interval(group, 10_000)
  end

  test "a mob caster is refused", %{definition: definition} do
    assert {:error, :player_only} =
             PaGospel.cast(struct(MobState, instance_id: 9), :self, 1, definition)
  end
end
