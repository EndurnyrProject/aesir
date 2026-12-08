defmodule Aesir.ZoneServer.Mmo.Skill.Performance.CombatPermissionsTest do
  # Field.start places its group through the shared skill-unit storage.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Field
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Field.Tick
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaAppleidun
  alias Aesir.ZoneServer.Mmo.Skills.Bard.BaPoembragi
  alias Aesir.ZoneServer.Mmo.Skills.Ensemble.BdLullaby
  alias Aesir.ZoneServer.Mmo.Skills.Ensemble.BdSiegfried
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  describe "renewal songs" do
    test "Lullaby skips an immune player" do
      map = unique_map()
      :ok = MapFlags.set_runtime(map, :pvp, true)
      caster = register_player(2_001, map, 100, 100)
      register_player(2_002, map, 101, 100)
      register_player(2_003, map, 99, 100)
      flag(2_003, [:immune])
      test_pid = self()

      stub(StatusInterpreter, :apply_status, fn type, id, :sc_sleep, _params ->
        send(test_pid, {:applied, type, id})
        :ok
      end)

      assert {:ok, _caster} =
               Snapshot.snapshot(caster, BdLullaby.definition(), 1, :sc_sleep, [], scope: :enemy)

      assert_received {:applied, :player, 2_002}
      refute_received {:applied, :player, 2_003}
    end

    test "a disable_pvp Bard's Poem of Bragi reaches no party member, itself included" do
      map = unique_map()
      caster = register_player(2_001, map, 100, 100, party_id: 10)
      register_player(2_002, map, 101, 100, party_id: 10)
      test_pid = self()

      stub(PartyManager, :get, fn 10 ->
        {:ok,
         %PartyState{
           party_id: 10,
           name: "Party",
           leader_char_id: 2_001,
           exp_share: false,
           item_pickup_share: false,
           members: %{2_001 => member(2_001, map), 2_002 => member(2_002, map)}
         }}
      end)

      stub(StatusInterpreter, :apply_status, fn :player, id, :sc_poembragi, _params ->
        send(test_pid, {:applied, id})
        :ok
      end)

      assert {:ok, _caster} =
               Snapshot.snapshot(caster, BaPoembragi.definition(), 1, :sc_poembragi, [], [])

      assert_received {:applied, 2_001}
      assert_received {:applied, 2_002}

      flag(2_001, [:pvp])

      assert {:ok, _caster} =
               Snapshot.snapshot(caster, BaPoembragi.definition(), 1, :sc_poembragi, [], [])

      refute_received {:applied, _id}
    end
  end

  describe "pre-renewal song units" do
    setup do
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 20, 20)})
      manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
      Process.put({Manager, :server}, manager)
      :ok
    end

    @tag game_mode: :pre_renewal
    test "Apple of Idun skips an immune bystander; Siegfried still reaches an immune party member" do
      map = "prontera"
      bard = register_performer(2_001, 10, 19)
      dancer = register_performer(2_005, 12, 20)
      register_player(2_002, map, 11, 10, party_id: 10)
      register_player(2_003, map, 9, 10)
      register_player(2_004, map, 10, 11)
      flag(2_002, [:immune])
      flag(2_003, [:immune])
      stub(StatusInterpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)

      assert {:ok, _bard} = BaAppleidun.cast(bard, :self, 1, BaAppleidun.definition())
      assert {:ok, _dancer} = BdSiegfried.cast(dancer, :self, 1, BdSiegfried.definition())
      assert [idun] = Storage.get_groups_by_caster(:player, 2_001)
      assert [siegfried] = Storage.get_groups_by_caster(:player, 2_005)
      idun_support = Field.field_support(idun)
      siegfried_support = Field.field_support(siegfried)

      assert idun_support.target?.({:player, 2_004})
      refute idun_support.target?.({:player, 2_003})
      assert Tick.target?(idun, :idun_heal, {:player, 2_004})
      refute Tick.target?(idun, :idun_heal, {:player, 2_003})
      assert siegfried_support.target?.({:player, 2_002})

      flag(2_001, [:pvp])
      flag(2_005, [:pvp])

      refute idun_support.target?.({:player, 2_004})
      refute Tick.target?(idun, :idun_heal, {:player, 2_004})
      refute siegfried_support.target?.({:player, 2_002})
    end
  end

  defp register_performer(id, x, class) do
    performer = %{
      PlayerState.new(%Character{
        id: id,
        account_id: id,
        name: "Performer #{id}",
        last_map: "prontera",
        last_x: x,
        last_y: 10,
        sex: if(class == 20, do: "F", else: "M"),
        str: 1,
        agi: 1,
        vit: 1,
        int: 1,
        dex: 1,
        luk: 1,
        base_level: 50,
        job_level: 50,
        class: class
      })
      | party_id: 10
    }

    :ok = UnitRegistry.register_player(performer, self())
    :ok = SpatialIndex.add_unit(:player, id, x, 10, "prontera")
    performer
  end

  defp register_player(id, map, x, y, attrs \\ []) do
    player = build(:player_state, [character_id: id, map_name: map, x: x, y: y] ++ attrs)
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_unit(:player, id, x, y, map)
    player
  end

  defp member(id, map), do: Member.new(id, "Player#{id}", 100, true, map)

  defp flag(id, flags), do: UnitRegistry.put_combat_flags(id, self(), MapSet.new(flags))

  defp unique_map, do: "perm_#{System.unique_integer([:positive])}"
end
