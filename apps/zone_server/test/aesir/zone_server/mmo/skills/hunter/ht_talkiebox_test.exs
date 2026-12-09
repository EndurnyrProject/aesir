defmodule Aesir.ZoneServer.Mmo.Skills.Hunter.HtTalkieboxTest do
  use ExUnit.Case, async: true
  import Mimic
  import Aesir.ZoneServer.TrapTestHelper

  alias Aesir.Net.ChatLine
  alias Aesir.ZoneServer.Mmo.Skill.Unit, as: SkillUnit
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Cell
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.TrapState
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.HtTalkiebox
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @caster_id 1000
  @cell {50, 50}
  @now 10_000

  defp trap(phase \\ :armed) do
    {:ok, trap} =
      TrapState.new(%{
        phase: phase,
        reclaim_item_id: 1065,
        claymore_spendable?: false,
        natural_expiry: :drop_item,
        return_item_on_expiry?: true
      })

    trap
  end

  defp group(state, attrs \\ []) do
    base = %Group{
      group_id: 1,
      skill_id: 125,
      skill_name: :ht_talkiebox,
      level: 1,
      caster_id: @caster_id,
      caster_type: :player,
      map_name: "prontera",
      center: {50, 50},
      cells: [{50, 50}],
      next_tick_at: 0,
      expires_at: 0,
      interval: 1_000,
      visibility: :party_only,
      state: state
    }

    struct(base, attrs)
  end

  defp armed, do: group(%{trap: trap(), message: "hi"}, expires_at: 600_000)

  describe "cast/4" do
    test "uses the player's saved text or the non-player fallback" do
      caster = %PlayerState{character_id: @caster_id, skill_message: "shop title"}
      mob = mob(4_000)
      definition = HtTalkiebox.definition()

      expect(SkillUnit, :place, fn ^caster, :ht_talkiebox, 1, {50, 50}, opts ->
        assert opts[:state].message == "shop title"
        {:ok, %Group{group_id: 1, skill_name: :ht_talkiebox}}
      end)

      expect(SkillUnit, :place, fn ^mob, :ht_talkiebox, 1, {50, 50}, opts ->
        assert opts[:state].message == "Boo!"
        {:ok, %Group{group_id: 2, skill_name: :ht_talkiebox}}
      end)

      assert {:ok, ^caster} = HtTalkiebox.cast(caster, {:ground, 50, 50}, 1, definition)
      assert {:ok, ^mob} = HtTalkiebox.cast(mob, {:ground, 50, 50}, 1, definition)
      assert {:error, :invalid_target} = HtTalkiebox.cast(caster, :self, 1, definition)
    end
  end

  describe "cast_with_input/5" do
    test "places the group with the validated text stamped atomically into its state" do
      caster = %PlayerState{character_id: @caster_id, map_name: "prontera", x: 50, y: 50}
      definition = HtTalkiebox.definition()

      expect(SkillUnit, :place, fn ^caster, :ht_talkiebox, 1, {50, 50}, opts ->
        assert opts[:origin] == :normal
        assert opts[:state] == %{paid_return?: true, message: "hello there"}
        {:ok, %Group{group_id: 1, skill_name: :ht_talkiebox}}
      end)

      assert {:ok, ^caster} =
               HtTalkiebox.cast_with_input(
                 caster,
                 {:ground, 50, 50},
                 1,
                 definition,
                 "hello there"
               )
    end

    test "keeps the cast when the reference drops the footprint" do
      caster = %PlayerState{character_id: @caster_id, map_name: "prontera", x: 50, y: 50}
      definition = HtTalkiebox.definition()

      expect(SkillUnit, :place, fn ^caster, :ht_talkiebox, 1, {50, 50}, _opts ->
        {:error, :no_walkable_cells}
      end)

      assert {:ok, ^caster} =
               HtTalkiebox.cast_with_input(caster, {:ground, 50, 50}, 1, definition, "hi")
    end

    test "rejects a non-ground target" do
      caster = %PlayerState{character_id: @caster_id}
      definition = HtTalkiebox.definition()

      assert {:error, :invalid_target} =
               HtTalkiebox.cast_with_input(caster, :self, 1, definition, "hi")
    end
  end

  describe "on_place/1" do
    @tag game_mode: :renewal
    test "arms a single hidden cell with a non-claymore-spendable trap" do
      stub(UnitRegistry, :get_unit_info, fn :player, @caster_id ->
        {:ok, %{stats: %{dex: 50, int: 40, base_level: 50}}}
      end)

      assert {:ok, placement} = HtTalkiebox.on_place(group(%{}))

      assert placement.cells == [{50, 50}]
      assert placement.visibility == :party_only
      assert placement.duration == 600_000
      assert placement.interval == 1_000

      assert %TrapState{
               phase: :armed,
               reclaim_item_id: 1065,
               claymore_spendable?: false,
               natural_expiry: :drop_item
             } = placement.state.trap
    end
  end

  describe "unit pass" do
    test "a non-owner player activates the trap: visible, used, due now, expires in five seconds" do
      stub_units([player(@caster_id), player(2000)])
      armed = armed()

      assert [{:player, 2000}] = HtTalkiebox.unit_targets(armed, @cell, [{:player, 2000}])

      assert {:ok, %Group{} = updated} =
               HtTalkiebox.on_unit_hit(armed, @cell, {:player, 2000}, @now)

      assert updated.visibility == :public
      assert updated.state.trap.phase == :used
      assert updated.expires_at == @now + 5_000
      assert updated.next_tick_at == @now
      assert updated.state.message == "hi"
    end

    test "a used trap never lingers past its own lifetime" do
      armed = %{armed() | expires_at: @now + 2_000}

      assert {:ok, %Group{expires_at: expires_at}} =
               HtTalkiebox.on_unit_hit(armed, @cell, {:player, 2000}, @now)

      assert expires_at == @now + 2_000
    end

    test "a homunculus sets it off" do
      stub_units([player(@caster_id), homunculus(2000, 3000)])

      assert [{:homunculus, 2000}] =
               HtTalkiebox.unit_targets(armed(), @cell, [{:homunculus, 2000}])
    end

    test "the owner does not trigger their own trap" do
      stub_units([player(@caster_id), player(2000)])

      assert [{:player, 2000}] =
               HtTalkiebox.unit_targets(armed(), @cell, [{:player, @caster_id}, {:player, 2000}])
    end

    test "a mob mover does not trigger the trap" do
      stub_units([player(@caster_id), mob(2001), player(2000)])

      assert [{:player, 2000}] =
               HtTalkiebox.unit_targets(armed(), @cell, [{:mob, 2001}, {:player, 2000}])
    end

    test "an already-used trap ignores further touches" do
      stub_units([player(@caster_id), player(2000)])
      used = group(%{trap: trap(:used), message: nil}, visibility: :public, expires_at: 600_000)

      assert [] = HtTalkiebox.unit_targets(used, @cell, [{:player, 2000}])
      assert {:ok, ^used} = HtTalkiebox.on_unit_hit(used, @cell, {:player, 2000}, @now)
    end
  end

  describe "on_interval/2" do
    test "once activated and materialized, announces the message on the cell's id" do
      used_group = group(%{trap: trap(:used), message: "hello there"}, visibility: :public)

      stub(Storage, :get_cells_by_group, fn 1 ->
        [%Cell{cell_id: 777, group_id: 1, map_name: "prontera", x: 50, y: 50}]
      end)

      expect(Broadcast, :to_in_range, fn "prontera", 50, 50, _range, packet ->
        assert %ChatLine{
                 channel: :CHAT_LOCAL,
                 sender_gid: 777,
                 sender_name: "",
                 text: "hello there",
                 raw_text: "hello there"
               } = packet

        :ok
      end)

      assert {:ok, %Group{} = updated} = HtTalkiebox.on_interval(used_group, 0)
      assert updated.state.message == nil
    end

    test "delivers non-UTF-8 Talkie Box text in the raw byte field" do
      used_group = group(%{trap: trap(:used), message: <<255, 1>>}, visibility: :public)

      stub(Storage, :get_cells_by_group, fn 1 ->
        [%Cell{cell_id: 777, group_id: 1, map_name: "prontera", x: 50, y: 50}]
      end)

      expect(Broadcast, :to_in_range, fn "prontera", 50, 50, _range, packet ->
        assert %ChatLine{sender_gid: 777, text: "", raw_text: <<255, 1>>} = packet
        :ok
      end)

      assert {:ok, _updated} = HtTalkiebox.on_interval(used_group, 0)
    end

    test "defers the announcement until the used cell is materialized" do
      used_group = group(%{trap: trap(:used), message: "hello there"}, visibility: :public)

      stub(Storage, :get_cells_by_group, fn 1 -> [] end)
      reject(&Broadcast.to_in_range/5)

      assert {:ok, ^used_group} = HtTalkiebox.on_interval(used_group, 0)
    end

    test "an untouched armed trap is a no-op tick" do
      armed = group(%{trap: trap(), message: nil})
      reject(&Storage.get_cells_by_group/1)
      reject(&Broadcast.to_in_range/5)

      assert {:ok, ^armed} = HtTalkiebox.on_interval(armed, 0)
    end

    test "a used trap with no pending message is a no-op tick" do
      used_group = group(%{trap: trap(:used), message: nil}, visibility: :public)
      reject(&Storage.get_cells_by_group/1)
      reject(&Broadcast.to_in_range/5)

      assert {:ok, ^used_group} = HtTalkiebox.on_interval(used_group, 0)
    end
  end
end
