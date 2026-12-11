defmodule Aesir.ZoneServer.Mmo.MobSkill.ExecutorTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Net.SkillCasting
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.GatType
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.ElementModifiers
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Catalog, as: SkillCatalog
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @map "prontera"

  # Every unit a test resolves stands next to the caster unless the test places it.
  setup do
    stub(SpatialIndex, :get_unit_position, fn _type, _id -> {:ok, {101, 100, @map}} end)
    :ok
  end

  defmodule CastOnly do
    @moduledoc false
    @behaviour Active

    alias Aesir.ZoneServer.Mmo.Skill.Origin

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(caster, target, level, definition) do
      send(self(), {:cast, caster.instance_id, target, level, definition.id})
      send(self(), {:skill_origin, Origin.current()})
      {:ok, caster}
    end
  end

  defmodule OriginAware do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(caster, _target, _level, _definition), do: {:ok, caster}

    @impl Active
    def cast_with_origin(caster, target, level, definition, origin) do
      send(self(), {:origin_cast, target, level, definition.id, origin})
      {:ok, caster}
    end
  end

  defmodule MobCastPreferred do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(_caster, _target, _level, _definition), do: {:error, :cast_should_not_run}

    @impl Active
    def mob_cast(caster, raw_target, level, definition, row) do
      send(
        self(),
        {:mob_cast, caster.instance_id, raw_target, level, definition.id, row.skill_id}
      )

      :ok
    end
  end

  defmodule ValidateAborts do
    @moduledoc false
    @behaviour Active

    @impl Active
    def validate(_caster, _target, _level, _definition), do: {:error, :not_allowed}

    @impl Active
    def cast(_caster, _target, _level, _definition), do: {:error, :cast_should_not_run}
  end

  defmodule FailsAfterStopping do
    @moduledoc false
    @behaviour Active

    alias Aesir.ZoneServer.Unit.Mob.MobState

    @impl Active
    def validate(_caster, _target, _level, _definition), do: :ok

    @impl Active
    def cast(caster, _target, _level, _definition),
      do: {:failed, MobState.stop_attack(caster), :invalid_destination}
  end

  defp mob(overrides \\ %{}) do
    {max_hp, overrides} = overrides |> Map.new() |> Map.pop(:max_hp, 500)

    build(
      :mob_state,
      Map.merge(
        %{
          instance_id: 5001,
          target_ref: {:player, 42},
          hp: 500,
          mob_data: build(:mob_definition, hp: max_hp, matk: 60)
        },
        overrides
      )
    )
  end

  defp row(overrides \\ %{}) do
    build(
      :mob_skill_row,
      Map.merge(
        %{
          skill: "UNRESOLVED_TEST_SKILL",
          skill_id: 999_999,
          level: 3,
          cast_time: 800,
          delay: 5_000
        },
        overrides
      )
    )
  end

  defp friend_state(instance_id, mob_id, hp, dead? \\ false) do
    build(:mob_state,
      instance_id: instance_id,
      mob_data: build(:mob_definition, id: mob_id),
      hp: hp,
      is_dead: dead?
    )
  end

  defp seed_rolls(expected) do
    seed =
      Enum.find(1..100_000, fn seed ->
        :rand.seed(:exsss, {seed, seed + 1, seed + 2})
        Enum.all?(expected, fn {upper, roll} -> :rand.uniform(upper) == roll end)
      end)

    :rand.seed(:exsss, {seed, seed + 1, seed + 2})
  end

  # MG_FIREBOLT (range 9): a real skill the random target searches by.
  defp random_row, do: row(%{target: :randomtarget, skill: "MG_FIREBOLT", skill_id: 19})

  defp living_player(id),
    do: PlayerStateFixture.build(%{character_id: id, map_name: @map, x: 101, y: 100, stats: %{}})

  defp player_state(id, action_state \\ :idle, hp \\ 100) do
    %PlayerState{
      character_id: id,
      action_state: action_state,
      stats: %{current_state: %{hp: hp}}
    }
  end

  defp homunculus_state(gid, hp) do
    build(:homunculus_state,
      id: gid,
      owner_character_id: 42,
      class_id: 6001,
      name: "Lif",
      world_gid: gid,
      lifecycle: if(hp > 0, do: :active, else: :dead),
      action_state: if(hp > 0, do: :idle, else: :dead),
      hp: hp
    )
  end

  defp stub_living_player_target(id \\ 42) do
    stub(UnitRegistry, :get_unit, fn
      :player, ^id -> {:ok, {PlayerState, player_state(id), self()}}
      :mob, _id -> {:error, :not_found}
    end)
  end

  defp stub_living_master(id) do
    stub(UnitRegistry, :get_unit, fn
      :player, 42 -> {:ok, {PlayerState, player_state(42), self()}}
      :mob, ^id -> {:ok, {MobState, friend_state(id, 1002, 100), self()}}
    end)
  end

  # A ground skill row whose `aroundN` free-cell pick keeps the anchor's cell.
  defp anchored_ground_row(overrides) do
    stub_skill(9020, :fake_ground_skill, CastOnly, %{target_type: :ground})
    stub(Cell, :random_traversable_near, fn _map, center, _range, _accept -> center end)
    row(Map.merge(%{skill_id: 9020}, overrides))
  end

  defp stub_skill(skill_id, name, module, definition_overrides \\ %{}) do
    defn =
      build(
        :skill_definition,
        Map.merge(%{id: skill_id, name: name, max_level: 5}, definition_overrides)
      )

    stub(SkillCatalog, :by_id, fn ^skill_id -> {:ok, defn} end)
    stub(SkillCatalog, :active_module_for, fn ^name -> {:ok, module} end)
  end

  describe "resolve_target/2" do
    test ":target resolves to the current target player" do
      stub_living_player_target()

      assert Executor.resolve_target(mob(), row(%{target: :target})) ==
               {:ok, {:unit, :player, 42}}
    end

    test ":target with no target errors" do
      assert Executor.resolve_target(mob(%{target_ref: nil}), row(%{target: :target})) ==
               {:error, :no_target}
    end

    test ":target rejects a stale current target" do
      stub(UnitRegistry, :get_unit, fn :player, 42 -> {:error, :not_found} end)

      assert Executor.resolve_target(mob(), row(%{target: :target})) == {:error, :no_target}
    end

    test "a unit target on another map, or detached from every map by a warp, is refused" do
      stub_living_master(7_001)
      pinned = mob(%{casting: %{row: row(%{target: :target}), unit_target: {:unit, :player, 42}}})

      for placement <- [{:ok, {101, 100, "geffen"}}, {:error, :not_found}] do
        stub(SpatialIndex, :get_unit_position, fn _type, _id -> placement end)

        assert Executor.resolve_target(mob(), row(%{target: :target})) == {:error, :no_target}
        assert Executor.resolve_target(pinned, row(%{target: :target})) == {:error, :no_target}

        assert Executor.resolve_target(mob(%{master_id: 7_001}), row(%{target: :master})) ==
                 {:error, :no_target}
      end
    end

    test ":around5 refuses a target standing on another map" do
      row = anchored_ground_row(%{target: :around5})
      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {110, 111, "geffen"}} end)
      stub_living_player_target()

      assert Executor.resolve_target(mob(), row) == {:error, :no_target}
    end

    test ":self resolves to the caster" do
      assert Executor.resolve_target(mob(), row(%{target: :self})) == {:ok, {:unit, :mob, 5001}}
    end

    test ":master resolves to the master mob" do
      stub(UnitRegistry, :get_unit, fn :mob, 7_001 ->
        {:ok, {MobState, friend_state(7_001, 1002, 100), self()}}
      end)

      assert Executor.resolve_target(mob(%{master_id: 7001}), row(%{target: :master})) ==
               {:ok, {:unit, :mob, 7001}}
    end

    test "a master row without a master anchors on the caster" do
      assert Executor.resolve_target(mob(), row(%{target: :master})) == {:ok, {:unit, :mob, 5001}}
    end

    test "a master row whose master is gone falls back to the caster" do
      stub(UnitRegistry, :get_unit, fn :mob, 7_001 ->
        {:ok, {MobState, friend_state(7_001, 1002, 0, true), self()}}
      end)

      assert Executor.resolve_target(mob(%{master_id: 7_001}), row(%{target: :master})) ==
               {:ok, {:unit, :mob, 5001}}
    end

    test ":friend outside a friend-HP condition resolves to the caster" do
      reject(&SpatialIndex.units_in_area/5)

      assert Executor.resolve_target(mob(), row(%{target: :friend})) ==
               {:ok, {:unit, :mob, 5001}}
    end

    test ":friend under friendhpltmaxrate is the first non-enemy mob in block order at or below the rate" do
      stub(SpatialIndex, :units_in_area, fn @map, 92, 92, 108, 108 ->
        [{:player, 42}, {:mob, 5001}, {:mob, 6001}, {:mob, 6002}, {:mob, 6003}, {:mob, 6004}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 5001 ->
          {:ok, {MobState, mob(%{hp: 1}), self()}}

        :mob, 6001 ->
          {:ok, {MobState, mob(%{instance_id: 6001, hp: 400}), self()}}

        :mob, 6002 ->
          {:ok, {MobState, mob(%{instance_id: 6002, hp: 0, is_dead: true}), self()}}

        :mob, 6003 ->
          {:ok, {MobState, mob(%{instance_id: 6003, mob_id: 9999, hp: 250}), self()}}

        :mob, 6004 ->
          {:ok, {MobState, mob(%{instance_id: 6004, hp: 5}), self()}}
      end)

      friend_row = row(%{target: :friend, condition: %{type: :friendhpltmaxrate, value: 50}})
      assert Executor.resolve_target(mob(%{}), friend_row) == {:ok, {:unit, :mob, 6003}}
    end

    test ":friend under friendstatuson is the last non-enemy living mob in block order with the status" do
      stub(SpatialIndex, :units_in_area, fn @map, 92, 92, 108, 108 ->
        [{:player, 42}, {:mob, 5001}, {:mob, 6001}, {:mob, 6002}, {:mob, 6003}, {:mob, 6004}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 5001 -> {:ok, {MobState, mob(%{}), self()}}
        :mob, 6001 -> {:ok, {MobState, mob(%{instance_id: 6001}), self()}}
        :mob, 6002 -> {:ok, {MobState, mob(%{instance_id: 6002}), self()}}
        :mob, 6003 -> {:ok, {MobState, mob(%{instance_id: 6003}), self()}}
        :mob, 6004 -> {:ok, {MobState, mob(%{instance_id: 6004}), self()}}
      end)

      for id <- [6001, 6002] do
        :ok = UnitRegistry.register_unit(:mob, id, MobState, mob(%{instance_id: id}), self())
        :ok = StatusStorage.apply_status(:mob, id, :sc_blind)
      end

      on_exit(fn -> Enum.each([6001, 6002], &StatusStorage.clear_unit_statuses(:mob, &1)) end)

      on = row(%{target: :friend, condition: %{type: :friendstatuson, value: :anybad}})
      off = row(%{target: :friend, condition: %{type: :friendstatusoff, value: :anybad}})

      assert Executor.resolve_target(mob(%{}), on) == {:ok, {:unit, :mob, 6002}}
      assert Executor.resolve_target(mob(%{}), off) == {:ok, {:unit, :mob, 6004}}
      assert Executor.status_friend(mob(%{}), true, :hiding) == nil
    end

    test ":friend under friendhpltmaxrate lets a summon pick a dead player at 0%" do
      :ok = setup_ets_tables(%{})

      stub(SpatialIndex, :units_in_area, fn @map, 92, 92, 108, 108 ->
        [{:mob, 6001}, {:player, 77}, {:player, 78}]
      end)

      dead =
        PlayerStateFixture.build(%{
          character_id: 77,
          map_name: @map,
          x: 101,
          y: 100,
          action_state: :dead,
          stats: %{current_state: %{hp: 0}}
        })

      owner =
        PlayerStateFixture.build(%{character_id: 78, map_name: @map, x: 102, y: 100, stats: %{}})

      :ok = UnitRegistry.register_player(owner, self())

      stub(UnitRegistry, :get_unit, fn
        :player, 77 -> {:ok, {PlayerState, dead, self()}}
        :player, 78 -> {:ok, {PlayerState, owner, self()}}
      end)

      summon = mob(%{owner_player_id: owner.character_id})
      friend_row = row(%{target: :friend, condition: %{type: :friendhpltmaxrate, value: 50}})
      assert Executor.resolve_target(summon, friend_row) == {:ok, {:unit, :player, 77}}
    end

    test ":friend under friendhpinrate takes the rate band and truncates the rate as a double" do
      stub(SpatialIndex, :units_in_area, fn @map, 92, 92, 108, 108 ->
        [{:mob, 6001}, {:mob, 6002}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 6001 ->
          {:ok, {MobState, mob(%{instance_id: 6001, hp: 30, max_hp: 100}), self()}}

        :mob, 6002 ->
          {:ok, {MobState, mob(%{instance_id: 6002, hp: 29, max_hp: 100}), self()}}
      end)

      band = fn low, high ->
        row(%{
          target: :friend,
          condition: %{type: :friendhpinrate, value: low, val1: high}
        })
      end

      assert Executor.resolve_target(mob(%{}), band.(28, 28)) == {:ok, {:unit, :mob, 6002}}
      assert Executor.resolve_target(mob(%{}), band.(30, 40)) == {:ok, {:unit, :mob, 6001}}
      assert Executor.resolve_target(mob(%{}), band.(41, 90)) == {:ok, {:unit, :mob, 5001}}
    end

    test ":randomtarget rolls over living enemies in block order, at most the first 30" do
      ids = Enum.to_list(1..31)

      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 ->
        [{:mob, 5001}, {:mob, 6001} | Enum.map(ids, &{:player, &1})]
      end)

      stub(UnitRegistry, :get_unit, fn
        :player, id -> {:ok, {PlayerState, living_player(id), self()}}
        :mob, 6001 -> {:ok, {MobState, mob(%{instance_id: 6001}), self()}}
      end)

      seed_rolls([{30, 30}])

      assert Executor.resolve_target(mob(%{}), random_row()) == {:ok, {:unit, :player, 30}}

      seed_rolls([{30, 1}])

      assert Executor.resolve_target(mob(%{}), random_row()) == {:ok, {:unit, :player, 1}}
    end

    test ":randomtarget searches the skill's own cast range, not the mob's" do
      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 -> [{:player, 7}] end)

      stub(UnitRegistry, :get_unit, fn :player, 7 ->
        {:ok, {PlayerState, living_player(7), self()}}
      end)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:ok, {:unit, :player, 7}}
      assert Executor.skill_cast_range(random_row()) == {:ok, 9}

      assert Executor.resolve_target(mob(%{}), row(%{target: :randomtarget})) ==
               {:error, :unknown_skill}
    end

    test ":randomtarget skips a concealed player and a non-enemy" do
      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 ->
        [{:player, 7}, {:mob, 6001}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :player, 7 -> {:ok, {PlayerState, living_player(7), self()}}
        :mob, 6001 -> {:ok, {MobState, mob(%{instance_id: 6001}), self()}}
      end)

      :ok = StatusStorage.apply_status(:player, 7, :sc_hiding)
      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, 7) end)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:error, :no_target}

      :ok = StatusStorage.remove_status(:player, 7, :sc_hiding)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:ok, {:unit, :player, 7}}
    end

    test ":randomtarget selects a living Homunculus when it is the only candidate" do
      gid = 1_500_007

      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 -> [{:homunculus, gid}] end)

      stub(UnitRegistry, :get_unit, fn :homunculus, ^gid ->
        {:ok, {HomunculusState, homunculus_state(gid, 100), self()}}
      end)

      assert Executor.resolve_target(mob(%{}), random_row()) ==
               {:ok, {:unit, :homunculus, gid}}
    end

    test ":randomtarget excludes dead and stale Homunculi" do
      dead_gid = 1_500_008
      stale_gid = 1_500_009

      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 ->
        [{:homunculus, dead_gid}, {:homunculus, stale_gid}]
      end)

      stub(UnitRegistry, :get_unit, fn
        :homunculus, ^dead_gid ->
          {:ok, {HomunculusState, homunculus_state(dead_gid, 0), self()}}

        :homunculus, ^stale_gid ->
          {:error, :not_found}
      end)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:error, :no_target}
    end

    test ":randomtarget excludes an indexed corpse in skill range" do
      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 -> [{:player, 7}] end)

      stub(UnitRegistry, :get_unit, fn :player, 7 ->
        {:ok, {PlayerState, %{living_player(7) | action_state: :dead}, self()}}
      end)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:error, :no_target}
    end

    test ":randomtarget errors when no player is in range" do
      stub(SpatialIndex, :units_in_area, fn @map, 91, 91, 109, 109 -> [] end)

      assert Executor.resolve_target(mob(%{}), random_row()) == {:error, :no_target}
    end

    test ":around resolves to a ground cell at the caster" do
      assert Executor.resolve_target(mob(), anchored_ground_row(%{target: :around})) ==
               {:ok, {:ground, 100, 100, :around}}
    end

    test ":around2 resolves to a ground cell at the caster" do
      assert Executor.resolve_target(mob(), anchored_ground_row(%{target: :around2})) ==
               {:ok, {:ground, 100, 100, :around2}}
    end

    test ":around5 resolves to a ground cell at the target" do
      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {110, 111, @map}} end)

      stub(UnitRegistry, :get_unit, fn :player, 42 ->
        {:ok, {PlayerState, player_state(42), self()}}
      end)

      assert Executor.resolve_target(mob(), anchored_ground_row(%{target: :around5})) ==
               {:ok, {:ground, 110, 111, :around5}}
    end

    test ":around5 errors when the target position is gone" do
      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:error, :not_found} end)

      assert Executor.resolve_target(mob(), anchored_ground_row(%{target: :around5})) ==
               {:error, :no_target}
    end

    test ":around5 with no target errors" do
      assert Executor.resolve_target(
               mob(%{target_ref: nil}),
               anchored_ground_row(%{target: :around5})
             ) ==
               {:error, :no_target}
    end
  end

  describe "summon friend search" do
    setup :setup_ets_tables

    test "on PvP ground a summon's friend search skips a player who is its owner's enemy and finds its owner" do
      :ok = MapFlags.set_runtime(@map, :pvp, true)
      owner = build(:player_state, x: 101, y: 100, stats: %{current_state: %{hp: 40}})
      enemy = build(:player_state, x: 102, y: 100, stats: %{current_state: %{hp: 30}})

      for player <- [owner, enemy] do
        :ok = UnitRegistry.register_player(player, self())
        :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, @map)
      end

      summon = mob(%{owner_player_id: owner.character_id, summon_kind: :flora})

      assert Executor.hp_rate_friend(summon, 0, 50) == {:player, owner.character_id}
    end

    test "off versus ground a summon's friend search finds a hurt stranger" do
      owner = build(:player_state)
      stranger = build(:player_state, x: 101, y: 100, stats: %{current_state: %{hp: 30}})
      :ok = UnitRegistry.register_player(owner, self())
      :ok = UnitRegistry.register_player(stranger, self())
      :ok = SpatialIndex.add_player(stranger.character_id, stranger.x, stranger.y, @map)

      summon = mob(%{owner_player_id: owner.character_id, summon_kind: :flora})

      assert Executor.hp_rate_friend(summon, 0, 50) == {:player, stranger.character_id}
    end
  end

  describe "cast_target/2" do
    setup do
      stub_living_player_target()
      stub(LineOfSight, :clear?, fn @map, {100, 100}, _cell -> true end)
      :ok
    end

    defp place_target(x, y),
      do: stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {x, y, @map}} end)

    test "a target beyond the skill's range refuses the cast start; one at its edge starts it" do
      stub_skill(9030, :fake_bolt, CastOnly, %{range: 9})
      row = row(%{skill_id: 9030, target: :target})

      place_target(110, 100)
      assert Executor.cast_target(mob(), row) == {:error, :out_of_range}

      place_target(109, 91)
      assert Executor.cast_target(mob(), row) == {:ok, {:unit, :player, 42}}
    end

    test "a monster's skill without a range reaches 9 cells" do
      stub_skill(9031, :fake_self_skill, CastOnly, %{range: 0})
      row = row(%{skill_id: 9031, target: :target})

      place_target(109, 100)
      assert Executor.cast_target(mob(), row) == {:ok, {:unit, :player, 42}}

      place_target(110, 100)
      assert Executor.cast_target(mob(), row) == {:error, :out_of_range}
    end

    test "a target behind a wall refuses the cast start unless it stands within one cell" do
      stub_skill(9032, :fake_bolt, CastOnly, %{range: 9})
      stub(LineOfSight, :clear?, fn @map, {100, 100}, _cell -> false end)
      row = row(%{skill_id: 9032, target: :target})

      place_target(102, 100)
      assert Executor.cast_target(mob(), row) == {:error, :out_of_range}

      place_target(101, 101)
      assert Executor.cast_target(mob(), row) == {:ok, {:unit, :player, 42}}
    end

    test "a skill that cannot target its caster refuses a self row" do
      stub_skill(9033, :fake_buff, CastOnly, %{no_target_self: true})

      assert Executor.cast_target(mob(), row(%{skill_id: 9033, target: :self})) ==
               {:error, :no_target_self}
    end

    test "an around row of a targeted skill aims at the caster" do
      stub_skill(9034, :fake_bolt, CastOnly, %{range: 9})

      for area <- [:around, :around2, :around5, :around8] do
        assert Executor.cast_target(mob(), row(%{skill_id: 9034, target: area})) ==
                 {:ok, {:unit, :mob, 5001}}
      end
    end

    test "a monster that cannot attack aims a target row at its last attacker" do
      stub_skill(9035, :fake_bolt, CastOnly, %{range: 9})
      row = row(%{skill_id: 9035, target: :target})

      monster = fn modes ->
        mob(%{
          target_ref: nil,
          attacked_ref: {:player, 42},
          mob_data: build(:mob_definition, hp: 500, modes: modes)
        })
      end

      assert Executor.cast_target(monster.([]), row) == {:ok, {:unit, :player, 42}}
      assert Executor.cast_target(monster.([:can_attack]), row) == {:error, :no_target}
    end

    test "a ground row pins its anchor's cell; an around row picks a free cell around it" do
      stub_skill(9036, :fake_ground_skill, CastOnly, %{target_type: :ground, range: 9})
      place_target(104, 100)

      assert Executor.cast_target(mob(), row(%{skill_id: 9036, target: :target})) ==
               {:ok, {:ground, 104, 100, :target}}

      test_pid = self()

      stub(Cell, :random_traversable_near, fn @map, {104, 100}, 3, accept? ->
        send(test_pid, {:caster_cell_reachable, accept?.({100, 100})})
        {106, 102}
      end)

      assert Executor.cast_target(mob(), row(%{skill_id: 9036, target: :around7})) ==
               {:ok, {:ground, 106, 102, :around7}}

      assert_received {:caster_cell_reachable, true}
    end

    test "a ground row whose chosen cell lies out of range refuses the cast start" do
      stub_skill(9037, :fake_ground_skill, CastOnly, %{target_type: :ground, range: 3})
      stub(Cell, :random_traversable_near, fn @map, {100, 100}, 4, _accept? -> {104, 100} end)

      assert Executor.cast_target(mob(), row(%{skill_id: 9037, target: :around})) ==
               {:error, :out_of_range}
    end
  end

  describe "aroundN free-cell reach" do
    setup :setup_ets_tables

    test "the free cell must be reachable from the caster by a straight walk" do
      map =
        Enum.reduce(5..15, MapData.new("around_reach", 30, 30), fn y, map ->
          MapData.set_cell(map, 12, y, GatType.wall())
        end)

      :ets.insert(EtsTable.table_for(:map_cache), {"around_reach", map})
      stub_skill(9038, :fake_ground_skill, CastOnly, %{target_type: :ground, range: 9})
      test_pid = self()

      stub(Cell, :random_traversable_near, fn "around_reach", {10, 10}, 4, accept? ->
        send(test_pid, {:reach, accept?.({11, 10}), accept?.({14, 10})})
        {11, 10}
      end)

      caster = mob(%{map_name: "around_reach", x: 10, y: 10})
      assert {:ok, _cell} = Executor.cast_target(caster, row(%{skill_id: 9038, target: :around}))
      assert_received {:reach, true, false}
    end
  end

  describe "count_targeting/1 and count_nearby_mobs/1" do
    setup :setup_ets_tables

    test "counts players, monsters and homunculi with an attack order on the unit" do
      UnitRegistry.register_unit(
        :mob,
        5001,
        MobState,
        mob(%{instance_id: 5001, attack_target: nil})
      )

      attacking = %{
        living_player(1)
        | combat_target_id: 5001,
          action_state: :attacking,
          continuous_attack_timer: make_ref()
      }

      UnitRegistry.register_unit(:player, 1, PlayerState, attacking)
      UnitRegistry.register_unit(:player, 2, PlayerState, living_player(2))

      UnitRegistry.register_unit(
        :mob,
        6001,
        MobState,
        mob(%{instance_id: 6001, attack_target: {:mob, 5001}})
      )

      UnitRegistry.register_unit(
        :mob,
        6002,
        MobState,
        mob(%{instance_id: 6002, attack_target: {:player, 1}})
      )

      homunculus = %{
        homunculus_state(1_500_007, 100)
        | target: {:mob, 5001},
          action_state: :attacking
      }

      UnitRegistry.register_unit(:homunculus, 1_500_007, HomunculusState, homunculus)

      assert Executor.count_targeting({:mob, 5001}) == 3
      assert Executor.count_targeting({:mob, 7}) == 0
    end

    test "chasing or idle intent without an active attack order does not count" do
      UnitRegistry.register_unit(
        :mob,
        5001,
        MobState,
        mob(%{instance_id: 5001, attack_target: nil})
      )

      chasing = %{
        living_player(1)
        | combat_target_id: 5001,
          action_state: :combat_moving,
          continuous_attack_timer: make_ref()
      }

      UnitRegistry.register_unit(:player, 1, PlayerState, chasing)

      UnitRegistry.register_unit(:player, 2, PlayerState, %{
        living_player(2)
        | combat_target_id: 5001
      })

      UnitRegistry.register_unit(
        :mob,
        6001,
        MobState,
        mob(%{instance_id: 6001, target_ref: {:mob, 5001}, attack_target: nil})
      )

      for {gid, action} <- [{1_500_007, :moving}, {1_500_008, :idle}] do
        homunculus = %{homunculus_state(gid, 100) | target: {:mob, 5001}, action_state: action}
        UnitRegistry.register_unit(:homunculus, gid, HomunculusState, homunculus)
      end

      assert Executor.count_targeting({:mob, 5001}) == 0
    end

    test "counts the monsters within 14 cells, the mob included" do
      stub(SpatialIndex, :get_units_in_area, fn :mob, @map, 86, 86, 114, 114 -> [5001, 6001] end)

      assert Executor.count_nearby_mobs(mob(%{})) == 2
    end
  end

  describe "target concealment" do
    setup :setup_ets_tables

    setup do
      stub_living_player_target()
      stub_skill(9001, :fake_skill, CastOnly)
      :ok
    end

    test "a cloaked target rejects the cast begin, not the cast end" do
      :ok = StatusStorage.apply_status(:player, 42, :sc_cloaking)
      row = row(%{skill_id: 9001})

      assert Executor.check_target(mob(), row, :cast_begin) == {:error, :target_concealed}
      assert Executor.check_target(mob(), row, :cast_end) == :ok
    end

    test "an invincible player aborts a finished attack cast, never its begin" do
      stub_skill(9001, :fake_skill, CastOnly, %{target_type: :target_enemy})
      invincible = %{player_state(42) | invincible_timer: make_ref()}

      stub(UnitRegistry, :get_unit, fn
        :player, 42 -> {:ok, {PlayerState, invincible, self()}}
        :mob, _id -> {:error, :not_found}
      end)

      stub(UnitRegistry, :get_player_pid, fn 42 -> {:ok, self()} end)
      row = row(%{skill_id: 9001})

      assert Executor.check_target(mob(), row, :cast_begin) == :ok
      assert Executor.execute(mob(), row, :cast_end) == {:error, :target_invincible}
      refute_received {:cast, _, _, _, _}
    end

    test "a hidden target aborts the finished cast without casting, unless the mob detects it" do
      :ok = StatusStorage.apply_status(:player, 42, :sc_hiding)
      row = row(%{skill_id: 9001})

      assert Executor.execute(mob(), row, :cast_end) == {:error, :target_concealed}
      refute_received {:cast, _, _, _, _}

      detector = mob(mob_data: build(:mob_definition, hp: 500, matk: 60, modes: [:detector]))
      assert Executor.execute(detector, row, :cast_end) == :ok
      assert_received {:cast, 5001, {:unit, 42}, 3, 9001}
    end
  end

  describe "ground unit placement" do
    test "a monster's ground cast on a cell its skill already holds is refused without casting" do
      stub_skill(117, :ht_anklesnare, CastOnly, %{target_type: :ground, no_reiteration: true})
      stub(Cell, :random_traversable_near, fn _map, center, _range, _accept -> center end)

      stub(Storage, :get_visible_groups_in_range, fn @map, 100, 100, 0 ->
        [%Group{group_id: 1, skill_id: 117, skill_name: :ht_anklesnare}]
      end)

      assert {:error, :unit_placement_refused} =
               Executor.execute(mob(), row(%{skill_id: 117, target: :around}))

      refute_received {:cast, _, _, _, _}
    end
  end

  describe "execute/2 dispatch" do
    test "dispatches MG_FIREBOLT (a real skill) through the real skill module's cast" do
      caster = mob()
      stub_living_player_target()

      expect(Combat, :execute_magic_attack, fn passed_caster, 42, opts ->
        assert passed_caster.instance_id == caster.instance_id
        assert opts[:skill_id] == 19
        assert opts[:skill_level] == 3
        assert opts[:hit_divisions] == 3
        assert opts[:element] == :fire
        {:ok, {:player, 42}}
      end)

      assert Executor.execute(caster, row(%{skill_id: 19, target: :target})) == :ok
    end

    @tag game_mode: :renewal
    test "dispatches BA_DISSONANCE self rows to the real skill, which does nothing for a monster" do
      reject(&Combat.execute_magic_splash/4)

      dissonance_row =
        row(%{skill: "BA_DISSONANCE", skill_id: 317, level: 5, target: :self})

      assert Executor.execute(mob(), dissonance_row) == :ok
    end

    @tag game_mode: :renewal
    test "dispatches imported BA_MUSICALSTRIKE rows through its real mob attack path" do
      caster = mob()
      stub_living_player_target()

      expect(Combat, :execute_skill_attack, fn passed_caster, 42, opts ->
        assert passed_caster.instance_id == caster.instance_id
        assert opts[:skill_id] == 316
        assert opts[:skill_level] == 5
        assert opts[:skill_ratio] == 310
        assert opts[:hit_divisions] == 2
        :ok
      end)

      musical_strike_row =
        row(%{skill: "BA_MUSICALSTRIKE", skill_id: 316, level: 5, target: :target})

      assert Executor.execute(caster, musical_strike_row) == :ok
    end

    @tag game_mode: :pre_renewal
    test "dispatches imported BA_MUSICALSTRIKE rows with the classic ratio and single hit" do
      caster = mob()
      stub_living_player_target()

      expect(Combat, :execute_skill_attack, fn _passed_caster, 42, opts ->
        assert opts[:skill_ratio] == 260
        assert opts[:hit_divisions] == 1
        :ok
      end)

      musical_strike_row =
        row(%{skill: "BA_MUSICALSTRIKE", skill_id: 316, level: 5, target: :target})

      assert Executor.execute(caster, musical_strike_row) == :ok
    end

    test "dispatches imported BA_FROSTJOKER self rows through its deferred mob path" do
      frost_joker_row =
        row(%{skill: "BA_FROSTJOKER", skill_id: 318, level: 3, target: :self})

      assert Executor.execute(mob(), frost_joker_row) == :ok
      refute_received {:skill, {:deferred, _, _}}
    end

    test "an imported Frost Diver row preserves a typed Homunculus status target and mob source" do
      gid = 1_500_010
      caster = mob(%{target_ref: {:homunculus, gid}})

      stub(UnitRegistry, :get_unit, fn
        :homunculus, ^gid -> {:ok, {HomunculusState, homunculus_state(gid, 100), self()}}
        :mob, 5001 -> {:error, :not_found}
      end)

      expect(Combat, :execute_magic_attack, fn ^caster, {:homunculus, ^gid}, opts ->
        assert opts[:skill_id] == 15
        assert opts[:skill_level] == 40

        opts[:additional_effect].(
          %{unit_type: :mob, unit_id: caster.instance_id},
          {:homunculus, gid}
        )

        {:ok, {:homunculus, gid}}
      end)

      expect(StatusInterpreter, :apply_status, fn :homunculus, ^gid, :sc_freeze, opts ->
        assert opts[:caster_id] == caster.instance_id
        assert opts[:source_type] == :mob
        :ok
      end)

      imported_row = row(%{skill: "MG_FROSTDIVER", skill_id: 15, level: 40, target: :target})
      assert Executor.execute(caster, imported_row) == :ok
    end

    test "dispatches BA_PANGVOICE through its real mob status path" do
      stub(UnitRegistry, :get_player_pid, fn 42 -> {:ok, self()} end)

      stub(UnitRegistry, :get_unit, fn
        :mob, 42 -> {:error, :not_found}
        :mob, 5001 -> {:error, :not_found}
        :player, 42 -> {:ok, {PlayerState, player_state(42), self()}}
      end)

      # Renewal: confusion and bleeding at 100% for 10 s each; classic:
      # confusion alone at 70% for 30 s.
      {statuses, duration, rate} =
        if GameMode.mode() == :renewal,
          do: {[:sc_confusion, :sc_bleeding], 10_000, 100},
          else: {[:sc_confusion], 30_000, 70}

      expect(StatusInterpreter, :apply_status, length(statuses), fn :player, 42, status, opts ->
        assert opts == [
                 duration: duration,
                 success_rate: rate,
                 caster_id: 5001,
                 source_type: :mob
               ]

        send(self(), {:status_attempted, status})

        case status do
          :sc_confusion -> {:error, :resisted}
          :sc_bleeding -> :ok
        end
      end)

      pang_voice_row =
        row(%{skill: "BA_PANGVOICE", skill_id: 1010, level: 1, target: :target})

      assert Executor.execute(mob(), pang_voice_row) == :ok
      for status <- statuses, do: assert_received({:status_attempted, ^status})
    end

    test "direct cast/4 sees the mob skill origin" do
      stub_skill(9001, :fake_skill, CastOnly)
      stub_living_player_target()

      assert Executor.execute(mob(), row(%{skill_id: 9001, target: :target})) == :ok
      assert_received {:cast, 5001, {:unit, 42}, 3, 9001}

      assert_received {:skill_origin,
                       %{
                         skill: :fake_skill,
                         caster: {:mob, 5001},
                         invocation: :mob,
                         autocast_flag?: false
                       }}

      assert Origin.current() == nil
    end

    test "adapts a ground target from {:ground, x, y, area} to {:ground, x, y} for cast/4" do
      row = anchored_ground_row(%{target: :around})

      assert Executor.execute(mob(), row) == :ok
      assert_received {:cast, 5001, {:ground, 100, 100}, 3, 9020}
    end

    test "adapts a self target from {:unit, :mob, id} to {:unit, id}, never a bare :self" do
      stub_skill(9003, :fake_skill, CastOnly)

      assert Executor.execute(mob(), row(%{skill_id: 9003, target: :self})) == :ok
      assert_received {:cast, 5001, {:unit, 5001}, 3, 9003}
    end

    test "a ground-definition skill centers its cell on a unit-shaped target row" do
      stub_skill(9007, :fake_skill, CastOnly, %{target_type: :ground})
      stub_living_player_target()
      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {200, 201, @map}} end)

      assert Executor.execute(mob(), row(%{skill_id: 9007, target: :target})) == :ok
      assert_received {:cast, 5001, {:ground, 200, 201}, 3, 9007}
    end

    test "a ground-definition skill with a self-target row centers on the caster's own cell" do
      stub_skill(9008, :fake_skill, CastOnly, %{target_type: :ground})
      reject(&SpatialIndex.get_unit_position/2)

      assert Executor.execute(mob(), row(%{skill_id: 9008, target: :self})) == :ok
      assert_received {:cast, 5001, {:ground, 100, 100}, 3, 9008}
    end

    test "a ground-definition skill aborts with :no_target when the unit's cell cannot be resolved" do
      stub_skill(9009, :fake_skill, CastOnly, %{target_type: :ground})
      stub_living_player_target()
      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:error, :not_found} end)

      assert Executor.execute(mob(), row(%{skill_id: 9009, target: :target})) ==
               {:error, :no_target}

      refute_received {:cast, _, _, _, _}
    end

    test "a damage skill whose cast line is blocked aborts without casting" do
      stub_skill(9011, :fake_skill, CastOnly, %{target_type: :target_enemy, damage_type: nil})
      stub_living_player_target()

      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {110, 100, @map}} end)
      stub(Cell, :blocks_projectiles?, fn @map, x, y -> {x, y} == {105, 100} end)

      assert Executor.execute(mob(), row(%{skill_id: 9011, target: :target})) ==
               {:error, :projectile_blocked}

      refute_received {:cast, _, _, _, _}
    end

    test "a damage skill whose cast line is clear runs" do
      stub_skill(9012, :fake_skill, CastOnly, %{target_type: :target_enemy, damage_type: nil})
      stub_living_player_target()

      stub(SpatialIndex, :get_unit_position, fn :player, 42 -> {:ok, {110, 100, @map}} end)
      stub(Cell, :blocks_projectiles?, fn _map, _x, _y -> false end)

      assert Executor.execute(mob(), row(%{skill_id: 9012, target: :target})) == :ok
      assert_received {:cast, 5001, {:unit, 42}, 3, 9012}
    end

    test "dispatches mob origin when the skill supports origin-aware casting" do
      stub_skill(9010, :fake_skill, OriginAware, %{target_type: :ground})

      assert Executor.execute(mob(), row(%{skill_id: 9010, target: :self})) == :ok
      assert_received {:origin_cast, {:ground, 100, 100}, 3, 9010, :mob}
    end

    test "prefers mob_cast/5 over cast/4 when the module exports it, with the raw target and full row" do
      stub_skill(9004, :fake_skill, MobCastPreferred)
      stub_living_player_target()

      assert Executor.execute(mob(), row(%{skill_id: 9004, target: :target})) == :ok
      assert_received {:mob_cast, 5001, {:unit, :player, 42}, 3, 9004, 9004}
    end

    test "aborts cleanly on a failed validate/4, never running cast/4 or mob_cast/5" do
      stub_skill(9005, :fake_skill, ValidateAborts)

      assert Executor.execute(mob(), row(%{skill_id: 9005, target: :self})) ==
               {:error, :not_allowed}
    end

    test "a failed cast keeps the state it left its caster in" do
      stub_skill(9013, :fake_skill, FailsAfterStopping)
      caster = mob(%{attack_target: {:player, 42}, attack_timer_at: 1_000})

      assert {:ok, %MobState{attack_target: nil, attack_timer_at: nil}} =
               Executor.execute(caster, row(%{skill_id: 9013, target: :self}))
    end

    test "is a no-op when the skill id is not in the catalog" do
      assert Executor.execute(mob(), row(%{skill_id: 999_999, target: :self})) == :ok
    end

    test "is a no-op when the skill has no active module" do
      stub(SkillCatalog, :by_id, fn 9006 ->
        {:ok, build(:skill_definition, id: 9006, name: :no_active)}
      end)

      stub(SkillCatalog, :active_module_for, fn :no_active -> :error end)

      assert Executor.execute(mob(), row(%{skill_id: 9006, target: :self})) == :ok
    end

    test "propagates a target resolution error without dispatching" do
      reject(&Combat.execute_magic_attack/3)

      assert Executor.execute(mob(%{target_ref: nil}), row()) == {:error, :no_target}
    end

    test "fires the mob emote on a successfully-resolved cast when the row has one" do
      caster = mob()
      stub_living_player_target()

      expect(Emote, :show, fn {:mob, instance_id}, 3 ->
        assert instance_id == caster.instance_id
        :ok
      end)

      assert Executor.execute(caster, row(%{emotion: 3})) == :ok
    end

    test "does not fire an emote when the row has none" do
      stub_living_player_target()
      reject(&Emote.show/2)

      assert Executor.execute(mob(), row(%{emotion: nil})) == :ok
    end

    test "fires the emote at cast end even when the target is gone" do
      expect(Emote, :show, fn {:mob, _instance_id}, 3 -> :ok end)
      reject(&Combat.execute_magic_attack/3)

      assert Executor.execute(mob(%{target_ref: nil}), row(%{emotion: 3}), :cast_end) ==
               {:error, :no_target}
    end
  end

  describe "broadcast_casting/2" do
    test "broadcasts a SkillCasting packet with property from the skill's element" do
      test_pid = self()

      expect(Broadcast, :to_in_range, fn @map, 100, 100, range, packet ->
        assert range == Config.view_range()
        send(test_pid, {:packet, packet})
        :ok
      end)

      assert Executor.broadcast_casting(mob(), row(%{skill_id: 19})) == :ok

      fire = ElementModifiers.id(:fire)

      assert_received {:packet,
                       %SkillCasting{
                         src_id: 5001,
                         target_id: 42,
                         skill_id: 19,
                         property: ^fire,
                         cast_time: 800
                       }}
    end

    test "uses property 0 and target 0 for a skill unresolvable in the skill catalog and no target" do
      test_pid = self()

      expect(Broadcast, :to_in_range, fn @map, 100, 100, _range, packet ->
        send(test_pid, {:packet, packet})
        :ok
      end)

      caster = mob(%{target_ref: nil})

      assert Executor.broadcast_casting(caster, row()) == :ok

      assert_received {:packet, %SkillCasting{target_id: 0, property: 0}}
    end
  end
end
