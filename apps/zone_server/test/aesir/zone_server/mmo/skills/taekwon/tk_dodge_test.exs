defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkDodgeTest do
  @moduledoc """
  Tumbling (TK_DODGE): which hits the stance can block, its roll, its place in
  the damage stage, the holder's side of a block, and the Flying Kick window
  the block arms.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.Net.SkillList
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageInputs
  alias Aesir.ZoneServer.Mmo.Combat.SplashTargets
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo, as: Combo
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Npc.NpcEarthquake
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  @attacker {:mob, 9_100}
  @long %{dmg_type: :physical, is_short: false, skill_id: nil, attacker: @attacker}
  @short %{@long | is_short: true}
  @earthquake %{dmg_type: :magic, is_short: false, skill_id: 653, attacker: @attacker}

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:area, packet})
      :ok
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
      send(test_pid, {:area, packet})
      :ok
    end)

    :ok
  end

  describe "the block" do
    test "stops a long-range hit when the roll is at most 20" do
      holder = holder()

      seed_roll(20)
      assert {0, :hit} = Interpreter.absorb_hit(:player, holder.character_id, 100, @long)

      seed_roll(21)
      assert {100, :hit} = Interpreter.absorb_hit(:player, holder.character_id, 100, @long)
    end

    test "stops a short-range hit only while the holder runs under Spurt" do
      holder = holder()

      seed_roll(1)
      assert {100, :hit} = Interpreter.absorb_hit(:player, holder.character_id, 100, @short)

      :ok = StatusStorage.apply_status(:player, holder.character_id, :sc_spurt, val1: 7)
      seed_roll(1)
      assert {0, :hit} = Interpreter.absorb_hit(:player, holder.character_id, 100, @short)
    end

    test "stops an Earthquake strike only when it is its field's first" do
      holder = holder()

      seed_roll(1)
      assert {100, :hit} = Interpreter.absorb_hit(:player, holder.character_id, 100, @earthquake)

      seed_roll(1)

      assert {0, :hit} =
               Interpreter.absorb_hit(
                 :player,
                 holder.character_id,
                 100,
                 Map.put(@earthquake, :earthquake_flag?, true)
               )
    end

    test "only an Earthquake field's first strike carries the flag" do
      test_pid = self()
      caster = %{unit_id: 5_002, unit_type: :mob, map_name: "prontera"}
      stub(Combat, :resolve_combatant, fn :mob, 5_002 -> {:ok, caster} end)
      stub(DamageInputs, :non_player_base_attack, fn ^caster, _opts -> {:ok, 1_000} end)
      stub(SplashTargets, :select, fn _map, _cell, _reach, ^caster -> [{:player, 42}] end)

      stub(Combat, :apply_skill_unit_damage, fn ^caster, _type, id, 653, _lv, _el, _r, opts ->
        send(test_pid, {:strike, id, opts[:earthquake_flag]})
        :ok
      end)

      group = %Group{
        group_id: 1,
        skill_id: 653,
        skill_name: :npc_earthquake,
        level: 1,
        caster_id: 5_002,
        caster_type: :mob,
        map_name: "prontera",
        center: {200, 200},
        cells: [{200, 200}],
        interval: 300,
        state: %{}
      }

      {:ok, group} = NpcEarthquake.on_unit_hit(group, {200, 200}, {:player, 42}, 0)
      {:ok, _group} = NpcEarthquake.on_unit_hit(group, {200, 200}, {:player, 43}, 300)

      assert_received {:strike, 42, true}
      assert_received {:strike, 43, false}
    end

    test "rolls after Parrying and before the Cicada step" do
      stages = Interpreter.absorb_stages()
      at = &Enum.find_index(stages, fn id -> id == &1 end)

      assert at.(:sc_parrying) + 1 == at.(:sc_dodge)
      assert at.(:sc_dodge) < at.(:sc_utsusemi)
    end

    test "shows Tumbling and hands the block to the holder's session" do
      holder = holder()
      seed_roll(1)

      Interpreter.absorb_hit(:player, holder.character_id, 100, @long)

      id = holder.character_id
      assert_received {:area, %SkillEffect{skill_id: 420, src_id: ^id, target_id: ^id}}
      assert_received {:"$gen_cast", {:combat, {:tumble_block, @attacker, at}}}
      assert is_integer(at)
    end
  end

  describe "the holder's side" do
    test "a seated holder stands up through its sit owner" do
      seated = %{holder() | action_state: :sitting, attack_lock_until: 0}

      {:noreply, blocked} = HealthHandler.handle_tumble_block(@attacker, 1_000, session(seated))

      assert blocked.game_state.action_state == :idle
    end

    test "arms the window against the attacker without locking attacks, and the client's aim follows it" do
      player = holder()

      {:noreply, blocked} = HealthHandler.handle_tumble_block(@attacker, 1_000, session(player))

      assert %Combo{skill_id: 421, deadline: 3_000, duration: 2_000, target: @attacker} =
               blocked.game_state.taekwon_combo

      assert blocked.game_state.attack_lock_until == player.attack_lock_until
      assert_received {:send, _channel, {_tag, %SkillList{}}}

      %Combo{generation: generation} = blocked.game_state.taekwon_combo

      {:noreply, expired} =
        CombatActionHandler.handle_taekwon_combo_timeout(blocked, generation)

      assert expired.game_state.taekwon_combo == nil
      assert_received {:send, _channel, {_tag, %SkillList{}}}
    end

    test "a block passed on after a move arms what is left of its window, or nothing" do
      now = System.monotonic_time(:millisecond)

      block = fn time ->
        cast = {:combat, {:tumble_block, @attacker, time}}
        state = session(%{holder() | action_state: :sitting})
        {:noreply, blocked} = PlayerSession.handle_cast(cast, state)
        assert blocked.game_state.action_state == :idle
        blocked.game_state.taekwon_combo
      end

      assert block.({now - 300, node()}).deadline == now + 1_700
      # Nobody answers for that node's clock, so the window may be long over.
      assert block.({now, :"gone@127.0.0.1"}) == nil
    end

    test "a dead holder arms nothing" do
      dead = %{holder() | action_state: :dead}

      {:noreply, blocked} = HealthHandler.handle_tumble_block(@attacker, 1_000, session(dead))

      assert blocked.game_state.taekwon_combo == nil
    end
  end

  describe "the Flying Kick window" do
    test "a stale expiry leaves a newer window open" do
      player = holder()
      first = Combo.open_from_tumble(player, @attacker, 0)
      second = Combo.open_from_tumble(first, {:player, 77}, 0)

      assert Combo.expire(second, first.taekwon_combo.generation) == second
      assert Combo.tumble_armed?(second, 1_999)
      refute Combo.tumble_armed?(second, 2_000)
    end

    test "refuses a stance kick without closing, and aims Flying Kick at the attacker" do
      armed = Combo.open_from_tumble(holder(), @attacker, 0)

      assert {:self, ^armed, :refuse} = Combo.resolve_follow_up(armed, 413, :self, 55, 10)

      assert {{:unit, @attacker}, ^armed, :allow} =
               Combo.resolve_follow_up(armed, 421, {:unit, 55}, 55, 10)
    end

    test "a later skill ends the window and restores the client's aim" do
      armed = Combo.open_from_tumble(holder(), @attacker, 0)
      flush_skill_lists()

      ended = Combo.advance(armed, 28, 10)
      StateCommit.commit(session(armed), ended)

      assert ended.taekwon_combo == nil
      assert_received {:send, _channel, {_tag, %SkillList{}}}
    end
  end

  defp holder do
    player =
      build(:player_state,
        stats: %{
          combat_stats: %CombatStats{hit: 1},
          progression: %{base_level: 50, job_level: 50, learned_skills: %{420 => 1}}
        }
      )

    player = %{player | stats: Calculator.calculate_stats(player.stats, player.character_id)}
    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    :ok = StatusStorage.apply_status(:player, player.character_id, :sc_dodge, val1: 1)
    player
  end

  defp session(player), do: build(:session_state, game_state: player)

  # Seeds the process RNG so the next `:rand.uniform(100)` returns `value`.
  defp seed_roll(value) do
    seed =
      Enum.find(1..100_000, fn i ->
        :rand.seed(:exsss, {i, i, i})
        :rand.uniform(100) == value
      end)

    :rand.seed(:exsss, {seed, seed, seed})
  end

  defp flush_skill_lists do
    receive do
      {:send, _channel, {_tag, %SkillList{}}} -> flush_skill_lists()
    after
      0 -> :ok
    end
  end
end
