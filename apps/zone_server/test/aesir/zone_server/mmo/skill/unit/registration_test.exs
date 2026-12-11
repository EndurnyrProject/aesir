defmodule Aesir.ZoneServer.Mmo.Skill.Unit.RegistrationTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Net.SkillUnitDespawn
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.LifecyclePolicy
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlWarp
  alias Aesir.ZoneServer.Mmo.Skills.Sage.ElementField
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaVolcano
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.SpatialIndex

  @now 1_000

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(SpatialIndex, :get_all_units_in_range, fn _map, _x, _y, _range -> [] end)
    clock = :atomics.new(1, signed: true)
    :atomics.put(clock, 1, @now)

    manager =
      start_supervised!(
        {Manager,
         name: nil,
         clock: fn -> :atomics.get(clock, 1) end,
         schedule_tick: fn _pid, _interval -> :ok end,
         unit_available?: fn _type, _id, _map -> true end}
      )

    allow(SpatialIndex, self(), manager)
    allow(Cell, self(), manager)
    {:ok, manager: manager, clock: clock}
  end

  describe "a member that clears only while the caster holds the family" do
    test "Volcano keeps a lone companion", %{manager: manager} do
      kaensin = register!(manager, :kaensin, {30, 40})
      volcano = register!(manager, :volcano, {10, 20})

      assert %Group{} = Storage.get(kaensin.group_id)
      assert %Group{} = Storage.get(volcano.group_id)
    end

    test "Volcano clears a held Deluge and companion and inherits the Deluge's time", %{
      manager: manager
    } do
      kaensin = register!(manager, :kaensin, {30, 40}, created_at: 500)
      deluge = register!(manager, :deluge, {10, 20}, created_at: 600, expires_at: 10_000)
      volcano = register!(manager, :volcano, {50, 60})

      assert Storage.get(deluge.group_id) == nil
      assert Storage.get(kaensin.group_id) == nil
      assert %Group{expires_at: 10_000} = Storage.get(volcano.group_id)
    end

    test "Volcano clears a held Suiton with a fresh duration", %{manager: manager} do
      suiton = register!(manager, :suiton, {10, 20}, expires_at: 10_000)
      volcano = register!(manager, :volcano, {50, 60}, expires_at: 61_000)

      assert Storage.get(suiton.group_id) == nil
      assert %Group{expires_at: 61_000} = Storage.get(volcano.group_id)
    end

    test "Land Protector clears a companion and inherits a field with exactly zero left", %{
      manager: manager
    } do
      kaensin = register!(manager, :kaensin, {50, 60})
      register!(manager, :volcano, {10, 20}, created_at: 500, expires_at: @now)
      land_protector = register!(manager, :land_protector, {30, 40}, expires_at: 166_000)

      assert Storage.get(kaensin.group_id) == nil
      assert %Group{expires_at: @now} = Storage.get(land_protector.group_id)
    end

    test "a trio field over one whose remaining time is exactly zero starts fresh", %{
      manager: manager
    } do
      register!(manager, :deluge, {10, 20}, created_at: 500, expires_at: @now)
      volcano = register!(manager, :volcano, {30, 40}, expires_at: 61_000)

      assert %Group{expires_at: 61_000} = Storage.get(volcano.group_id)
    end

    test "a trio field cast with time left inherits zero when the field runs out first", %{
      manager: manager
    } do
      register!(manager, :deluge, {10, 20}, created_at: 500, expires_at: @now)

      volcano =
        register!(manager, :volcano, {30, 40}, cast_ended_at: @now - 1, expires_at: 60_999)

      assert %Group{expires_at: @now} = Storage.get(volcano.group_id)
    end

    test "Land Protector starts fresh when Volcano just inherited zero from Deluge", %{
      manager: manager
    } do
      register!(manager, :deluge, {10, 20}, created_at: 500, expires_at: @now)
      volcano = register!(manager, :volcano, {30, 40}, cast_ended_at: @now - 1)
      assert %Group{created_at: @now, expires_at: @now} = Storage.get(volcano.group_id)

      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> @now end)
      stub(Cell, :traversable?, fn _map, _x, _y -> true end)
      assert {:ok, protector} = Unit.place_group(group(:land_protector, {50, 60}), {50, 60})

      refute Storage.get(volcano.group_id)
      assert %Group{created_at: @now, expires_at: 166_000} = Storage.get(protector.group_id)
    end

    test "a trio field cast with time left starts fresh when the field is past due", %{
      manager: manager
    } do
      register!(manager, :deluge, {10, 20}, created_at: 500, expires_at: @now - 1)

      volcano =
        register!(manager, :volcano, {30, 40}, cast_ended_at: @now - 2, expires_at: 60_998)

      assert %Group{expires_at: 60_998} = Storage.get(volcano.group_id)
    end

    test "the replacement keeps the full remaining duration after the donor despawns", %{
      manager: manager,
      clock: clock
    } do
      donor = register!(manager, :deluge, {10, 20}, expires_at: 1_100)
      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> :atomics.get(clock, 1) end)

      stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
        if match?(%SkillUnitDespawn{group_id: id} when id == donor.group_id, packet),
          do: :atomics.put(clock, 1, 1_001)

        :ok
      end)

      stub(Cell, :traversable?, fn _map, _x, _y ->
        :atomics.compare_exchange(clock, 1, 1_001, 1_002)
        true
      end)

      allow(Broadcast, self(), manager)
      assert {:ok, volcano} = Unit.place_group(group(:volcano, {100, 120}), {100, 120})

      :ok = Manager.tick(manager, 1_100)
      assert %Group{created_at: 1_001, expires_at: 1_101} = Storage.get(volcano.group_id)
      assert :atomics.get(clock, 1) == 1_002
      :ok = Manager.tick(manager, 1_101)
      refute Storage.get(volcano.group_id)
    end

    test "a trio field placed as the field runs out inherits zero after its cell checks outlast it",
         %{manager: manager, clock: clock} do
      register!(manager, :deluge, {10, 20}, expires_at: @now + 1)
      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> :atomics.get(clock, 1) end)

      stub(SaVolcano, :on_place, fn group ->
        :atomics.put(clock, 1, @now + 1)
        call_original(SaVolcano, :on_place, [group])
      end)

      stub(Cell, :traversable?, fn _map, _x, _y ->
        :atomics.put(clock, 1, @now + 2)
        true
      end)

      assert {:ok, volcano} = Unit.place_group(group(:volcano, {100, 120}), {100, 120})
      assert %Group{expires_at: 1_001} = Storage.get(volcano.group_id)
    end

    test "a trio field keeps the time it sampled when a tick reaps the field before registration",
         %{manager: manager, clock: clock} do
      deluge = register!(manager, :deluge, {10, 20}, created_at: 500, expires_at: @now + 1)
      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> :atomics.get(clock, 1) end)
      stub(Cell, :traversable?, fn _map, _x, _y -> true end)

      stub(Manager, :place_family, fn group, placement, sample ->
        :ok = Manager.tick(manager, @now + 1)
        refute Storage.get(deluge.group_id)
        call_original(Manager, :place_family, [group, placement, sample])
      end)

      assert {:ok, volcano} = Unit.place_group(group(:volcano, {100, 120}), {100, 120})
      assert %Group{expires_at: 1_001} = Storage.get(volcano.group_id)
    end
  end

  describe "a member or companion that always clears" do
    test "Suiton replacing a Deluge keeps its own duration", %{manager: manager} do
      deluge = register!(manager, :deluge, {10, 20}, expires_at: 11_000)
      suiton = register!(manager, :suiton, {30, 40}, expires_at: 16_000)

      assert Storage.get(deluge.group_id) == nil
      assert %Group{expires_at: 16_000} = Storage.get(suiton.group_id)
    end

    test "Kaensin clears the caster's Kaensin and Deluge and keeps its own duration", %{
      manager: manager
    } do
      old_kaensin = register!(manager, :kaensin, {30, 40})
      deluge = register!(manager, :deluge, {10, 20}, expires_at: 11_000)
      kaensin = register!(manager, :kaensin, {50, 60}, expires_at: 21_000)

      assert Storage.get(deluge.group_id) == nil
      assert Storage.get(old_kaensin.group_id) == nil
      assert %Group{expires_at: 21_000} = Storage.get(kaensin.group_id)
    end

    test "an empty Kaensin footprint still clears a lone companion and is a paid refusal", %{
      manager: manager
    } do
      old_kaensin = register!(manager, :kaensin, {30, 40})
      empty = %{group(:kaensin, {50, 60}) | cells: []}

      assert {:error, reason} = Manager.register(manager, empty)
      assert reason == :no_walkable_cells
      assert Unit.paid_refusal?(reason)
      assert Storage.get(old_kaensin.group_id) == nil
      assert Storage.get(empty.group_id) == nil
    end
  end

  describe "an element field over other units" do
    test "another caster's Safety Wall cell keeps a Volcano cell off", %{manager: manager} do
      register!(manager, :safety_wall, {10, 20}, caster_id: 200)
      volcano = register!(manager, :volcano, {11, 20}, cells: [{10, 20}, {11, 20}])

      assert %Group{cells: [{11, 20}]} = Storage.get(volcano.group_id)
    end

    test "Storm Gust and Sanctuary cells do not", %{manager: manager} do
      register!(manager, :storm_gust, {10, 20}, caster_id: 200)
      register!(manager, :sanctuary, {11, 20}, caster_id: 200)
      volcano = register!(manager, :volcano, {11, 20}, cells: [{10, 20}, {11, 20}])

      assert %Group{cells: [{10, 20}, {11, 20}]} = Storage.get(volcano.group_id)
    end

    test "the caster's own replaced Deluge does not", %{manager: manager} do
      deluge = register!(manager, :deluge, {10, 20})
      volcano = register!(manager, :volcano, {10, 20})

      refute Storage.get(deluge.group_id)
      assert %Group{cells: [{10, 20}]} = Storage.get(volcano.group_id)
    end

    test "a sprung Ankle Snare does and an armed one does not", %{manager: manager} do
      register!(manager, :ankle_snare, {10, 20}, caster_id: 200, state: %{zero_unit_range: true})
      register!(manager, :ankle_snare, {15, 20}, caster_id: 200)
      volcano = register!(manager, :volcano, {15, 20}, cells: [{10, 20}, {15, 20}])

      assert %Group{cells: [{15, 20}]} = Storage.get(volcano.group_id)
    end

    test "a fully covered footprint is a paid refusal", %{manager: manager} do
      register!(manager, :safety_wall, {10, 20}, caster_id: 200)
      volcano = group(:volcano, {10, 20})

      assert {:error, reason} = Manager.register(manager, volcano)
      assert Unit.paid_refusal?(reason)
      refute Storage.get(volcano.group_id)
    end
  end

  describe "element field catalysts" do
    setup %{manager: manager} do
      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> @now end)
      stub(Cell, :traversable?, fn _map, _x, _y -> true end)
      {:ok, caster: build(:player_state)}
    end

    test "a live Deluge spares the replacement gemstone, even if placement keeps no cells", %{
      caster: caster,
      manager: manager
    } do
      old = register!(manager, :deluge, {110, 120}, caster_id: caster.character_id)
      stub(Cell, :traversable?, fn _map, _x, _y -> false end)

      assert {:ok, ^caster, :no_consume} =
               SaVolcano.cast(caster, {:ground, 100, 120}, 1, SaVolcano.definition())

      refute Storage.get(old.group_id)
    end

    test "a Deluge out of time at cast end does not spare the gemstone", %{
      caster: caster,
      manager: manager
    } do
      register!(manager, :deluge, {110, 120},
        caster_id: caster.character_id,
        created_at: 500,
        expires_at: @now
      )

      assert {:ok, ^caster} =
               SaVolcano.cast(caster, {:ground, 100, 120}, 1, SaVolcano.definition())
    end

    test "Land Protector does not spare the gemstone", %{caster: caster, manager: manager} do
      register!(manager, :land_protector, {110, 120}, caster_id: caster.character_id)

      assert {:ok, ^caster} =
               SaVolcano.cast(caster, {:ground, 100, 120}, 1, SaVolcano.definition())
    end
  end

  describe "group timers" do
    test "a Warp Portal opens a full delay after its setup, not after its cast end", %{
      manager: manager,
      clock: clock
    } do
      Process.put({Manager, :server}, manager)
      stub(Manager, :default_clock, fn -> :atomics.get(clock, 1) end)
      stub(Cell, :traversable?, fn _map, _x, _y -> true end)

      stub(AlWarp, :on_place, fn group ->
        :atomics.put(clock, 1, @now + 1)
        call_original(AlWarp, :on_place, [group])
      end)

      warp =
        build(:skill_unit_group,
          skill_id: 27,
          skill_name: :al_warp,
          level: 1,
          caster_id: 100,
          caster_type: :player,
          map_name: "prontera",
          center: {100, 120},
          state: %{dest: {"prontera", 150, 150}}
        )

      assert {:ok, portal} = Unit.place_group(warp, {100, 120})

      :ok = Manager.tick(manager, @now + 2_000)
      refute Storage.get(portal.group_id).state.opened

      :ok = Manager.tick(manager, @now + 2_001)
      assert Storage.get(portal.group_id).state.opened
    end
  end

  defp register!(manager, kind, cell, attrs \\ []) do
    group = group(kind, cell, attrs)
    :ok = Manager.register(manager, group)
    group
  end

  defp group(kind, cell, attrs \\ []) do
    {skill_id, skill_name, policy} = skill(kind)

    build(
      :skill_unit_group,
      Keyword.merge(
        [
          skill_id: skill_id,
          skill_name: skill_name,
          level: 1,
          caster_id: 100,
          caster_type: :player,
          map_name: "prontera",
          center: cell,
          cells: [cell],
          cast_ended_at: @now,
          created_at: @now,
          expires_at: @now + 60_000,
          interval: 1_000,
          visibility: :public,
          lifecycle_policy: policy
        ],
        attrs
      )
    )
  end

  defp skill(:volcano), do: {285, :sa_volcano, ElementField.policy(true)}
  defp skill(:safety_wall), do: {12, :mg_safetywall, %LifecyclePolicy{}}
  defp skill(:storm_gust), do: {89, :wz_stormgust, %LifecyclePolicy{}}
  defp skill(:sanctuary), do: {70, :pr_sanctuary, %LifecyclePolicy{}}
  defp skill(:ankle_snare), do: {117, :ht_anklesnare, %LifecyclePolicy{}}
  defp skill(:deluge), do: {286, :sa_deluge, ElementField.policy(true)}
  defp skill(:land_protector), do: {288, :sa_landprotector, ElementField.policy()}
  defp skill(:suiton), do: {538, :nj_suiton, %{ElementField.policy() | family_clear: :always}}

  defp skill(:kaensin),
    do: {535, :nj_kaensin, %LifecyclePolicy{family_companion: ElementField.family()}}
end
