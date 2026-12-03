defmodule Aesir.ZoneServer.Mmo.MobManagement.TaekwonMissionDrawTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.Spawns
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups

  @poring 1002
  @baphomet 1039
  @scorpion 1001

  defp recording_rng(pick) do
    test = self()

    fn n ->
      send(test, {:rng, n})
      pick.(n)
    end
  end

  defp rng_calls do
    receive do
      {:rng, n} -> [n | rng_calls()]
    after
      0 -> []
    end
  end

  defp spawned_by_map do
    for {_map, spawns} <- Spawns.all(),
        spawn <- spawns,
        spawn.amount > 0,
        into: MapSet.new(),
        do: spawn.mob
  end

  defp ordinary_mob(spawned?, min_level) do
    spawned = spawned_by_map()

    Enum.find(Mobs.all(), fn mob ->
      mob.id not in 3_999..20_020 and mob.level >= min_level and mob.level < 99 and
        :status_immune not in mob.modes and MapSet.member?(spawned, mob.id) == spawned?
    end)
  end

  describe "rates" do
    test "neither mission draw rolls an entry's rate" do
      pool = %{default: @scorpion, entries: [{@poring, 1}]}

      for draw <- [:assignment, {:replacement, 99}] do
        assert SummonGroups.choose_mission(pool, draw, recording_rng(fn _n -> 1 end)) == @poring
        assert rng_calls() == [1]
      end
    end

    test "an ordinary pick still rejects an entry on its rate roll" do
      pool = %{default: @scorpion, entries: [{@poring, 1}]}
      rng = recording_rng(fn n -> if n == 1_000_000, do: 2, else: 1 end)

      assert SummonGroups.choose(pool, rng) == @scorpion
      assert rng_calls() == [1, 1_000_000, 1, 1_000_000, 1, 1_000_000]
    end
  end

  describe "replacement filters" do
    test "a monster above the base level is skipped, one at it is taken" do
      mob = ordinary_mob(true, 2)
      pool = %{default: @scorpion, entries: [{mob.id, 1_000_000}]}

      assert SummonGroups.choose_mission(pool, {:replacement, mob.level - 1}, fn _n -> 1 end) ==
               @scorpion

      assert SummonGroups.choose_mission(pool, {:replacement, mob.level}, fn _n -> 1 end) ==
               mob.id
    end

    test "a status-immune monster is skipped" do
      pool = %{default: @scorpion, entries: [{@baphomet, 1_000_000}]}

      assert SummonGroups.choose_mission(pool, {:replacement, 999}, fn _n -> 1 end) == @scorpion
      assert SummonGroups.choose_mission(pool, :assignment, fn _n -> 1 end) == @baphomet
    end

    test "a monster no map spawns is skipped" do
      mob = ordinary_mob(false, 1)
      pool = %{default: @scorpion, entries: [{mob.id, 1_000_000}]}

      assert SummonGroups.choose_mission(pool, {:replacement, 999}, fn _n -> 1 end) == @scorpion
      assert SummonGroups.choose_mission(pool, :assignment, fn _n -> 1 end) == mob.id
    end
  end

  describe "fallback" do
    test "after three attempts per entry the default is taken without the draw's filters" do
      pool = %{default: @baphomet, entries: [{@baphomet, 1_000_000}, {@poring, 1_000_000}]}
      rng = recording_rng(fn _n -> 1 end)

      assert SummonGroups.choose_mission(pool, {:replacement, 1}, rng) == @baphomet
      assert rng_calls() == List.duplicate(2, 6)
    end

    test "a missing default or an empty group draws nothing" do
      assert Mobs.by_id(1) == :error
      missing_default = %{default: 1, entries: [{@baphomet, 1_000_000}]}

      assert SummonGroups.choose_mission(missing_default, {:replacement, 999}, fn _n -> 1 end) ==
               0

      empty = %{default: @poring, entries: []}

      assert SummonGroups.choose_mission(empty, :assignment, fn _n -> 1 end) == 0
      assert SummonGroups.choose_mission(empty, {:replacement, 999}, fn _n -> 1 end) == 0
    end
  end

  test "assignment draws the mission group and replacement the Dead Branch group" do
    first_bound = fn draw ->
      draw.(recording_rng(fn _n -> 1 end))
      [bound | _rest] = rng_calls()
      bound
    end

    mission = first_bound.(&SummonGroups.pick_mission(:assignment, &1))
    dead_branch = first_bound.(&SummonGroups.pick_mission({:replacement, 999}, &1))

    assert mission == first_bound.(&SummonGroups.pick(5, &1))
    assert dead_branch == first_bound.(&SummonGroups.pick(0, &1))
    assert mission != dead_branch
  end
end
