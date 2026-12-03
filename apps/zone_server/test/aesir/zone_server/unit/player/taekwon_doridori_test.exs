defmodule Aesir.ZoneServer.Unit.Player.TaekwonDoridoriTest do
  @moduledoc """
  `/doridori`: which players it arms, how the armed bonus is spent on the next
  skill SP recovery, the Earth Scroll it starts with Happy Break, and that Earth
  Scroll's chance to keep an Earth Spike scroll at its claim.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Earthscroll
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.NaturalHealHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal
  alias Aesir.ZoneServer.Unit.Player.NaturalHeal.Timing
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context
  setup :verify_on_exit!

  @taekwon 4046
  @super_novice 23
  @star_gladiator 4047
  @swordman 1

  describe "arming" do
    test "a resting TaeKwon-family player and any Super Novice arm it; nobody else does" do
      for {job_id, rest?, armed?} <- [
            {@taekwon, true, true},
            {@taekwon, false, false},
            {@star_gladiator, true, true},
            {@super_novice, false, true},
            {@swordman, true, false}
          ] do
        state = session(player(job_id, taekwon_rest: rest?))

        {:noreply, state} = NaturalHealHandler.handle_doridori(state)

        assert state.regen_timing.doridori == armed?, "job #{job_id}, rest #{rest?}"
      end
    end
  end

  describe "spending it" do
    test "doubles only the first skill SP interval, however many the tick covers" do
      plan = plan(skill_sp: 10)
      armed = %Timing{doridori: true}

      assert {0, 30, timing} = NaturalHeal.tick(plan, armed, 20_000, roomy())
      refute timing.doridori

      assert {0, 10, _timing} = NaturalHeal.tick(plan, timing, 10_000, roomy())
    end

    test "waits while SP is full, and a repeated request still doubles once" do
      plan = plan(skill_sp: 10)
      armed = %Timing{doridori: true}

      assert {0, 0, waiting} = NaturalHeal.tick(plan, armed, 10_000, %{roomy() | sp: 1_000})
      assert waiting.doridori

      {:noreply, state} = NaturalHealHandler.handle_doridori(session(player(@super_novice)))
      {:noreply, state} = NaturalHealHandler.handle_doridori(state)

      assert {0, 20, timing} = NaturalHeal.tick(plan, state.regen_timing, 10_000, roomy())
      assert {0, 10, _timing} = NaturalHeal.tick(plan, timing, 10_000, roomy())
    end

    test "a resting TaeKwon spends it on its zero skill SP and starts Earth Scroll" do
      player = player(@taekwon, taekwon_rest: true, action_state: :sitting, skills: %{423 => 7})
      register(player)
      stub(CharacterPersistence, :update_stats, fn _id, _changes, _opts -> :ok end)

      timing = %Timing{doridori: true, skill_sp_acc: 9_500, hp_last_ms: 0, sp_last_ms: 0}
      state = %{session(player) | regen_timing: timing}
      before = System.monotonic_time(:millisecond)

      {:noreply, state} = NaturalHealHandler.handle_tick(state, 500)

      refute state.regen_timing.doridori

      assert %StatusEntry{val1: 7, expires_at: expires_at} =
               StatusStorage.get_status(:player, player.character_id, :sc_earthscroll)

      assert expires_at >= before + 1_800_000
    end

    test "without Happy Break it starts no Earth Scroll" do
      player = player(@super_novice, skills: %{})
      register(player)
      stub(CharacterPersistence, :update_stats, fn _id, _changes, _opts -> :ok end)

      timing = %Timing{doridori: true, skill_sp_acc: 9_500, hp_last_ms: 0, sp_last_ms: 0}
      state = %{session(player) | regen_timing: timing}

      {:noreply, _state} = NaturalHealHandler.handle_tick(state, 500)

      refute StatusStorage.has_status?(:player, player.character_id, :sc_earthscroll)
    end
  end

  describe "Earth Scroll" do
    test "keeps an Earth Spike scroll when the 0-99 roll beats 11 - level" do
      id = 9_100
      apply_scroll(id, 10)

      # Level 10 keeps on a roll of 2 or more and spends on 0 or 1.
      assert Earthscroll.spares_item?(id, 90, fn 100 -> 3 end)
      refute Earthscroll.spares_item?(id, 90, fn 100 -> 2 end)

      apply_scroll(id, 1)
      assert Earthscroll.spares_item?(id, 90, fn 100 -> 12 end)
      refute Earthscroll.spares_item?(id, 90, fn 100 -> 11 end)
    end

    test "rolls for no other skill and without the status" do
      apply_scroll(9_101, 10)

      refute Earthscroll.spares_item?(9_101, 19, fn _ -> flunk("rolled") end)
      refute Earthscroll.spares_item?(9_102, 90, fn _ -> flunk("rolled") end)
    end

    test "earth scroll spares an Earth Spike item at claim only" do
      # Seed 1 draws 29 (a 28 roll keeps the scroll at level 10); seed 107 draws 1
      # (a 0 roll spends it). The status stays for the next scroll either way.
      stub(InventoryOps, :remove, fn _id, inventory, 0, 1 ->
        send(self(), :removed)
        {:ok, inventory, nil}
      end)

      for {seed, kept?} <- [{1, true}, {107, false}] do
        state = scroll_cast(90)
        apply_scroll(state.game_state.character_id, 10)

        :rand.seed(:exsss, {seed, 0, 0})
        claim_once(state, 90)

        assert_received_removal(not kept?)
        assert StatusStorage.has_status?(:player, state.game_state.character_id, :sc_earthscroll)
      end
    end

    test "a held scroll keeps no item of another item skill" do
      state = scroll_cast(19)
      apply_scroll(state.game_state.character_id, 10)

      expect(InventoryOps, :remove, fn _id, inventory, 0, 1 -> {:ok, inventory, nil} end)

      claim_once(state, 19)
    end

    test "a rental scroll is claimed without being removed" do
      state = scroll_cast(19)
      rental = %InventoryItem{nameid: 686, amount: 1, expire_time: ~N[2030-01-01 00:00:00]}
      state = put_in(state.game_state.inventory, %{0 => rental})

      reject(&InventoryOps.remove/4)

      claim_once(state, 19)
    end
  end

  defp assert_received_removal(true), do: assert_received(:removed)
  defp assert_received_removal(false), do: refute_received(:removed)

  defp claim_once(state, skill_id) do
    stub(Interpreter, :begin_item_cast, fn gs, ^skill_id, 3, {:unit, 2000}, claim, false ->
      assert {:ok, _caster} = claim.(gs)
      {:error, :invalid_target, gs, :before_start}
    end)

    stub(UnitRegistry, :update_unit_state, fn :player, _id, _state -> :ok end)
    stub(Broadcast, :to_player, fn _id, _packet -> :ok end)

    {:noreply, _state} = SkillHandler.handle_use_skill(state, skill_id, 3, 2000)
  end

  defp scroll_cast(skill_id) do
    player =
      build(:player_state,
        stats: %{current_state: %{hp: 100, sp: 100}},
        inventory: %{0 => %InventoryItem{nameid: 686, amount: 1}}
      )

    %{
      session(player)
      | pending_item_skill: %{
          skill_id: skill_id,
          level: 3,
          keep_requirement?: false,
          item_index: 0,
          item_nameid: 686
        }
    }
  end

  defp apply_scroll(id, level) do
    :ok = StatusStorage.apply_status(:player, id, :sc_earthscroll, val1: level, duration: 60_000)
  end

  defp player(job_id, attrs \\ []) do
    {skills, attrs} = Keyword.pop(attrs, :skills, %{})

    build(
      :player_state,
      Map.merge(
        %{
          stats: %{
            current_state: %{hp: 100, sp: 10},
            combat_stats: %CombatStats{},
            progression: %{job_id: job_id, learned_skills: skills}
          }
        },
        Map.new(attrs)
      )
    )
  end

  defp session(%PlayerState{} = player), do: build(:session_state, game_state: player)

  defp register(player) do
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
  end

  defp roomy, do: %{hp: 100, sp: 100, max_hp: 1_000, max_sp: 1_000}

  defp plan(opts) do
    NaturalHeal.plan(%NaturalHeal.Inputs{
      stats: build(:player_state).stats,
      modifiers: %{no_natural_hp_regen: true, no_natural_sp_regen: true},
      passive_regen: %{
        skill_hp_regen: 0,
        skill_sp_regen: Keyword.fetch!(opts, :skill_sp),
        allow_while_moving: false
      },
      sitting_regen: %{sitting_hp_regen: 0, sitting_sp_regen: 0},
      no_regen_mask: 0,
      sitting?: false,
      walking?: false,
      overweight?: false,
      castle_bonus?: false,
      blocked?: false,
      tension_relax?: false
    })
  end
end
