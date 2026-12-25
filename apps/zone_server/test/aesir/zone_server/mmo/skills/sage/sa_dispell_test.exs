defmodule Aesir.ZoneServer.Mmo.Skills.Sage.SaDispellTest do
  use ExUnit.Case, async: true
  use Mimic

  setup do
    stub(Aesir.ZoneServer.Unit.Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet ->
      :ok
    end)

    :ok
  end

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Sage.SaDispell
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!
  setup :set_mimic_from_context

  @target_id 2000

  defp caster, do: %PlayerState{character_id: 1000}

  defp party_caster,
    do: %PlayerState{character_id: 1000, party_id: 7, map_name: "prontera", x: 100, y: 100}

  defp arrange_player_target(party_id: party_id, job_id: job_id) do
    test_pid = self()

    target = %PlayerState{
      character_id: @target_id,
      party_id: party_id,
      map_name: "prontera",
      x: 101,
      y: 100,
      stats: %PlayerStats{progression: %PlayerStats.PlayerProgression{job_id: job_id}}
    }

    stub(UnitRegistry, :get_unit, fn
      :player, @target_id -> {:ok, {PlayerState, target, self()}}
      _unit_type, _unit_id -> {:error, :not_found}
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:broadcast, packet})
      :ok
    end)
  end

  defp definition do
    {:ok, definition} = Catalog.by_name(:sa_dispell)
    definition
  end

  describe "metadata" do
    @tag game_mode: :renewal
    test "matches the rAthena renewal table" do
      definition = definition()

      assert definition.max_level == 5
      assert definition.damage_type == :no_damage
      assert definition.range == 9
      assert definition.cast_time == List.duplicate(1_600, 5)
      assert definition.fixed_cast_time == List.duplicate(400, 5)
      assert definition.item_cost == [%{id: 715, amount: 1}]
    end

    @tag game_mode: :pre_renewal
    test "classic casts in 2 seconds" do
      definition = definition()
      assert definition.cast_time == List.duplicate(2_000, 5)
      assert definition.fixed_cast_time == []
      assert definition.item_cost == [%{id: 715, amount: 1}]
    end
  end

  describe "validate/4" do
    test "a player in an allied guild passes the relation check" do
      caster = %PlayerState{character_id: 1000, party_id: 0, guild_id: 5}
      target = %PlayerState{character_id: @target_id, party_id: 0, guild_id: 7}

      stub(UnitRegistry, :get_unit, fn :player, @target_id -> {:ok, {nil, target, self()}} end)
      stub(Relations, :friendly?, fn 5, 7 -> true end)

      assert :ok = SaDispell.validate(caster, {:unit, @target_id}, 1, definition())
    end

    test "a player who is neither a comrade nor an enemy fails" do
      caster = %PlayerState{character_id: 1000, party_id: 0, guild_id: 5}
      target = %PlayerState{character_id: @target_id, party_id: 0, guild_id: 7}

      stub(UnitRegistry, :get_unit, fn :player, @target_id -> {:ok, {nil, target, self()}} end)
      stub(Relations, :friendly?, fn _caster_guild, _target_guild -> false end)

      stub(Targeting, :validate_enemy_relation_allow_dead, fn _caster, _target ->
        {:error, :invalid_target}
      end)

      assert {:error, :invalid_target} =
               SaDispell.validate(caster, {:unit, @target_id}, 1, definition())
    end
  end

  describe "cast/5" do
    setup do
      stub(UnitRegistry, :unit_exists?, fn :mob, _id -> false end)
      :ok
    end

    test "dispels the target when the roll succeeds" do
      test_pid = self()

      stub(Dispel, :dispel, fn target ->
        send(test_pid, {:dispelled, target})
        :ok
      end)

      # 50 + 10*3 = 80: a roll of 80 is the last success.
      assert {:ok, %PlayerState{}} =
               SaDispell.cast(caster(), {:unit, @target_id}, 3, definition(),
                 rng: fn 100 -> 80 end
               )

      assert_received {:dispelled, {:player, @target_id}}
    end

    test "outside a versus map, a player outside the caster's party is left alone silently" do
      arrange_player_target(party_id: 0, job_id: 4)
      stub(MapFlags, :versus?, fn "prontera" -> false end)
      reject(&Dispel.dispel/1)

      assert {:ok, %PlayerState{}} =
               SaDispell.cast(party_caster(), {:unit, @target_id}, 3, definition(),
                 rng: fn _range -> flunk("no roll is drawn") end
               )

      refute_received {:broadcast, _packet}
    end

    test "outside a versus map, a party member is dispelled" do
      arrange_player_target(party_id: 7, job_id: 4)
      stub(MapFlags, :versus?, fn "prontera" -> false end)
      expect(Dispel, :dispel, fn {:player, @target_id} -> :ok end)

      assert {:ok, %PlayerState{}} =
               SaDispell.cast(party_caster(), {:unit, @target_id}, 3, definition(),
                 rng: fn 100 -> 80 end
               )

      assert_received {:broadcast, %SkillEffect{skill_id: 289, target_id: @target_id, result: 1}}
    end

    test "a Soul Linker target shows the effect, then fails without a roll" do
      arrange_player_target(party_id: 7, job_id: 4049)
      stub(MapFlags, :versus?, fn "prontera" -> false end)
      reject(&Dispel.dispel/1)

      assert {:failed, %PlayerState{}, :failed} =
               SaDispell.cast(party_caster(), {:unit, @target_id}, 5, definition(),
                 rng: fn _range -> flunk("no roll is drawn") end
               )

      assert_received {:broadcast, %SkillEffect{skill_id: 289, target_id: @target_id}}
    end

    test "a Rogue-linked target keeps its statuses and shows the effect before the failure" do
      :ok = Aesir.TestEtsSetup.setup_ets_tables(%{})
      arrange_player_target(party_id: 7, job_id: 17)
      stub(MapFlags, :versus?, fn "prontera" -> false end)
      storage = Aesir.ZoneServer.Mmo.StatusStorage
      :ok = storage.apply_status(:player, @target_id, :sc_spirit, val2: 456)
      :ok = storage.apply_status(:player, @target_id, :sc_blessing, val1: 10)

      assert {:failed, %PlayerState{}, :failed} =
               SaDispell.cast(party_caster(), {:unit, {:player, @target_id}}, 5, definition(),
                 rng: fn _range -> flunk("no roll is drawn") end
               )

      assert_received {:broadcast, %SkillEffect{skill_id: 289, target_id: @target_id, result: 1}}
      assert storage.has_status?(:player, @target_id, :sc_spirit)
      assert storage.has_status?(:player, @target_id, :sc_blessing)
    end

    test "fails when the roll fails" do
      reject(&Dispel.dispel/1)

      # 50 + 10*3 = 80: a roll of 81 is the first failure.
      assert {:failed, %PlayerState{}, :failed} =
               SaDispell.cast(caster(), {:unit, @target_id}, 3, definition(),
                 rng: fn 100 -> 81 end
               )
    end
  end
end
