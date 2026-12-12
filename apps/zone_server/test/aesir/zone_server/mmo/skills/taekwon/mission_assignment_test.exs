defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.MissionAssignmentTest do
  @moduledoc """
  Taekwon Mission (TK_MISSION): the keep-or-draw choice, who loads and who may
  cast a Mission, both modes' cast time, and what a cast stores, spends and
  tells its holder, in order.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillEffect
  alias Aesir.Net.TaekwonMissionInfo
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Fame.Store
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @taekwon 4046
  @baby_taekwon 4225
  @star_gladiator 4047
  @soul_linker 4049
  @baby_soul_linker 4227
  @star_emperor 4239
  @novice 0
  @poring 1002
  @lunatic 1063

  describe "the keep-or-draw choice" do
    test "no target draws one at no kills, without a roll" do
      no_roll = fn -> flunk("rolled") end

      assert TaekwonMission.assign(%TaekwonMission{}, no_roll, fn -> @poring end) ==
               {:assigned, %TaekwonMission{mob_id: @poring, count: 0}}
    end

    test "a target with kills is kept without a roll or a draw" do
      held = %TaekwonMission{mob_id: @poring, count: 1}

      assert TaekwonMission.assign(held, fn -> flunk("rolled") end, fn -> flunk("drew") end) ==
               {:refused, held}
    end

    test "a target without kills is redrawn on a roll of 0 in 0..99 only" do
      held = %TaekwonMission{mob_id: @poring}

      assert TaekwonMission.assign(held, fn -> 0 end, fn -> @lunatic end) ==
               {:assigned, %TaekwonMission{mob_id: @lunatic}}

      for roll <- [1, 99] do
        assert TaekwonMission.assign(held, fn -> roll end, fn -> flunk("drew") end) ==
                 {:refused, held}
      end
    end

    test "a draw with no monster changes nothing" do
      assert TaekwonMission.assign(%TaekwonMission{}, fn -> 0 end, fn -> 0 end) == :unavailable

      assert TaekwonMission.assign(%TaekwonMission{mob_id: @poring}, fn -> 0 end, fn -> 0 end) ==
               :unavailable
    end
  end

  describe "classes" do
    test "the TaeKwon lineage loads its stored Mission; any other class loads none" do
      for class <- [@taekwon, @baby_taekwon, @star_gladiator, @baby_soul_linker, @star_emperor] do
        character = %Character{
          class: class,
          taekwon_mission_mob_id: @poring,
          taekwon_mission_count: 7
        }

        assert TaekwonMission.load(character) == %TaekwonMission{mob_id: @poring, count: 7}
      end

      character = %Character{
        class: @novice,
        taekwon_mission_mob_id: @poring,
        taekwon_mission_count: 7
      }

      assert TaekwonMission.load(character) == %TaekwonMission{}
    end

    test "a TaeKwon starts the cast; a later class is refused before paying" do
      assert {:casting, _caster, _info} = Interpreter.begin_cast(holder(@taekwon), 493, 1, :self)

      for class <- [@star_gladiator, @soul_linker] do
        assert {:error, :skill_failed} = Interpreter.begin_cast(holder(class), 493, 1, :self)
      end
    end

    @tag game_mode: :renewal
    test "a Baby TaeKwon starts the cast" do
      assert {:casting, _caster, _info} =
               Interpreter.begin_cast(holder(@baby_taekwon), 493, 1, :self)
    end

    @tag game_mode: :renewal
    test "renewal casts 1 s of fixed time" do
      assert {:casting, _caster, %{fixed: 1_000, total: 1_000}} =
               Interpreter.begin_cast(holder(@taekwon), 493, 1, :self)
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal casts 1 s scaled by DEX" do
      # 1000 * (150 - 2 DEX) / 150, DEX 1 plus the job level 10 bonus, truncated.
      assert {:casting, _caster, %{fixed: 0, total: 986}} =
               Interpreter.begin_cast(holder(@taekwon), 493, 1, :self)
    end
  end

  describe "the cast" do
    setup do
      stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)
      :ok
    end

    test "a drawn target is stored, then told to its holder before the skill shows" do
      stub(SummonGroups, :pick_mission, fn :assignment -> @poring end)
      player = holder(@taekwon)
      character_id = player.character_id
      expect(Store, :persist_mission_target, fn ^character_id, @poring -> :ok end)

      done = cast(player)

      assert done.taekwon_mission == %TaekwonMission{mob_id: @poring, count: 0}
      assert done.pending_taekwon_mission_info == nil
      assert done.stats.current_state.sp == player.stats.current_state.sp - 10

      assert [%TaekwonMissionInfo{mob_id: @poring, mob_name: name, count: 0}, %SkillEffect{}] =
               packets([TaekwonMissionInfo, SkillEffect, SkillCastFailed])

      assert name != ""
    end

    test "a kept target is told, then the skill fails, with the SP spent and nothing drawn" do
      reject(&SummonGroups.pick_mission/1)
      reject(&Store.persist_mission_target/2)
      held = %TaekwonMission{mob_id: @lunatic, count: 3}
      player = %{holder(@taekwon) | taekwon_mission: held}

      done = cast(player)

      assert done.taekwon_mission == held
      assert done.stats.current_state.sp == player.stats.current_state.sp - 10

      assert [%TaekwonMissionInfo{mob_id: @lunatic, count: 3}, %SkillCastFailed{skill_id: 493}] =
               packets([TaekwonMissionInfo, SkillEffect, SkillCastFailed])
    end

    test "an empty draw or a failed store fails, keeps the mission and tells nothing" do
      held = %TaekwonMission{mob_id: @lunatic}

      stub(SummonGroups, :pick_mission, fn :assignment -> 0 end)
      empty = cast(holder(@taekwon))
      assert empty.taekwon_mission == %TaekwonMission{}
      assert [%SkillCastFailed{}] = packets([TaekwonMissionInfo, SkillEffect, SkillCastFailed])

      stub(SummonGroups, :pick_mission, fn :assignment -> @poring end)
      stub(Store, :persist_mission_target, fn _id, @poring -> {:error, :unavailable} end)
      player = %{holder(@taekwon) | taekwon_mission: %{held | mob_id: 0}}

      ExUnit.CaptureLog.capture_log(fn ->
        failed = cast(player)
        assert failed.taekwon_mission == player.taekwon_mission
        assert failed.stats.current_state.sp == player.stats.current_state.sp - 10
      end)

      assert [%SkillCastFailed{}] = packets([TaekwonMissionInfo, SkillEffect, SkillCastFailed])
    end
  end

  defp cast(player) do
    session = build(:session_state, game_state: player)
    {:noreply, casting} = SkillHandler.handle_use_skill(session, 493, 1, player.character_id)

    {:noreply, done} =
      SkillHandler.handle_cast_complete(casting, casting.game_state.casting.token)

    done.game_state
  end

  # The packets of the given kinds the holder received, in wire order: the
  # session writes its own packets while it handles the cast, and forwards the
  # broadcasts it receives (its own skill effect included) only afterwards.
  defp packets(kinds), do: sent(kinds) ++ forwarded(kinds)

  defp sent(kinds) do
    receive do
      {:send, _channel, {_tag, %kind{} = packet}} -> keep(packet, kind, kinds, &sent/1)
    after
      0 -> []
    end
  end

  defp forwarded(kinds) do
    receive do
      {:"$gen_cast", {:send_packet, %kind{} = packet}} -> keep(packet, kind, kinds, &forwarded/1)
    after
      0 -> []
    end
  end

  defp keep(packet, kind, kinds, next) do
    if kind in kinds, do: [packet | next.(kinds)], else: next.(kinds)
  end

  defp holder(job_id) do
    player =
      build(:player_state,
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          base_stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
          progression: %{
            base_level: 50,
            job_level: 10,
            job_id: job_id,
            learned_skills: %{493 => 1}
          }
        }
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
