defmodule Aesir.ZoneServer.Mmo.Skills.Thief.TfBackslidingTest do
  use ExUnit.Case, async: true
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.Knockback
  alias Aesir.ZoneServer.Mmo.Skills.Thief.TfBacksliding
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  @map "slide"

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {@map, MapData.new(@map, 20, 20)})
    :ok
  end

  defp caster(dir, equipment \\ %{}) do
    player =
      build(:player_state,
        character_id: 1000,
        map_name: @map,
        x: 10,
        y: 10,
        dir: dir,
        stats: %{modifiers: %{equipment: equipment}}
      )

    :ok = UnitRegistry.register_unit(:player, 1000, PlayerState, player, self())
    :ok = SpatialIndex.add_player(1000, 10, 10, @map)
    player
  end

  defp slide(player), do: TfBacksliding.cast(player, :self, 1, TfBacksliding.definition())

  test "leaves the caster unstoppable by damage for 200 ms" do
    player = caster(0)
    before = System.monotonic_time(:millisecond)
    slide(player)
    later = System.monotonic_time(:millisecond)

    assert StatusStorage.endure_tick(:player, 1000) in (before + 200)..(later + 200)
  end

  test "a caster already showing endure keeps it as it is" do
    player = caster(0)
    StatusStorage.apply_status(:player, 1000, :sc_endure, val1: 1)

    slide(player)

    assert StatusStorage.endure_tick(:player, 1000) == nil
  end

  test "the effect shows around the cell the caster slid to" do
    expect(Broadcast, :to_in_range, fn @map, 5, 5, _range, packet ->
      assert %SkillEffect{skill_id: 150, level: 1, src_id: 1000, target_id: 1000} = packet
      :ok
    end)

    assert {:ok, _caster} = slide(caster(7))
  end

  @landings [{10, 5}, {15, 5}, {15, 10}, {15, 15}, {10, 15}, {5, 15}, {5, 10}, {5, 5}]
  for {{x, y}, dir} <- Enum.with_index(@landings) do
    test "slides five cells opposite facing #{dir}" do
      player = caster(unquote(dir))
      assert {:ok, ^player} = slide(player)

      assert_received {:"$gen_cast",
                       {:movement, {:knockback, 10, 10, @map, unquote(x), unquote(y)}}}
    end
  end

  for flag <- [:gvg_castle, :battleground] do
    test "slides on a #{flag} map that blocks offensive knockback" do
      player = caster(0)
      :ok = MapFlags.set_runtime(@map, unquote(flag), true)
      assert {:ok, {10, 10}} = Knockback.knockback(:player, 1000, 10, 11, 5)

      slide(player)

      assert_received {:"$gen_cast", {:movement, {:knockback, 10, 10, @map, 10, 5}}}
    end
  end

  @tag game_mode: :pre_renewal
  test "a Basilica caster remains anchored" do
    player = caster(0)
    :ok = StatusStorage.apply_status(:player, 1000, :sc_basilica_caster, val1: 1)

    assert {:ok, ^player} = slide(player)
    refute_received {:"$gen_cast", {:movement, _}}
  end

  test "slides despite gear that stops an ordinary self-push" do
    player = caster(0, %{no_knockback: 1})
    assert Knockback.blow_resisted?({:player, 1000}, PlayerState, player, offensive: false)

    assert {:ok, {10, 10}} =
             Knockback.knockback(:player, 1000, 10, 11, 5, ignore_knockback_gear: true)

    slide(player)

    assert_received {:"$gen_cast", {:movement, {:knockback, 10, 10, @map, 10, 5}}}
  end
end
