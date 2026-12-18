defmodule Aesir.ZoneServer.Mmo.Skills.SkillEffectHandlerSettledTest do
  @moduledoc """
  The no-damage effects of the casts whose result is settled after the skill
  returned (the Homunculus lifecycle, Potion Pitcher, Absorb Spirit Sphere,
  Cast Cancel), or that show themselves before they fail (Twilight Alchemy),
  and of Ki Translation, which shows nothing.
  """
  use ExUnit.Case, async: false
  import Mimic
  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.CastCancel
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.ItemManagement.ScriptCompiler
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmPotionpitcher
  alias Aesir.ZoneServer.Mmo.Skills.Alchemist.AmTwilight1
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.LifecycleSkillHandler
  alias Aesir.ZoneServer.Unit.Homunculus.StateCommit, as: HomunculusStateCommit
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.SkillHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Phoenix.PubSub

  @id 1000

  # Other suites redefine the shared compiled item scripts with fixtures; the
  # throw reads the real potion scripts.
  setup_all do
    ScriptCompiler.compile_all!()
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet, _opts ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(Broadcast, :to_player, fn @id, packet -> send(test_pid, {:to_player, packet}) end)
    stub(Calculator, :calculate_stats, fn stats, @id, _equipped -> stats end)
    stub(UnitRegistry, :update_unit_state, fn :player, @id, _state -> :ok end)
    stub(StatusSync, :send_stat_updates, fn _conn, _stats -> :ok end)
    stub(CharacterPersistence, :update_character, fn @id, _attrs, _opts -> {:ok, %{}} end)
    :ok
  end

  describe "Potion Pitcher" do
    test "Potion Pitcher shows its own effect, then Heal's number with no source" do
      roll = seeded_roll({1, 2, 3}, 45, 65)
      # (roll * 150 / 100) for Potion Pitcher 5, then VIT 1 (+2%).
      hp = roll |> Kernel.*(150) |> div(100) |> Kernel.*(102) |> div(100)

      assert {:noreply, _thrown} = throw_potion(pitcher(501), 1, &{:ok, &1})
      assert effects() == [{231, 1, @id, @id, 1}, {28, hp, 0, @id, 1}]

      sp_roll = seeded_roll({1, 2, 3}, 40, 60)
      # INT 2 (1 base, 1 Alchemist job bonus) gives +4%.
      sp = sp_roll |> Kernel.*(150) |> div(100) |> Kernel.*(104) |> div(100)

      assert {:noreply, _thrown} = throw_potion(pitcher(505), 5, &{:ok, &1})
      assert effects() == [{231, 5, @id, @id, 1}, {9, sp, 0, @id, 1}]

      :ok = StatusStorage.apply_status(:player, @id, :sc_norecover_state)

      assert {:noreply, _thrown} = throw_potion(pitcher(501), 1, &{:ok, &1})
      assert effects() == [{231, 1, @id, @id, 1}, {28, 0, 0, @id, 1}]
    end

    @tag game_mode: :renewal
    test "renewal: the SP number is shown before Asura recovery cancels it" do
      :ok = StatusStorage.apply_status(:player, @id, :sc_extremityfist)
      :ok = PubSub.subscribe(Aesir.PubSub, "player:#{@id}")
      roll = seeded_roll({1, 2, 3}, 40, 60)
      sp = roll |> Kernel.*(150) |> div(100) |> Kernel.*(104) |> div(100)

      assert {:noreply, _thrown} = throw_potion(pitcher(505), 5, &{:ok, &1})
      assert effects() == [{231, 5, @id, @id, 1}, {9, sp, 0, @id, 1}]
      assert_received {:combat, {:apply_heal, {:potion, 0, 0}, @id}}
    end

    @tag :capture_log
    test "a throw whose potion fails to settle shows nothing and reports the failure" do
      assert {:noreply, _failed} =
               throw_potion(pitcher(501), 1, fn _inventory -> {:error, :unavailable} end)

      assert effects() == []
      assert_received {:to_player, %SkillCastFailed{skill_id: 231}}
    end
  end

  describe "Homunculus lifecycle" do
    @tag :capture_log
    test "Call Homunculus shows nothing on success and reports a failure when the call fails" do
      state = session(%{243 => 1})
      game_state = state.game_state
      descriptor = deferred({:homunculus_lifecycle, :call}, 243)
      homunculus = build(:homunculus_state, owner_character_id: @id)

      stub(Interpreter, :begin_cast, fn ^game_state, 243, 1, :self ->
        {:deferred, game_state, descriptor}
      end)

      stub(Interpreter, :settle_deferred, fn ^game_state, ^descriptor -> {:ok, game_state} end)

      expect(LifecycleSkillHandler, :settle, fn _session, charged, :call, nil ->
        {:ok, charged, homunculus, state.homunculus_runtime, nil, 77}
      end)

      stub(HomunculusStateCommit, :activate_claimed, fn session, _homunculus, 77 -> session end)

      assert {:noreply, _called} = SkillHandler.handle_use_skill(state, 243, 1, @id)
      assert effects() == []
      refute_received {:to_player, %SkillCastFailed{}}

      expect(LifecycleSkillHandler, :settle, fn _session, _charged, :call, nil ->
        {:error, :no_companion}
      end)

      assert {:noreply, _failed} = SkillHandler.handle_use_skill(state, 243, 1, @id)
      assert effects() == []
      assert_received {:to_player, %SkillCastFailed{skill_id: 243}}
    end

    test "Vaporize shows itself once the rest went through" do
      state = session(%{244 => 1})
      game_state = state.game_state
      descriptor = deferred({:homunculus_lifecycle, :rest}, 244)
      homunculus = build(:homunculus_state, owner_character_id: @id)

      expect(Interpreter, :begin_cast, fn ^game_state, 244, 1, :self ->
        {:deferred, game_state, descriptor}
      end)

      expect(Interpreter, :settle_deferred, fn ^game_state, ^descriptor -> {:ok, game_state} end)

      expect(LifecycleSkillHandler, :settle, fn _session, charged, :rest, nil ->
        {:ok, charged, homunculus, state.homunculus_runtime, nil, nil}
      end)

      stub(HomunculusStateCommit, :commit, fn session, _homunculus -> session end)

      assert {:noreply, _rested} = SkillHandler.handle_use_skill(state, 244, 1, @id)
      assert effects() == [{244, 1, @id, @id, 1}]
    end
  end

  test "Absorb Spirits shows whether anything was absorbed" do
    state = session(%{262 => 1})
    game_state = state.game_state

    for {reward, result} <- [{14, 1}, {0, 0}] do
      descriptor = deferred({:absorb_local, reward}, 262)

      expect(Interpreter, :begin_cast, fn ^game_state, 262, 1, :self ->
        {:deferred, game_state, descriptor}
      end)

      expect(Interpreter, :settle_deferred, fn ^game_state, ^descriptor -> {:ok, game_state} end)

      assert {:noreply, _settled} = SkillHandler.handle_use_skill(state, 262, 1, @id)
      assert effects() == [{262, 1, @id, @id, result}]
    end
  end

  test "Twilight Alchemy shows its effect before the batch failure is reported" do
    caster = player(%{})

    assert {:failed, _caster, :skill_failed, :after_effect} =
             AmTwilight1.cast(caster, :self, 1, AmTwilight1.definition())

    assert effects() == [{496, 1, @id, @id, 1}]
  end

  test "Ki Translation shows nothing" do
    state = session(%{1015 => 1})
    game_state = state.game_state

    expect(Interpreter, :begin_cast, fn ^game_state, 1015, 1, :self -> {:instant, game_state} end)

    assert {:noreply, _cast} = SkillHandler.handle_use_skill(state, 1015, 1, @id)
    assert effects() == []
  end

  test "Cast Cancel shows what the reference sends" do
    state = casting_session()

    assert {:noreply, _cancelled} = SkillHandler.handle_use_skill(state, 275, 3, @id)

    assert [
             %SkillEffect{skill_id: 275, level: 3, src_id: @id, target_id: @id, result: 1},
             %CastCancel{gid: @id}
           ] = Enum.filter(packets(), &(is_struct(&1, SkillEffect) or is_struct(&1, CastCancel)))
  end

  defp throw_potion(thrower, level, persist) do
    {:ok, definition} = Catalog.by_id(231)

    stub(Interpreter, :begin_cast, fn caster, 231, ^level, target ->
      {:deferred, thrown, effect} = AmPotionpitcher.cast(caster, target, level, definition)
      {:deferred, thrown, %{deferred(effect, 231) | level: level, target: target}}
    end)

    stub(Interpreter, :settle_deferred, fn charged, _descriptor -> {:ok, charged} end)
    stub(InventoryOps, :apply_change, fn @id, _old, new, _change -> persist.(new) end)

    state = %SessionState{connection_pid: self(), game_state: thrower}
    SkillHandler.handle_use_skill(state, 231, level, @id)
  end

  defp pitcher(item_id) do
    state = player(%{231 => 5})
    :ok = UnitRegistry.register_unit(:player, @id, PlayerState, state, self())
    :ok = SpatialIndex.add_unit(:player, @id, 150, 150, "prontera")

    %{
      state
      | inventory: %{0 => %InventoryItem{nameid: item_id, amount: 2, equip: 0}},
        pending_inventory_persist: []
    }
  end

  defp player(learned) do
    state =
      PlayerState.new(%Character{
        id: @id,
        account_id: @id,
        name: "Settled",
        class: 18,
        sex: "M",
        last_map: "prontera",
        last_x: 150,
        last_y: 150,
        base_level: 50,
        hp: 100,
        sp: 100
      })

    stats =
      state.stats
      |> put_in([Access.key!(:progression), Access.key!(:learned_skills)], learned)
      |> put_in([Access.key!(:base_stats), Access.key!(:vit)], 1)
      |> put_in([Access.key!(:base_stats), Access.key!(:int)], 1)
      |> put_in([Access.key!(:base_stats), Access.key!(:dex)], 1)
      |> put_in([Access.key!(:current_state), Access.key!(:sp)], 300)
      |> put_in([Access.key!(:derived_stats), Access.key!(:max_sp)], 300)

    %{state | stats: stats}
  end

  defp session(learned), do: %SessionState{connection_pid: self(), game_state: player(learned)}

  defp casting_session do
    state = session(%{29 => 10, 275 => 5})
    now = System.monotonic_time(:millisecond)
    token = make_ref()

    context = %{
      skill_id: 29,
      skill_level: 1,
      target: :self,
      element: :neutral,
      started_at: now,
      fixed_until: now - 100,
      total_until: now + 60_000,
      timer_ref: Process.send_after(self(), {:cast_complete, token}, 60_000),
      token: token,
      interruptible: true,
      combat_target_id: nil
    }

    {:ok, casting} = PlayerState.transition_to(state.game_state, :casting, context)
    %{state | game_state: casting}
  end

  defp deferred(effect, skill_id) do
    %Interpreter.Deferred{
      effect: effect,
      cost: %Cost{},
      zeny: 0,
      skill_id: skill_id,
      level: 1,
      target: :self
    }
  end

  defp seeded_roll(seed, minimum, maximum) do
    :rand.seed(:exsss, seed)
    roll = minimum + :rand.uniform(maximum - minimum + 1) - 1
    :rand.seed(:exsss, seed)
    roll
  end

  defp packets do
    receive do
      {:packet, packet} -> [packet | packets()]
    after
      0 -> []
    end
  end

  defp effects do
    for %SkillEffect{} = effect <- packets(),
        do: {effect.skill_id, effect.level, effect.src_id, effect.target_id, effect.result}
  end
end
