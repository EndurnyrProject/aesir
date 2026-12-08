defmodule Aesir.ZoneServer.Mmo.Skills.CombatPermissionsRidersTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaFrostjoker
  alias Aesir.ZoneServer.Mmo.Skills.Dancer.DcScream
  alias Aesir.ZoneServer.Mmo.Skills.Monk.MoAbsorbspirits
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrBenedictio
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ruwach
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  for {name, skill, status} <- [
        {"Frost Joker", BaFrostjoker, :sc_freeze},
        {"Scream", DcScream, :sc_stun}
      ] do
    @skill skill
    @status status

    describe name do
      test "skips an immune party member, and every party member of a disable_pvp caster" do
        map = unique_map()
        caster = register_player(1_001, map, 100, 200, party_id: 10)
        register_player(1_002, map, 101, 200, party_id: 10)
        register_player(1_003, map, 99, 200, party_id: 10)
        flag(1_003, [:immune])
        test_pid = self()

        stub(StatusInterpreter, :apply_status, fn type, id, @status, _params ->
          send(test_pid, {:inflicted, type, id})
          :ok
        end)

        :ok = @skill.deferred(screen_payload(caster), caster)

        assert_received {:inflicted, :player, 1_002}
        refute_received {:inflicted, :player, 1_003}

        flag(1_001, [:pvp])
        :ok = @skill.deferred(screen_payload(caster), caster)

        refute_received {:inflicted, :player, _id}
      end
    end
  end

  describe "Benedictio Sanctissimi Sacramenti" do
    test "does not bless an immune bystander; by a disable_pvp caster it blesses nobody, itself included" do
      map = unique_map()
      caster = register_player(1_001, map, 150, 150, dir: 4)
      register_player(1_002, map, 149, 150, stats: %{progression: %{job_id: 4}})
      register_player(1_003, map, 151, 150, stats: %{progression: %{job_id: 4}})
      register_player(1_004, map, 150, 151)
      register_player(1_005, map, 150, 149)
      flag(1_005, [:immune])
      test_pid = self()

      stub(PlayerSession, :try_consume_sp, fn _pid, 10 -> :ok end)
      stub(Combat, :splash_targets, fn ^map, {150, 150}, 1, 1_001 -> [] end)

      stub(StatusInterpreter, :apply_status, fn :player, id, :sc_benedictio, _params ->
        send(test_pid, {:blessed, id})
        :ok
      end)

      assert {:ok, _caster} =
               PrBenedictio.cast(caster, {:ground, 150, 150}, 1, PrBenedictio.definition())

      for id <- [1_001, 1_002, 1_003, 1_004], do: assert_received({:blessed, ^id})
      refute_received {:blessed, 1_005}

      flag(1_001, [:pvp])

      assert {:ok, _caster} =
               PrBenedictio.cast(caster, {:ground, 150, 150}, 1, PrBenedictio.definition())

      refute_received {:blessed, _id}
    end
  end

  describe "Ruwach" do
    test "strikes only the enemies it reveals, sparing a monster for a disable_pvm caster and an immune hidden player" do
      map = unique_map()
      :ok = MapFlags.set_runtime(map, :pvp, true)
      register_player(1_001, map, 100, 100)
      register_calculated_player(1_002, map, 101, 100)
      register_calculated_player(1_003, map, 99, 100)
      register_player(1_004, map, 100, 99)
      flag(1_003, [:immune])
      mob = register_mob(4_242, map, 100, 101)
      hidden = [{:player, 1_002}, {:player, 1_003}, {:mob, mob.instance_id}]
      test_pid = self()

      stub(Combat, :apply_skill_unit_damage, fn _caster, type, id, 24, 1, :holy, 145, _opts ->
        send(test_pid, {:hit, type, id})
        :ok
      end)

      Enum.each(hidden, &conceal/1)
      Ruwach.on_tick({:player, 1_001}, :instance, %{target_id: 1_001})

      assert_received {:hit, :player, 1_002}
      assert_received {:hit, :mob, mob_id} when mob_id == mob.instance_id
      refute_received {:hit, :player, 1_003}
      refute_received {:hit, :player, 1_004}

      refute Enum.any?(hidden, fn {type, id} ->
               StatusStorage.has_status?(type, id, :sc_hiding)
             end)

      flag(1_001, [:pvm])
      Enum.each(hidden, &conceal/1)
      Ruwach.on_tick({:player, 1_001}, :instance, %{target_id: 1_001})

      assert_received {:hit, :player, 1_002}
      refute_received {:hit, :mob, _id}
      refute StatusStorage.has_status?(:mob, mob.instance_id, :sc_hiding)
    end

    test "two pulses that both find an enemy hidden strike it once" do
      map = unique_map()
      :ok = MapFlags.set_runtime(map, :pvp, true)
      register_player(1_001, map, 100, 100)
      register_player(1_005, map, 102, 100)
      register_calculated_player(1_002, map, 101, 100)
      conceal({:player, 1_002})
      test_pid = self()

      stub(Combat, :apply_skill_unit_damage, fn _caster, type, id, 24, 1, :holy, 145, _opts ->
        send(test_pid, {:hit, type, id})
        :ok
      end)

      Process.put(:second_pulse, true)

      stub(StatusStorage, :get_status, fn type, id, status ->
        held = call_original(StatusStorage, :get_status, [type, id, status])

        if {type, id, status} == {:player, 1_002, :sc_hiding} and Process.delete(:second_pulse),
          do: Ruwach.on_tick({:player, 1_005}, :instance, %{target_id: 1_005})

        held
      end)

      Ruwach.on_tick({:player, 1_001}, :instance, %{target_id: 1_001})

      assert_received {:hit, :player, 1_002}
      refute_received {:hit, :player, 1_002}
      refute StatusStorage.has_status?(:player, 1_002, :sc_hiding)
    end

    test "a pulse that ends one of two concealments and a pulse that ends the other strike once" do
      map = unique_map()
      :ok = MapFlags.set_runtime(map, :pvp, true)
      register_player(1_001, map, 100, 100)
      register_player(1_005, map, 102, 100)
      register_calculated_player(1_002, map, 101, 100)
      conceal({:player, 1_002})
      StatusStorage.apply_status(:player, 1_002, :sc_cloaking, duration: 30_000)
      test_pid = self()

      stub(Combat, :apply_skill_unit_damage, fn _caster, type, id, 24, 1, :holy, 145, _opts ->
        send(test_pid, {:hit, type, id})
        :ok
      end)

      Process.put(:second_pulse, true)

      stub(StatusInterpreter, :remove_status_if_current, fn type, id, status, held ->
        removed =
          call_original(StatusInterpreter, :remove_status_if_current, [type, id, status, held])

        if removed and Process.delete(:second_pulse),
          do: Ruwach.on_tick({:player, 1_005}, :instance, %{target_id: 1_005})

        removed
      end)

      Ruwach.on_tick({:player, 1_001}, :instance, %{target_id: 1_001})

      assert_received {:hit, :player, 1_002}
      refute_received {:hit, :player, 1_002}
      refute StatusStorage.has_status?(:player, 1_002, :sc_hiding)
      refute StatusStorage.has_status?(:player, 1_002, :sc_cloaking)
    end
  end

  describe "Sight Blaster" do
    for {name, placer, holder, flags} <- [
          {"a monster and its trap for a disable_pvm caster", {:mob, 4_242}, 1_001, [:pvm]},
          {"an immune player and that player's trap", {:player, 1_003}, 1_003, [:immune]}
        ] do
      @placer placer
      @holder holder
      @flags flags

      test "spares #{name}, keeping trap immunity, until the contact is permitted" do
        map = unique_map()
        :ok = MapFlags.set_runtime(map, :pvp, true)
        register_calculated_player(1_001, map, 100, 100)
        {_type, placer_id} = register_placer(@placer, map, 101, 100)
        place_trap(2_001, map, 99, 100, @placer)
        flag(@holder, @flags)
        test_pid = self()

        stub(Combat, :execute_magic_attack, fn _caster, id, _opts ->
          send(test_pid, {:struck, id})
          {:error, :invalid_target}
        end)

        :ok =
          StatusInterpreter.apply_status(:player, 1_001, :sc_sightblaster,
            caster_id: 1_001,
            val1: 1
          )

        :ok = StatusInterpreter.process_tick(:player, 1_001, :sc_sightblaster)

        refute_received {:struck, _id}
        assert trap_immune?(1_001)

        flag(@holder, [])
        :ok = StatusInterpreter.process_tick(:player, 1_001, :sc_sightblaster)

        assert_received {:struck, ^placer_id}
        assert_received {:struck, 2_001}
        refute trap_immune?(1_001)
      end
    end
  end

  describe "Absorb Spirits" do
    test "a disable_pvp caster fails to absorb its own spheres" do
      caster = register_player(1_001, unique_map(), 100, 100)
      caster = %{caster | spirit_spheres: SpiritSpheres.new()}

      assert {:deferred, _caster, {:absorb_local, _reward}} =
               MoAbsorbspirits.cast(caster, :self, 1, MoAbsorbspirits.definition())

      flag(1_001, [:pvp])

      assert {:failed, ^caster, :invalid_target} =
               MoAbsorbspirits.cast(caster, :self, 1, MoAbsorbspirits.definition())
    end
  end

  defp register_player(id, map, x, y, attrs \\ []) do
    :player_state
    |> build([character_id: id, map_name: map, x: x, y: y] ++ attrs)
    |> register()
  end

  defp register_calculated_player(id, map, x, y) do
    player =
      build(:player_state,
        character_id: id,
        map_name: map,
        x: x,
        y: y,
        stats: build(:player_stats, progression: %{base_level: 99, job_level: 50, job_id: 9})
      )

    register(%{player | stats: Calculator.calculate_stats(player.stats, id)})
  end

  defp register(player) do
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_unit(:player, player.character_id, player.x, player.y, player.map_name)
    player
  end

  defp conceal({type, id}), do: StatusStorage.apply_status(type, id, :sc_hiding, duration: 30_000)

  defp flag(id, flags), do: UnitRegistry.put_combat_flags(id, self(), MapSet.new(flags))

  defp unique_map, do: "perm_#{System.unique_integer([:positive])}"

  defp register_mob(id, map, x, y) do
    mob =
      %MobState{
        instance_id: id,
        mob_id: 1002,
        mob_data: TestMob.definition(),
        spawn_ref: nil,
        x: x,
        y: y,
        map_name: map,
        hp: 100,
        sp: 0,
        spawned_at: 0
      }
      |> TestMob.publish(max_hp: 100, max_sp: 0)

    :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, id, x, y, map)
    mob
  end

  defp register_placer({:mob, id} = ref, map, x, y) do
    register_mob(id, map, x, y)
    ref
  end

  defp register_placer({:player, id} = ref, map, x, y) do
    register_player(id, map, x, y)
    ref
  end

  defp place_trap(cell_id, map, x, y, {caster_type, caster_id}) do
    group_id = cell_id + 1

    :ok =
      Storage.insert(%Group{
        group_id: group_id,
        skill_id: 116,
        skill_name: :ht_landmine,
        caster_type: caster_type,
        caster_id: caster_id,
        map_name: map,
        cells: [{x, y}]
      })

    cell = %Cell{cell_id: cell_id, group_id: group_id, map_name: map, x: x, y: y, hp: 3_500}
    :ok = Storage.insert_cell(cell)
    :ok = UnitRegistry.register_skill_unit(cell, self())
    :ok = SpatialIndex.add_unit(:skill_unit, cell_id, x, y, map)
  end

  defp trap_immune?(caster_id),
    do: StatusStorage.get_status(:player, caster_id, :sc_sightblaster).state.trap_immunity

  defp screen_payload(caster) do
    %{
      map_name: caster.map_name,
      x: caster.x,
      y: caster.y,
      caster_type: :player,
      caster_id: caster.character_id,
      deferred_epoch: caster.deferred_epoch,
      skill_level: 1
    }
  end
end
