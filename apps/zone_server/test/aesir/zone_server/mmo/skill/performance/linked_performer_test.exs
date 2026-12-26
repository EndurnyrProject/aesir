defmodule Aesir.ZoneServer.Mmo.Skill.Performance.LinkedPerformerTest do
  # The fields act inside a skill-unit manager, which needs global stubs.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory, only: [build: 2]

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.StatusChange
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Ground.Trigger
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Field
  alias Aesir.ZoneServer.Mmo.Skill.Unit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @map "linked_performer_test"

  # Only pre-renewal performs in fields; a renewal performance is an instant buff.
  @moduletag game_mode: :pre_renewal

  @own_statuses [
    ba_whistle: :sc_whistle,
    ba_assassincross: :sc_assncross,
    ba_poembragi: :sc_poembragi,
    ba_appleidun: :sc_appleidun,
    dc_humming: :sc_humming,
    dc_fortunekiss: :sc_fortunekiss,
    dc_serviceforyou: :sc_serviceforyou,
    bd_drumbattlefield: :sc_drumbattle,
    bd_ringnibelungen: :sc_nibelungen,
    bd_rokisweil: :sc_rokisweil,
    bd_intoabyss: :sc_intoabyss,
    bd_siegfried: :sc_siegfried,
    cg_hermode: :sc_hermode
  ]

  # These target enemies, and a performer is never its own enemy.
  @enemy_statuses [
    dc_dontforgetme: :sc_dontforgetme,
    bd_richmankim: :sc_richmankim,
    bd_eternalchaos: :sc_eternalchaos
  ]

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 40, 40)})
    manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
    Process.put({Manager, :server}, manager)
    %{manager: manager}
  end

  describe "standing in the own field" do
    for {skill, status} <- @own_statuses do
      test "#{skill} affects a linked performer and not an unlinked one" do
        linked = performer(1, {10, 10})
        unlinked = performer(2, {30, 30})
        link(1)

        perform(linked, unquote(skill))
        perform(unlinked, unquote(skill))

        assert StatusStorage.has_status?(:player, 1, unquote(status))
        refute StatusStorage.has_status?(:player, 2, unquote(status))
      end
    end

    for {skill, status} <- @enemy_statuses do
      test "#{skill} takes enemies and leaves a linked performer alone" do
        caster = performer(1, {10, 10})
        link(1)
        monster(42, {11, 10})

        perform(caster, unquote(skill))

        assert StatusStorage.has_status?(:mob, 42, unquote(status))
        refute StatusStorage.has_status?(:player, 1, unquote(status))
      end
    end

    test "an ensemble affects its linked performer after it left the party" do
      caster = performer(1, {10, 10})
      link(1)
      [group] = perform(caster, :bd_drumbattlefield)
      :ok = UnitRegistry.update_unit_state(:player, 1, %{caster | party_id: 0})
      :ok = Interpreter.remove_status(:player, 1, :sc_drumbattle)

      step(1, {10, 10}, {11, 10})

      assert {11, 10} in group.cells
      assert StatusStorage.has_status?(:player, 1, :sc_drumbattle)
    end
  end

  describe "the field's own pass" do
    test "Apple of Idun heals a linked performer and not an unlinked one", %{manager: manager} do
      test_pid = self()

      stub(DamageApplication, :apply_heal, fn :player, id, amount, source ->
        send(test_pid, {:healed, id, amount, source})
        :ok
      end)

      linked = performer(1, {10, 10}, vit: 50)
      unlinked = performer(2, {30, 30}, vit: 50)
      link(1)
      perform(linked, :ba_appleidun, 10)
      perform(unlinked, :ba_appleidun, 10)

      :ok = Manager.tick(manager)

      # 30 + 5 * level 10 + 50 VIT / 2, without Music Lessons.
      assert_received {:healed, 1, 105, 1}
      refute_received {:healed, 2, _amount, _source}
    end

    for skill <- [:bd_lullaby, :dc_uglydance, :ba_dissonance] do
      test "#{skill} never reaches its performer, linked or not" do
        caster = performer(1, {10, 10})
        monster(42, {10, 10})
        [group] = perform(caster, unquote(skill))
        occupants = [{:player, 1}, {:mob, 42}]

        assert Field.unit_targets(group, {10, 10}, occupants) == [{:mob, 42}]
        link(1)
        assert Field.unit_targets(group, {10, 10}, occupants) == [{:mob, 42}]
      end
    end

    test "a dissonant cell of the own Apple of Idun never reaches its linked performer" do
      caster = performer(1, {10, 10})
      other = performer(2, {11, 10})
      link(1)
      [group] = perform(caster, :ba_appleidun)
      assert Field.unit_targets(group, {10, 10}, [{:player, 1}]) == [{:player, 1}]

      perform(other, :ba_appleidun)
      assert Field.unit_targets(group, {10, 10}, [{:player, 1}]) == []
    end
  end

  describe "leaving the own field" do
    test "a performer linked mid-song takes its song at the next step and keeps it 20 s after leaving" do
      caster = performer(1, {10, 10})
      perform(caster, :ba_whistle)
      link(1)
      refute StatusStorage.has_status?(:player, 1, :sc_whistle)

      step(1, {10, 10}, {11, 10})
      assert %{val4: 0} = StatusStorage.get_status(:player, 1, :sc_whistle)

      step(1, {11, 10}, {20, 10})
      assert_lingering(1, :sc_whistle)
    end

    test "a linked performer keeps its song for the 20 s linger after the song ends" do
      caster = performer(1, {10, 10})
      link(1)
      [group] = perform(caster, :ba_whistle)

      :ok = Unit.destroy(group.group_id)

      assert_lingering(1, :sc_whistle)
    end

    test "a linked performer loses its ensemble at once when stepping off" do
      caster = performer(1, {10, 10})
      link(1)
      perform(caster, :bd_drumbattlefield)

      step(1, {10, 10}, {20, 10})

      refute StatusStorage.has_status?(:player, 1, :sc_drumbattle)
      refute StatusStorage.has_status?(:player, 1, :sc_dancing)
    end

    test "losing the link mid-song keeps the song's full time, whatever the field does" do
      caster = performer(1, {10, 10})
      link(1)
      [group] = perform(caster, :ba_whistle)
      %{expires_at: full} = StatusStorage.get_status(:player, 1, :sc_whistle)

      :ok = Interpreter.remove_status(:player, 1, :sc_spirit)
      step(1, {10, 10}, {20, 10})
      step(1, {20, 10}, {10, 10})
      :ok = Unit.destroy(group.group_id)

      assert %{val4: 0, expires_at: ^full} = StatusStorage.get_status(:player, 1, :sc_whistle)
    end
  end

  describe "a song's time running out" do
    test "is renewed for a listener still on a sound cell of the song, not off it or on a dissonant one" do
      caster = performer(1, {10, 10})
      for {id, x} <- [{3, 11}, {4, 12}, {5, 13}], do: performer(id, {x, 10})
      perform(caster, :ba_whistle)

      # Back inside after a linger began, as entering again never refreshes it.
      step(3, {11, 10}, {20, 10})
      step(3, {20, 10}, {11, 10})
      assert_lingering(3, :sc_whistle)
      step(4, {12, 10}, {21, 10})
      perform(performer(2, {16, 10}), :ba_poembragi)

      for id <- 3..5, do: run_out(id, :sc_whistle)

      assert_renewed(3, :sc_whistle, 60_000)
      refute StatusStorage.has_status?(:player, 4, :sc_whistle)
      refute StatusStorage.has_status?(:player, 5, :sc_whistle)
    end

    test "is renewed for a linked performer still in its song" do
      caster = performer(1, {10, 10})
      link(1)
      perform(caster, :ba_whistle)

      run_out(1, :sc_whistle)
      assert_renewed(1, :sc_whistle, 60_000)

      :ok = Interpreter.remove_status(:player, 1, :sc_spirit)
      run_out(1, :sc_whistle)
      refute StatusStorage.has_status?(:player, 1, :sc_whistle)
    end

    test "is renewed and holds up no other status while the fields' manager answers nobody",
         %{manager: manager} do
      caster = performer(1, {10, 10})
      performer(3, {11, 10})
      performer(4, {30, 30})
      perform(caster, :ba_whistle)
      link(4)
      :ok = :sys.suspend(manager)

      make_due(3, :sc_whistle)
      make_due(4, :sc_spirit)
      sweep()

      assert_renewed(3, :sc_whistle, 60_000)
      refute StatusStorage.has_status?(:player, 4, :sc_spirit)
    end

    test "is renewed without showing the client anything" do
      caster = performer(1, {10, 10})
      performer(3, {11, 10})
      perform(caster, :ba_whistle)
      assert_received {:"$gen_cast", {:send_packet, %StatusChange{unit_id: 3, on: true}}}
      flush()

      run_out(3, :sc_whistle)

      assert_renewed(3, :sc_whistle, 60_000)
      refute_received {:"$gen_cast", {:send_packet, _packet}}
    end

    test "is shortened to the linger without showing the client anything" do
      caster = performer(1, {10, 10})
      performer(3, {11, 10})
      perform(caster, :ba_whistle)
      flush()

      step(3, {11, 10}, {20, 10})

      assert_lingering(3, :sc_whistle)
      refute_received {:"$gen_cast", {:send_packet, %StatusChange{}}}
    end

    test "leaves the 20 s linger to a listener stepping off during the renewal" do
      lingering_listener()

      while_renewing(fn -> step(3, {11, 10}, {20, 10}) end)
      run_out(3, :sc_whistle)

      assert_lingering(3, :sc_whistle)
    end

    test "leaves the 20 s linger when the song ends during the renewal" do
      group = lingering_listener()

      while_renewing(fn -> :ok = Unit.destroy(group.group_id) end)
      run_out(3, :sc_whistle)

      assert_lingering(3, :sc_whistle)
    end

    test "leaves the 20 s linger when the song has let its listeners go but still stands" do
      group = lingering_listener()

      expect(Storage, :delete, fn group_id ->
        run_out(3, :sc_whistle)
        call_original(Storage, :delete, [group_id])
      end)

      :ok = Unit.destroy(group.group_id)

      assert_lingering(3, :sc_whistle)
    end
  end

  describe "a renewal song's time running out" do
    @describetag game_mode: :renewal

    test "ends it on the spot, whatever field lies there" do
      performer(3, {11, 10})
      now = System.monotonic_time(:millisecond)

      :ok =
        Storage.insert(
          build(:skill_unit_group,
            skill_id: 319,
            skill_name: :ba_whistle,
            level: 1,
            caster_id: 1,
            caster_type: :player,
            map_name: @map,
            center: {11, 10},
            cells: [{11, 10}],
            created_at: now,
            expires_at: now + 60_000,
            state: %{
              performance: %{
                kind: :song,
                reach: :everyone,
                status_id: :sc_whistle,
                status_params: [],
                linger_ms: 20_000
              }
            }
          )
        )

      :ok = StatusStorage.apply_status(:player, 3, :sc_whistle, duration: 180_000)
      reject(&Storage.get_groups_at_cell/3)

      run_out(3, :sc_whistle)

      refute StatusStorage.has_status?(:player, 3, :sc_whistle)
    end
  end

  # Player 3 back on a cell of player 1's song, its linger still running.
  defp lingering_listener do
    caster = performer(1, {10, 10})
    performer(3, {11, 10})
    [group] = perform(caster, :ba_whistle)
    step(3, {11, 10}, {20, 10})
    step(3, {20, 10}, {11, 10})
    assert_lingering(3, :sc_whistle)
    group
  end

  # Runs `event` right after the status clock looked up the song on the cell.
  defp while_renewing(event) do
    stub(Storage, :get_groups_at_cell, &call_original(Storage, :get_groups_at_cell, [&1, &2, &3]))

    expect(Storage, :get_groups_at_cell, fn map_name, x, y ->
      groups = call_original(Storage, :get_groups_at_cell, [map_name, x, y])
      event.()
      groups
    end)
  end

  # Brings the held status to its deadline and lets the status clock act on it.
  defp run_out(id, status) do
    make_due(id, status)
    sweep()
  end

  defp make_due(id, status) do
    now = System.monotonic_time(:millisecond)
    :ok = StatusStorage.update_status(:player, id, status, &%{&1 | expires_at: now - 1})
  end

  defp sweep do
    {:noreply, _state} = StatusTickManager.handle_info(:tick, %StatusTickManager.State{})
  end

  defp flush do
    receive do
      _message -> flush()
    after
      0 -> :ok
    end
  end

  defp assert_renewed(id, status, lifetime) do
    now = System.monotonic_time(:millisecond)
    assert %{val4: 0, expires_at: expires_at} = StatusStorage.get_status(:player, id, status)
    assert_in_delta expires_at, now + lifetime, 1_000
  end

  defp assert_lingering(id, status) do
    now = System.monotonic_time(:millisecond)
    assert %{val4: 1, expires_at: expires_at} = StatusStorage.get_status(:player, id, status)
    assert_in_delta expires_at, now + 20_000, 1_000
  end

  # Performs a skill as its completed cast does and returns the performer's fields.
  defp perform(caster, skill, level \\ 1) do
    {:ok, definition} = Catalog.by_name(skill)
    {:ok, module} = Catalog.active_module_for(skill)
    {:ok, _caster} = module.cast(caster, :self, level, definition)
    Storage.get_groups_by_caster(:player, caster.character_id)
  end

  defp step(id, {old_x, old_y}, {x, y}) do
    :ok = SpatialIndex.update_unit_position(:player, id, x, y, @map)
    :ok = Trigger.on_step({:player, id}, @map, old_x, old_y, @map, x, y)
  end

  defp link(id) do
    :ok =
      Interpreter.apply_status(:player, id, :sc_spirit,
        val1: 1,
        val2: SoulLink.skill_id(:bard_dancer),
        duration: 150_000
      )
  end

  defp performer(id, {x, y}, opts \\ []) do
    state = %{
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Bard #{id}",
        last_map: @map,
        last_x: x,
        last_y: y,
        sex: "M",
        str: 1,
        agi: 1,
        vit: Keyword.get(opts, :vit, 1),
        int: 1,
        dex: 1,
        luk: 1,
        base_level: 50,
        job_level: 1,
        class: 19
      })
      | party_id: 7
    }

    :ok = UnitRegistry.register_player(state, self())
    :ok = SpatialIndex.add_unit(:player, id, x, y, @map)
    state
  end

  defp monster(id, {x, y}) do
    mob =
      %MobState{
        instance_id: id,
        mob_id: 1002,
        mob_data: Aesir.TestMob.definition(),
        spawn_ref: nil,
        x: x,
        y: y,
        map_name: @map,
        hp: 100,
        sp: 0,
        spawned_at: 0
      }
      |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)

    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, @map)
  end
end
