defmodule Aesir.ZoneServer.Mmo.Skills.Paladin.PaGospel.EffectsTest do
  use ExUnit.Case, async: false
  use Mimic

  alias Aesir.Net.SkillEffect
  alias Aesir.Net.SystemNotice
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Paladin.PaGospel.Effects
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Unit.Broadcast

  @caster_id 48_001
  @group %Group{group_id: 9, skill_name: :pa_gospel, caster_id: @caster_id, caster_type: :player}

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Mimic.copy(ClearBuffs)
    Mimic.copy(DamageApplication)
    Mimic.copy(SkillAttack)
    :ok
  end

  test "the blessing table has 13 entries and the affliction table 10, all on known statuses" do
    assert length(Effects.bless_table()) == 13
    assert length(Effects.afflict_table()) == 10

    for entry <- Effects.bless_table() ++ Effects.afflict_table(),
        status_id <- status_ids(entry) do
      assert Registry.get_definition(status_id), "unknown status #{status_id}"
    end
  end

  test "the tables carry the reference values and durations" do
    assert {:status, :sc_scresist, 100, 60_000} in Effects.bless_table()
    assert {:status, :sc_incmhprate, 100, 60_000} in Effects.bless_table()
    assert {:status, :sc_incallstatus, 20, 60_000} in Effects.bless_table()
    assert {:status, :sc_blessing, 10, 240_000} in Effects.bless_table()
    assert {:status, :sc_increaseagi, 10, 240_000} in Effects.bless_table()
    assert {:status, :sc_incdefrate, 25, 10_000} in Effects.bless_table()
    assert {:status_pair, {:sc_inchit, 50}, {:sc_incflee, 50}, 60_000} in Effects.bless_table()

    assert {:damage, :def_reduced, 3_000..7_999} in Effects.afflict_table()
    assert {:damage, :flat, 1_500..5_499} in Effects.afflict_table()
    assert {:status, :sc_curse, 1, 1_800_000} in Effects.afflict_table()
    assert {:status, :sc_provoke, 10, :infinite} in Effects.afflict_table()
    assert {:status, :sc_incdefrate, -100, 20_000} in Effects.afflict_table()
    assert {:status, :sc_incfleerate, -100, 20_000} in Effects.afflict_table()
    assert {:status, :sc_gospel_slow, 1, 20_000} in Effects.afflict_table()
  end

  describe "def_reduced/2" do
    @tag game_mode: :renewal
    test "renewal subtracts hard and soft DEF flat" do
      assert Effects.def_reduced(5_000, defender(100, 50)) == 4_850
      assert Effects.def_reduced(100, defender(100, 50)) == 0
    end

    @tag game_mode: :pre_renewal
    test "classic takes hard DEF as a percentage then subtracts soft DEF" do
      assert Effects.def_reduced(5_000, defender(10, 50)) == 4_450
      assert Effects.def_reduced(5_000, defender(100, 50)) == 0
    end
  end

  describe "apply/4" do
    test "a status blessing is applied with the group's caster identity" do
      expect(Interpreter, :apply_status, fn :player, 7, :sc_incatkrate, params ->
        assert params[:val1] == 100
        assert params[:duration] == 60_000
        assert params[:caster_id] == @caster_id
        assert params[:source_type] == :player
        :ok
      end)

      assert :ok =
               Effects.apply(
                 {:status, :sc_incatkrate, 100, 60_000},
                 @group,
                 nil,
                 {:player, 7}
               )
    end

    test "a status pair applies both statuses" do
      expect(Interpreter, :apply_status, fn :player, 7, :sc_inchit, params ->
        assert params[:val1] == 50
        :ok
      end)

      expect(Interpreter, :apply_status, fn :player, 7, :sc_incflee, params ->
        assert params[:val1] == 50
        :ok
      end)

      assert :ok =
               Effects.apply(
                 {:status_pair, {:sc_inchit, 50}, {:sc_incflee, 50}, 60_000},
                 @group,
                 nil,
                 {:player, 7}
               )
    end

    test "the heal blessing rolls 1000-9999 and heals through the damage application path" do
      expect(DamageApplication, :apply_heal, fn :player, 7, amount, @caster_id ->
        assert amount in 1_000..9_999
        :ok
      end)

      assert :ok = Effects.apply({:heal, 1_000..9_999}, @group, nil, {:player, 7})
    end

    test "the cleanse blessing clears debuffs and refresh-cleared statuses" do
      expect(ClearBuffs, :clear, fn {:player, 7}, [:debuffs, :refresh] -> :ok end)
      assert :ok = Effects.apply(:cleanse, @group, nil, {:player, 7})
    end

    test "damage afflictions strike through the field misc path" do
      caster_state = %{character_id: @caster_id}
      group = %{@group | level: 4}

      expect(SkillAttack, :execute_field_misc_attack, fn ^caster_state,
                                                         {:mob, 42},
                                                         ^group,
                                                         opts ->
        assert opts[:skill_id] == 369
        assert opts[:skill_level] == 4
        assert opts[:element] == :neutral
        assert opts[:base_damage] in 1_500..5_499
        :ok
      end)

      assert :ok =
               Effects.apply(
                 {:damage, :flat, 1_500..5_499},
                 group,
                 caster_state,
                 {:mob, 42}
               )
    end
  end

  @tag game_mode: :renewal
  test "the DEF-reduced affliction resolves the target's combatant before striking" do
    caster_state = %{character_id: @caster_id}
    group = %{@group | level: 1}
    stub(Combat, :resolve_combatant, fn :mob, 42 -> {:ok, defender(100, 50)} end)

    expect(SkillAttack, :execute_field_misc_attack, fn ^caster_state, {:mob, 42}, ^group, opts ->
      assert opts[:base_damage] in (3_000 - 150)..(7_999 - 150)
      :ok
    end)

    assert :ok =
             Effects.apply({:damage, :def_reduced, 3_000..7_999}, group, caster_state, {:mob, 42})
  end

  test "a Gospel group is an authorised field source for its damage afflictions" do
    group = %{@group | skill_id: 369, level: 1, map_name: "prontera"}
    caster = %{unit_type: :player, unit_id: @caster_id, map_name: "prontera", party_id: 0}
    target = %{unit_type: :mob, unit_id: 42, map_name: "prontera", hp: 100, mob_id: 1002}

    assert :ok = Targeting.validate_field_target(group, caster, target)
  end

  @tag game_mode: :renewal
  test "a DEF-reduced roll floored to zero strikes nothing" do
    stub(Combat, :resolve_combatant, fn :mob, 42 -> {:ok, defender(10_000, 0)} end)
    reject(&SkillAttack.execute_field_misc_attack/4)

    assert :ok =
             Effects.apply(
               {:damage, :def_reduced, 3_000..7_999},
               %{@group | level: 1},
               %{},
               {:mob, 42}
             )
  end

  describe "blessing messages" do
    test "a blessed player is told which blessing they received" do
      stub(Interpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)
      stub(ClearBuffs, :clear, fn _target, _flags -> :ok end)
      test_pid = self()

      stub(Broadcast, :to_player, fn 7, packet ->
        send(test_pid, {:sent, packet})
        :ok
      end)

      expected = %{
        :cleanse => :SYSTEM_NOTICE_ID_GOSPEL_CLEANSE,
        {:status, :sc_scresist, 100, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_STATUS_IMMUNITY,
        {:status, :sc_incmhprate, 100, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_MAX_HP,
        {:status, :sc_incmsprate, 100, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_MAX_SP,
        {:status, :sc_incallstatus, 20, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_ALL_STATS,
        {:status, :sc_aspersio, 1, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_HOLY_WEAPON,
        {:status, :sc_benedictio, 1, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_HOLY_ARMOR,
        {:status, :sc_incdefrate, 25, 10_000} => :SYSTEM_NOTICE_ID_GOSPEL_DEF,
        {:status, :sc_incatkrate, 100, 60_000} => :SYSTEM_NOTICE_ID_GOSPEL_ATK,
        {:status_pair, {:sc_inchit, 50}, {:sc_incflee, 50}, 60_000} =>
          :SYSTEM_NOTICE_ID_GOSPEL_HIT_FLEE
      }

      for {entry, notice} <- expected do
        assert :ok = Effects.apply(entry, @group, nil, {:player, 7})
        assert_received {:sent, %SystemNotice{id: ^notice}}
      end

      for entry <- [
            {:status, :sc_blessing, 10, 240_000},
            {:status, :sc_increaseagi, 10, 240_000}
          ] do
        assert :ok = Effects.apply(entry, @group, nil, {:player, 7})
        refute_received {:sent, _packet}
      end
    end

    test "the heal blessing and a blessed homunculus get no message" do
      stub(Interpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)
      stub(DamageApplication, :apply_heal, fn _type, _id, _amount, _source -> :ok end)
      reject(&Broadcast.to_player/2)

      assert :ok = Effects.apply({:heal, 1_000..9_999}, @group, nil, {:player, 7})

      assert :ok =
               Effects.apply(
                 {:status, :sc_incatkrate, 100, 60_000},
                 @group,
                 nil,
                 {:homunculus, 7}
               )
    end

    test "the DEF and ATK afflictions send no blessing message" do
      stub(Interpreter, :apply_status, fn _type, _id, _status, _params -> :ok end)
      reject(&Broadcast.to_player/2)

      assert :ok =
               Effects.apply({:status, :sc_incdefrate, -100, 20_000}, @group, nil, {:player, 7})

      assert :ok =
               Effects.apply({:status, :sc_incatkrate, -100, 20_000}, @group, nil, {:player, 7})
    end
  end

  describe "the Provoke affliction" do
    setup do
      stub(Combat, :resolve_target_position, fn {:mob, 42} ->
        {:ok, :mob, {80, 90, "prontera"}}
      end)

      :ok
    end

    test "shows a sourceless level 10 Provoke effect around the target when it starts" do
      expect(Interpreter, :apply_status, fn :mob, 42, :sc_provoke, params ->
        assert params[:val1] == 10
        assert params[:duration] == :infinite
        :ok
      end)

      expect(Broadcast, :to_in_range, fn "prontera", 80, 90, _range, packet ->
        assert packet == %SkillEffect{skill_id: 6, level: 10, src_id: 0, target_id: 42, result: 1}
        :ok
      end)

      assert :ok = Effects.apply({:status, :sc_provoke, 10, :infinite}, @group, %{}, {:mob, 42})
    end

    test "shows the effect as failed when the status does not start" do
      stub(Interpreter, :apply_status, fn :mob, 42, :sc_provoke, _params -> {:error, :immune} end)

      expect(Broadcast, :to_in_range, fn "prontera", 80, 90, _range, packet ->
        assert %SkillEffect{skill_id: 6, level: 10, result: 0} = packet
        :ok
      end)

      assert :ok = Effects.apply({:status, :sc_provoke, 10, :infinite}, @group, %{}, {:mob, 42})
    end
  end

  defp defender(hard, soft), do: %{combat_stats: %{def: hard, soft_def: soft}}

  defp status_ids({:status, id, _val, _duration}), do: [id]
  defp status_ids({:status_pair, {a, _}, {b, _}, _duration}), do: [a, b]
  defp status_ids(_other), do: []
end
