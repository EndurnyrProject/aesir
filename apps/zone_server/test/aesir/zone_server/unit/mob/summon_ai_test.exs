defmodule Aesir.ZoneServer.Unit.Mob.SummonAITest do
  @moduledoc """
  Verifies how a player's summon picks, keeps and changes its target in the
  hard AI think: it counts monsters but never its owner's side, it does not
  see a concealed monster, and it drops a monster target that died or left
  its map, while an ordinary monster never counts a summon.
  """

  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Concealment
  alias Aesir.ZoneServer.Unit.Mob.AIStateMachine
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 200, 200)})
    stub(Combat, :execute_mob_attack, fn _state, _target -> :ok end)
    :ok
  end

  test "a Flora beside its owner, a stranger and a monster picks the monster" do
    owner = player(101, 100)
    _stranger = player(102, 100)
    monster = monster(9_001, 104, 100)

    assert think(flora(owner)).target_ref == {:mob, monster.instance_id}
  end

  test "an aggressive ordinary monster never picks a Flora" do
    owner = player(150, 150)
    register_mob(flora(owner, instance_id: 9_002, x: 101))

    assert think(monster_state(9_003, 100, 100)).target_ref == nil
  end

  test "an ordinary monster hit by a Flora does not take it as its target" do
    flora = register_mob(flora(player(150, 150), instance_id: 9_012, x: 101))
    hit = %{monster_state(9_013, 100, 100) | attacked_ref: {:mob, flora.instance_id}}

    assert think(hit).target_ref == nil
  end

  test "off versus ground a Flora does not retaliate against a player who hit it" do
    owner = player(150, 150)
    stranger = player(101, 100)

    flora = %{flora(owner, modes: [:can_attack]) | attacked_ref: {:player, stranger.character_id}}

    assert think(flora).target_ref == nil
  end

  test "on PvP ground a Flora picks a stranger but not its owner's party member" do
    :ok = MapFlags.set_runtime("prontera", :pvp, true)
    owner = player(101, 100, party_id: 7)
    _party_member = player(102, 100, party_id: 7)
    stranger = player(104, 100)

    assert think(flora(owner)).target_ref == {:player, stranger.character_id}
  end

  test "a Flora does not pick a hidden monster" do
    owner = player(150, 150)
    monster(9_004, 101, 100)
    seen = monster(9_005, 104, 100)

    stub(StatusDisplay, :spawn_state, fn
      :mob, 9_004 -> %{body_state: 0, effect_state: Concealment.conceal_mask()}
      _type, _id -> %{body_state: 0, effect_state: 0}
    end)

    assert think(flora(owner)).target_ref == {:mob, seen.instance_id}
  end

  test "a stopped blind summon drops a chased monster two cells away" do
    owner = player(150, 150)
    chased = monster(9_012, 102, 100)

    summon =
      %{flora(owner, modes: [:can_attack]) | target_ref: {:mob, chased.instance_id}}
      |> MobState.set_state(:rush)

    assert think(summon).target_ref == {:mob, chased.instance_id}

    :ok = StatusStorage.apply_status(:mob, summon.instance_id, :sc_blind)
    assert think(summon).target_ref == nil
  end

  test "two owners' Floras never pick each other" do
    first = flora(player(150, 150), instance_id: 9_006)
    second = flora(player(150, 151), instance_id: 9_007, x: 101)
    register_mob(first)
    register_mob(second)

    assert think(first).target_ref == nil
    assert think(second).target_ref == nil
  end

  test "a Flora drops a monster target that died or left the map" do
    owner = player(150, 150)
    alive = monster(9_008, 101, 100)
    kept = %{flora(owner, modes: [:can_attack]) | target_ref: {:mob, alive.instance_id}}

    assert think(kept).target_ref == {:mob, alive.instance_id}

    dead = register_mob(%{monster_state(9_009, 101, 100) | hp: 0, is_dead: true})
    assert think(%{kept | target_ref: {:mob, dead.instance_id}}).target_ref == nil

    gone = monster(9_010, 101, 100)
    SpatialIndex.remove_unit(:mob, gone.instance_id)
    SpatialIndex.add_unit(:mob, gone.instance_id, 101, 100, "geffen")
    assert think(%{kept | target_ref: {:mob, gone.instance_id}}).target_ref == nil

    pid = spawn(fn -> :ok end)
    monitor = Process.monitor(pid)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}
    stale = register_mob(monster_state(9_011, 101, 100), pid)
    walking = %{kept | target_ref: {:mob, stale.instance_id}, movement_state: :moving}
    assert think(walking).target_ref == nil
  end

  defp think(state), do: AIStateMachine.process_ai(state, System.system_time(:millisecond))

  defp player(x, y, attrs \\ []) do
    player = build(:player_state, Keyword.merge([x: x, y: y, map_name: "prontera"], attrs))
    :ok = UnitRegistry.register_player(player, self())
    SpatialIndex.add_unit(:player, player.character_id, x, y, "prontera")
    player
  end

  defp monster(id, x, y), do: register_mob(monster_state(id, x, y))

  defp register_mob(%MobState{} = mob, pid \\ self()) do
    UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, pid)
    SpatialIndex.add_unit(:mob, mob.instance_id, mob.x, mob.y, mob.map_name)
    mob
  end

  defp monster_state(id, x, y),
    do:
      build(:mob_state,
        instance_id: id,
        x: x,
        y: y,
        mob_data: definition([:aggressive, :can_attack])
      )

  defp flora(owner, opts \\ []) do
    build(:mob_state,
      instance_id: Keyword.get(opts, :instance_id, 9_100),
      x: Keyword.get(opts, :x, 100),
      y: 100,
      mob_data: definition(Keyword.get(opts, :modes, [:aggressive, :can_attack])),
      owner_player_id: owner.character_id,
      summon_kind: :flora,
      process_pid: self()
    )
  end

  defp definition(modes),
    do: build(:mob_definition, modes: modes, attack_range: 1, skill_range: 10, chase_range: 12)
end
