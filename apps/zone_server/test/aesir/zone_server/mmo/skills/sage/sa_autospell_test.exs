defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaAutospellTest do
  use ExUnit.Case, async: true
  use Mimic

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  import Aesir.TestEtsSetup
  import Mimic

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaAutospell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @firebolt 19
  @coldbolt 14
  @lightningbolt 20
  @soulstrike 13
  @fireball 17
  @earthspike 90
  @frostdiver 15
  @thunderstorm 21
  @heavendrive 91
  @napalmbeat 11

  @all_bolts %{
    @firebolt => 10,
    @coldbolt => 10,
    @lightningbolt => 10,
    @soulstrike => 10,
    @fireball => 10,
    @earthspike => 5,
    @frostdiver => 10,
    @thunderstorm => 10,
    @heavendrive => 5
  }

  describe "eligible_bolts/2 tiers" do
    @describetag game_mode: :renewal

    test "autospell level 1 offers only the three basic bolts" do
      assert SaAutospell.eligible_bolts(@all_bolts, 1) == [@firebolt, @coldbolt, @lightningbolt]
    end

    # Each tier opens on `skill_lv > required`, never `>=` (clif.cpp:8446), so
    # every boundary below is asserted on both sides.
    test "the soulstrike/fireball tier opens at 4, not 3" do
      assert SaAutospell.eligible_bolts(@all_bolts, 3) == [@firebolt, @coldbolt, @lightningbolt]

      assert SaAutospell.eligible_bolts(@all_bolts, 4) == [
               @firebolt,
               @coldbolt,
               @lightningbolt,
               @soulstrike,
               @fireball
             ]
    end

    test "the earthspike/frostdiver tier opens at 7, not 6" do
      refute @earthspike in SaAutospell.eligible_bolts(@all_bolts, 6)
      refute @frostdiver in SaAutospell.eligible_bolts(@all_bolts, 6)
      assert @earthspike in SaAutospell.eligible_bolts(@all_bolts, 7)
      assert @frostdiver in SaAutospell.eligible_bolts(@all_bolts, 7)
    end

    test "the thunderstorm/heavendrive tier opens at 10, not 9" do
      refute @thunderstorm in SaAutospell.eligible_bolts(@all_bolts, 9)
      refute @heavendrive in SaAutospell.eligible_bolts(@all_bolts, 9)

      assert SaAutospell.eligible_bolts(@all_bolts, 10) == [
               @firebolt,
               @coldbolt,
               @lightningbolt,
               @soulstrike,
               @fireball,
               @earthspike,
               @frostdiver,
               @thunderstorm,
               @heavendrive
             ]
    end
  end

  describe "eligible_bolts/2 learned gating" do
    test "an unlearned bolt is never offered, however high the autospell level" do
      learned = Map.delete(@all_bolts, @coldbolt)

      refute @coldbolt in SaAutospell.eligible_bolts(learned, 10)
      assert @firebolt in SaAutospell.eligible_bolts(learned, 10)
    end

    test "a bolt learned at level 0 is treated as unlearned" do
      learned = Map.put(@all_bolts, @firebolt, 0)

      refute @firebolt in SaAutospell.eligible_bolts(learned, 10)
    end

    test "a caster who learned no bolts is offered nothing" do
      assert SaAutospell.eligible_bolts(%{}, 10) == []
    end
  end

  describe "eligible_bolts/2 classic tiers" do
    @describetag game_mode: :pre_renewal

    @classic_bolts %{
      @napalmbeat => 10,
      @coldbolt => 10,
      @firebolt => 10,
      @lightningbolt => 10,
      @soulstrike => 10,
      @fireball => 10,
      @frostdiver => 10,
      @earthspike => 5,
      @thunderstorm => 10,
      @heavendrive => 5
    }

    test "each classic tier opens one level past its requirement, in the classic menu order" do
      assert SaAutospell.eligible_bolts(@classic_bolts, 1) == [@napalmbeat]

      assert SaAutospell.eligible_bolts(@classic_bolts, 2) == [
               @napalmbeat,
               @coldbolt,
               @firebolt,
               @lightningbolt
             ]

      refute @soulstrike in SaAutospell.eligible_bolts(@classic_bolts, 4)
      assert @soulstrike in SaAutospell.eligible_bolts(@classic_bolts, 5)
      refute @fireball in SaAutospell.eligible_bolts(@classic_bolts, 7)
      assert @fireball in SaAutospell.eligible_bolts(@classic_bolts, 8)
      refute @frostdiver in SaAutospell.eligible_bolts(@classic_bolts, 9)

      assert SaAutospell.eligible_bolts(@classic_bolts, 10) == [
               @napalmbeat,
               @coldbolt,
               @firebolt,
               @lightningbolt,
               @soulstrike,
               @fireball,
               @frostdiver
             ]
    end
  end

  describe "max_level/3" do
    @tag game_mode: :renewal
    test "is half the autospell level, floored" do
      assert SaAutospell.max_level(@firebolt, 10, 10) == 5
      assert SaAutospell.max_level(@firebolt, 10, 9) == 4
      assert SaAutospell.max_level(@firebolt, 10, 8) == 4
    end

    @tag game_mode: :renewal
    test "is capped by the caster's level in the chosen bolt" do
      assert SaAutospell.max_level(@firebolt, 3, 10) == 3
      assert SaAutospell.max_level(@firebolt, 1, 10) == 1
    end

    @tag game_mode: :renewal
    test "autospell level 1 arms level 0" do
      assert SaAutospell.max_level(@firebolt, 10, 1) == 0
    end

    @tag game_mode: :pre_renewal
    test "classic arms each bolt from its level table, capped by the caster's level" do
      assert SaAutospell.max_level(@napalmbeat, 10, 1) == 3
      assert SaAutospell.max_level(@napalmbeat, 2, 10) == 2

      for {level, expected} <- [{2, 1}, {3, 2}, {4, 3}, {10, 3}] do
        assert SaAutospell.max_level(@coldbolt, 10, level) == expected
      end

      for {level, expected} <- [{5, 1}, {6, 2}, {7, 3}, {10, 3}] do
        assert SaAutospell.max_level(@soulstrike, 10, level) == expected
      end

      for {level, expected} <- [{8, 1}, {9, 2}, {10, 2}] do
        assert SaAutospell.max_level(@fireball, 10, level) == expected
      end

      assert SaAutospell.max_level(@frostdiver, 10, 10) == 1
      assert SaAutospell.max_level(@soulstrike, 1, 10) == 1
    end
  end

  describe "metadata" do
    @tag game_mode: :renewal
    test "the catalog resolves id 279 with the renewal skill_db values" do
      assert {:ok, definition} = Catalog.by_id(279)

      assert definition.max_level == 10
      assert definition.target_type == :self
      assert definition.damage_type == :no_damage
      assert definition.status == :sc_autospell
      assert definition.sp_cost == List.duplicate(35, 10)
      assert definition.fixed_cast_time == List.duplicate(3_000, 10)
    end

    @tag game_mode: :pre_renewal
    test "classic casts in 3 seconds of variable time" do
      assert {:ok, definition} = Catalog.by_id(279)
      assert definition.cast_time == List.duplicate(3_000, 10)
      assert definition.fixed_cast_time == []
    end
  end

  describe "cast/4" do
    @tag game_mode: :renewal
    test "stages the eligible bolts as a menu offer carrying the cast level" do
      assert {:ok, staged} = cast(@all_bolts, 4)

      assert staged.pending_menu_offer == %{
               skill_id: 279,
               kind: :SKILLS,
               entry_ids: [@firebolt, @coldbolt, @lightningbolt, @soulstrike, @fireball],
               level: 4
             }
    end

    # The menu is sent after the requirement is paid, empty or not.
    test "opens an empty menu after the payment when the caster has learned no eligible bolt" do
      assert {:ok, staged} = cast(%{}, 10)

      assert staged.pending_menu_offer == %{
               skill_id: 279,
               kind: :SKILLS,
               entry_ids: [],
               level: 10
             }
    end
  end

  describe "on_menu_reply/3" do
    @tag game_mode: :renewal
    test "arms the chosen bolt with the level-scaled duration and proc chance" do
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
        assert params[:duration] == 210_000
        assert params[:state] == %{skill: :mg_firebolt, max_level: 2, chance: 8}
        assert {params[:val2], params[:val3], params[:val4]} == {@firebolt, 2, 8}
        :ok
      end)

      assert {:ok, _} = reply(@all_bolts, @firebolt, 4)
    end

    test "duration is 90 + 30 * level seconds across the range" do
      for {level, duration} <- [{1, 120_000}, {5, 240_000}, {10, 390_000}] do
        expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
          assert params[:duration] == duration
          :ok
        end)

        assert {:ok, _} = reply(@all_bolts, @firebolt, level)
      end
    end

    @tag game_mode: :renewal
    test "proc chance is 2 * level, with no pre-renewal flat 5 added" do
      for level <- 1..10 do
        expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
          assert params[:state].chance == 2 * level
          :ok
        end)

        assert {:ok, _} = reply(@all_bolts, @firebolt, level)
      end
    end

    @tag game_mode: :pre_renewal
    test "classic proc chance is 5 plus 2 per level" do
      for level <- [1, 5, 10] do
        expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
          assert params[:state].chance == 5 + 2 * level
          :ok
        end)

        assert {:ok, _} = reply(@all_bolts, @firebolt, level)
      end
    end

    test "the armed max_level is capped by how far the caster learned that bolt" do
      learned = Map.put(@all_bolts, @firebolt, 1)

      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
        assert params[:state].max_level == 1
        :ok
      end)

      assert {:ok, _} = reply(learned, @firebolt, 10)
    end

    # The player already paid the cast's SP, so a refused application must not be
    # swallowed as success: it surfaces for the caller to log.
    test "propagates a refused status application rather than reporting success" do
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, _params ->
        {:error, :immune}
      end)

      assert {:error, :immune} = reply(@all_bolts, @firebolt, 4)
    end

    test "arms nothing when the caster no longer has the chosen bolt" do
      reject(&StatusInterpreter.apply_status/4)

      assert {:ok, _} = reply(Map.delete(@all_bolts, @firebolt), @firebolt, 4)
    end

    @tag game_mode: :renewal
    test "autospell level 1 arms its bolt at level 0" do
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
        assert params[:state].max_level == 0
        :ok
      end)

      assert {:ok, _} = reply(@all_bolts, @firebolt, 1)
    end

    @tag game_mode: :renewal
    test "arms the bolt named by the reply, not the first offered" do
      expect(StatusInterpreter, :apply_status, fn :player, 1, :sc_autospell, params ->
        assert params[:state].skill == :mg_thunderstorm
        :ok
      end)

      assert {:ok, _} = reply(@all_bolts, @thunderstorm, 10)
    end
  end

  describe "arming with the Sage link" do
    setup :setup_ets_tables

    test "reads the link when the choice is made and caps the basic bolts by their learned levels" do
      for {spell, learned} <- [
            {@firebolt, 10},
            {@firebolt, 7},
            {@coldbolt, 10},
            {@lightningbolt, 10}
          ] do
        caster = registered_caster(%{spell => learned})
        id = caster.character_id
        {:ok, definition} = Catalog.by_id(279)

        assert {:ok, offered} = SaAutospell.cast(caster, :self, 10, definition)
        assert spell in offered.pending_menu_offer.entry_ids
        :ok = StatusStorage.apply_status(:player, id, :sc_spirit, val2: 449)

        assert {:ok, _} = SaAutospell.on_menu_reply(offered, %{id: spell, extras: []}, 10)
        assert %{val3: ^learned} = StatusStorage.get_status(:player, id, :sc_autospell)

        assert {:ok, offered_while_linked} = SaAutospell.cast(caster, :self, 10, definition)
        :ok = StatusStorage.remove_status(:player, id, :sc_spirit)

        assert {:ok, _} =
                 SaAutospell.on_menu_reply(offered_while_linked, %{id: spell, extras: []}, 10)

        unlinked_level = if GameMode.mode() == :renewal, do: 5, else: 3
        assert %{val3: ^unlinked_level} = StatusStorage.get_status(:player, id, :sc_autospell)
      end
    end

    test "does not raise the cap for the other Hindsight spells" do
      spells =
        case GameMode.mode() do
          :renewal -> [{@soulstrike, 5}, {@fireball, 5}, {@frostdiver, 5}]
          :pre_renewal -> [{@soulstrike, 3}, {@fireball, 2}, {@frostdiver, 1}, {@napalmbeat, 3}]
        end

      caster = registered_caster(Map.new(spells, fn {spell, _level} -> {spell, 10} end))
      id = caster.character_id
      :ok = StatusStorage.apply_status(:player, id, :sc_spirit, val2: 449)

      for {spell, level} <- spells do
        assert {:ok, _} = SaAutospell.on_menu_reply(caster, %{id: spell, extras: []}, 10)
        assert %{val3: ^level} = StatusStorage.get_status(:player, id, :sc_autospell)
      end
    end
  end

  defp registered_caster(learned) do
    caster =
      Factory.build(:player_state,
        stats: %{combat_stats: %CombatStats{}, progression: %{learned_skills: learned}}
      )

    UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
    caster
  end

  defp reply(learned, selected_id, level) do
    game_state = %PlayerState{
      character_id: 1,
      stats: %{progression: %{learned_skills: learned}}
    }

    SaAutospell.on_menu_reply(game_state, %{id: selected_id, extras: []}, level)
  end

  defp cast(learned, level) do
    {:ok, definition} = Catalog.by_id(279)

    game_state = %PlayerState{
      character_id: 1,
      stats: %{progression: %{learned_skills: learned}}
    }

    SaAutospell.cast(game_state, :self, level, definition)
  end
end
