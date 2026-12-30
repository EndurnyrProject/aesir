defmodule Aesir.ZoneServer.Mmo.StatusEffect.CicadaTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.TestWait, only: [eventually: 1]

  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.Commons.InterServer.Schemas.OnlineUser
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.ActionRequest
  alias Aesir.Net.Respawn
  alias Aesir.Net.RespawnResult
  alias Aesir.TestMob
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.CombatTestHelper
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.AttackSpeed
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.MobManagement.PolymorphPool
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Cicada
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @map "prontera"
  @holder 9_410_310
  @cell {150, 150}

  setup do
    test_pid = self()
    stub(MapCache, :get, fn @map -> {:ok, :map} end)
    stub(Cell, :traversable?, fn @map, _x, _y -> true end)

    stub(SpecialEffect, :play, fn unit, effect, :area ->
      send(test_pid, {:effect, unit, effect})
      :ok
    end)

    :ok
  end

  test "Utsusemi lv5 evades a melee hit, keeps 2 charges and pushes 7 cells west from the attacker's cell" do
    mob = holder()
    apply!(:sc_utsusemi, 5)

    assert {0, _hit} = settle(melee())
    assert %MobState{x: 143, y: 150} = land_pushes(mob)
    assert %StatusEntry{val2: 2, val3: 7} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    assert_received {:effect, {:mob, @holder}, :stormkick4}
  end

  test "the Cicada step reserves the charge and leaves the effect, the push and the spend to the holder" do
    holder()
    apply!(:sc_utsusemi, 5)

    assert {0, {:evaded, %{utsusemi: %StatusEntry{val3: 7}, bunsinjyutsu: nil}}} =
             absorb(melee())

    assert %StatusEntry{val2: 3} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    refute_received {:effect, _, _}
    refute_received {:"$gen_cast", {:combat, _block}}
  end

  test "Utsusemi lv1 ends after one evasion, its reserved charge letting the next hit through" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {0, {:evaded, reservation}} = absorb(melee())
    assert {100, :hit} = absorb(melee())
    assert :ok = Cicada.spend(:mob, @holder, reservation)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
  end

  test "Utsusemi lv1 and Mirror Image lv3 each lose one charge to one hit, with one push" do
    mob = holder()
    apply!(:sc_utsusemi, 1)
    apply!(:sc_bunsinjyutsu, 3)

    assert {0, _hit} = settle(melee())
    assert %MobState{x: 143, y: 150} = land_pushes(mob)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_bunsinjyutsu)
  end

  test "Mirror Image alone evades without a push" do
    mob = holder()
    apply!(:sc_bunsinjyutsu, 1)

    assert {0, {:evaded, %{utsusemi: nil, bunsinjyutsu: %StatusEntry{}}}} = absorb(melee())
    StatusStorage.clear_unit_statuses(:mob, @holder)
    apply!(:sc_bunsinjyutsu, 1)
    assert {0, _hit} = settle(melee())
    assert %MobState{x: 150, y: 150} = land_pushes(mob)
    refute StatusStorage.has_status?(:mob, @holder, :sc_bunsinjyutsu)
    refute_received {:effect, _, _}
  end

  test "magic, plain misc and Bull's Eye pass and spend nothing" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {100, :hit} = absorb(%{dmg_type: :magic, skill_id: 19, proc: proc()})
    assert {100, :hit} = absorb(%{dmg_type: :misc, skill_id: 47, proc: proc()})
    assert {100, :hit} = absorb(%{melee() | skill_id: 503})
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
  end

  @tag game_mode: :pre_renewal
  test "pre-renewal Cart Termination passes" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {100, :hit} = absorb(%{melee() | skill_id: 485})
  end

  @tag game_mode: :renewal
  test "renewal Sacrifice passes" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {100, :hit} = absorb(%{melee() | skill_id: 368})
  end

  test "a hit Kyrie Eleison absorbs spends no charge" do
    holder()
    apply!(:sc_utsusemi, 1)
    :ok = Interpreter.apply_status(:mob, @holder, :sc_kyrie, val1: 10, val2: 1_000, val3: 10)

    assert {0, :hit} = absorb(melee())
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
  end

  test "a hit Guard stops spends no charge" do
    holder()
    apply!(:sc_utsusemi, 1)
    apply!(:sc_autoguard, 1)
    :rand.seed(:exsss, {123, 124, 125})

    assert {0, :miss} = absorb(melee())
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
  end

  test "a hit Parrying stops spends no charge" do
    holder()
    apply!(:sc_utsusemi, 1)
    :ok = StatusStorage.apply_status(:mob, @holder, :sc_parrying, val1: 1)
    :rand.seed(:exsss, {123, 124, 125})

    assert {0, :hit} = absorb(melee())
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
  end

  test "concurrent attackers against one charge produce exactly one evasion" do
    holder()
    apply!(:sc_utsusemi, 1)

    results =
      1..20
      |> Enum.map(fn _ -> Task.async(fn -> absorb(melee()) end) end)
      |> Task.await_many()

    assert Enum.count(results, &match?({0, {:evaded, _reservation}}, &1)) == 1
    assert Enum.count(results, &(&1 == {100, :hit})) == 19
  end

  test "a hit arriving between another hit's two charge reservations waits, so the last charges evade one hit" do
    holder()
    apply!(:sc_utsusemi, 1)
    apply!(:sc_bunsinjyutsu, 1)
    pause_after_utsusemi_reserved()

    first = Task.async(fn -> absorb(melee()) end)
    assert_receive {:spent, first_pid}
    second = Task.async(fn -> absorb(melee()) end)
    second_early = Task.yield(second, 200)
    send(first_pid, :resume)

    results = [Task.await(first), finished(second_early, second)]

    assert [
             {0,
              {:evaded, %{utsusemi: %StatusEntry{}, bunsinjyutsu: %StatusEntry{}} = reservation}},
             {100, :hit}
           ] =
             Enum.sort(results)

    assert :ok = Cicada.spend(:mob, @holder, reservation)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    refute StatusStorage.has_status?(:mob, @holder, :sc_bunsinjyutsu)
  end

  test "a recast arriving between a hit's two charge reservations waits, so the hit spends only what was held before" do
    holder()
    apply!(:sc_utsusemi, 1)
    pause_after_utsusemi_reserved()

    hit = Task.async(fn -> absorb(melee()) end)
    assert_receive {:spent, hit_pid}

    recast =
      Task.async(fn ->
        apply!(:sc_utsusemi, 5)
        apply!(:sc_bunsinjyutsu, 3)
      end)

    recast_early = Task.yield(recast, 200)
    send(hit_pid, :resume)

    assert {0, {:evaded, %{utsusemi: %StatusEntry{}, bunsinjyutsu: nil} = reservation}} =
             Task.await(hit)

    assert finished(recast_early, recast) == :ok
    assert :ok = Cicada.spend(:mob, @holder, reservation)
    assert %StatusEntry{val2: 3} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    assert %StatusEntry{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_bunsinjyutsu)
  end

  test "pushes from two attackers land one after the other, the second from the first landing" do
    mob = holder()
    apply!(:sc_utsusemi, 5)

    results = [settle(melee()), settle(%{melee() | proc: proc({155, 150})})]

    assert %MobState{x: 136, y: 150} = land_pushes(mob)
    assert [{0, _first}, {0, _second}] = results
  end

  test "a push queued before the holder left the map is dropped" do
    mob = holder()
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(melee())

    assert %MobState{map_name: "geffen", x: 150, y: 150} =
             land_pushes(%{mob | map_name: "geffen"})
  end

  test "a push queued before a same-map teleport is dropped" do
    mob = holder()
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(melee())

    teleported = MobState.advance_deferred_epoch(%{mob | x: 160, y: 160})
    assert %MobState{x: 160, y: 160} = land_pushes(teleported)
  end

  test "a player's push queued before its warp within the map is dropped" do
    warped = build(:session_state, game_state: build(:player_state, deferred_epoch: 1))
    push = {:movement, {:blow, {@map, 0}, @cell, 7, []}}

    assert PlayerSession.handle_cast(push, warped) == {:noreply, warped}
  end

  test "a player's push arriving while its map load is pending is dropped" do
    {x, y} = @cell

    loading =
      build(:session_state,
        game_state: build(:player_state, map_name: @map, x: x, y: y, pending_map_load: :warp)
      )

    push = {:movement, {:blow, {@map, 0}, {155, 150}, 7, []}}

    assert PlayerSession.handle_cast(push, loading) == {:noreply, loading}
  end

  test "a homunculus holder is pushed 7 cells through its owner's session" do
    {x, y} = @cell

    homunculus =
      build(:homunculus_state,
        lifecycle: :active,
        hp: 50,
        max_hp: 100,
        world_gid: @holder,
        map_name: @map,
        x: x,
        y: y
      )

    :ok = UnitRegistry.register_unit(:homunculus, @holder, HomunculusState, homunculus, self())
    :ok = SpatialIndex.add_unit(:homunculus, @holder, x, y, @map)

    :ok =
      StatusStorage.apply_status(:homunculus, @holder, :sc_utsusemi, val1: 1, val2: 1, val3: 7)

    assert {0, _hit} =
             DamageApplication.prepare_unit_damage(:homunculus, @holder, 100, melee(), nil)

    assert_received {:"$gen_cast", {:homunculus, {:knockback, @holder, 150, 150, @map, 143, 150}}}
  end

  test "a dual-wield swing against 2 charges evades both hands as a miss and pushes twice, chained" do
    mob = holder()
    apply!(:sc_utsusemi, 3)

    assert {%HandedAttack{primary: %{damage: 0}, secondary: %{damage: 0}, stages: stages},
            _delivery} =
             DamageApplication.apply_weapon_swing(
               :mob,
               self(),
               @holder,
               swing(),
               swing_hit(mob),
               nil
             )

    assert %{hit_class: :miss, damage: 0} = stages
    assert %MobState{x: 136, y: 150} = land_pushes(mob)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
  end

  test "an infinite-defense holder's evaded contact is pushed once" do
    mob = holder()
    apply!(:sc_utsusemi, 3)
    hit = Map.put(swing_hit(mob), :infinite_defense, :plant)

    assert {%HandedAttack{primary: %{damage: 0}}, _delivery} =
             DamageApplication.apply_weapon_swing(:mob, self(), @holder, swing(), hit, nil)

    assert %MobState{x: 143, y: 150} = land_pushes(mob)
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
  end

  test "an evaded skill hit reports an unblocked miss" do
    mob = holder()
    apply!(:sc_utsusemi, 1)
    {x, y} = @cell
    attacker = build(:mob_state, instance_id: 5_311, map_name: @map, x: x, y: y)

    stub(TargetResolver, :resolve, fn {:mob, @holder} -> {:ok, self(), mob, :mob} end)
    stub(TargetResolver, :ensure_targetable, fn ^mob, :mob -> :ok end)
    stub(AttackValidator, :validate, fn _attacker, _target, _opts -> :ok end)
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, _packet -> :ok end)
    stub(MobSession, :apply_damage, fn _pid, _damage, _source, _metadata -> :ok end)

    stub(DamageCalculator, :calculate_damage, fn _attacker, _target, _opts ->
      {:ok, %{damage: 100, is_critical: false}}
    end)

    assert {:ok, %{hit?: false, blocked?: false, damage: 0}} =
             SkillAttack.execute_skill_attack(attacker, {:mob, @holder},
               skill_id: 7,
               skill_level: 1,
               ignore_flee: true,
               report_hit: true
             )

    land_pushes(mob)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
  end

  test "a hit without an equipment-proc spec evades and spends without a push" do
    mob = holder()
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(Map.delete(melee(), :proc))
    assert %MobState{x: 150, y: 150} = land_pushes(mob)
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
  end

  test "a knockback-immune holder evades without moving" do
    mob = holder([:knockback_immune])
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(melee())
    assert %MobState{x: 150, y: 150} = land_pushes(mob)
  end

  describe "the off-hand after a player block" do
    for {weapon, remaining} <- [dagger: 270, katar: 299] do
      test "the counter Kyrie absorbs the #{weapon} off-hand without another push" do
        {holder, attacker, hit} = player_block(73, 10)
        swing = calculated_swing(unquote(weapon), attacker, hit.proc.target)
        pending = start_swing(swing, hit)
        assert {:suspended, pid, token, _} = pending
        assert pid == self()
        refute_received {:combat, {:swing_resume, _}}

        holder = land_player_block(holder)
        assert holder.game_state.x == 157
        assert_received {:combat, {:swing_resume, ^token}}

        assert {%{primary: %{damage: 0}, secondary: %{damage: 0}}, :ok} =
                 DamageApplication.resume_swing(pending)

        assert_received {:"$gen_cast", {:unit, {:apply_damage, 0, _, _}} = delivery}
        {:noreply, holder} = PlayerSession.handle_cast(delivery, holder)
        assert holder.game_state.stats.current_state.hp == 30

        assert %StatusEntry{state: %{shield_hp: unquote(remaining), hits_remaining: 9}} =
                 StatusStorage.get_status(:player, @holder, :sc_kyrie)

        refute StatusStorage.has_status?(:player, @holder, :sc_utsusemi)
        refute_received {:"$gen_cast", {:combat, {:cicada_block, _}}}
      end
    end

    test "one successful counter recast protects the off-hand and both pushes spend the refreshed entry" do
      {holder, _attacker, hit} = player_block(531, 5)
      pending = start_swing(swing(), hit)
      holder = land_player_block(holder)
      assert holder.game_state.x == 157
      assert %StatusEntry{val2: 2} = StatusStorage.get_status(:player, @holder, :sc_utsusemi)
      assert_received {:combat, {:swing_resume, _}}
      stub(EquipProcDispatch, :when_hit_procs, fn _, _, _ -> [] end)

      assert {:suspended, _, token, _} = second = DamageApplication.resume_swing(pending)
      holder = land_player_block(holder)
      assert_received {:combat, {:swing_resume, ^token}}

      assert {%{primary: %{damage: 0}, secondary: %{damage: 0}}, :ok} =
               DamageApplication.resume_swing(second)

      assert holder.game_state.x == 164
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:player, @holder, :sc_utsusemi)
    end

    test "a stale block still spends and releases the off-hand without a counter cast or push" do
      {holder, _attacker, hit} = player_block(73, 10)
      {:suspended, _, token, _} = pending = start_swing(swing(), hit)
      stale = update_in(holder.game_state.deferred_epoch, &(&1 + 1))
      assert land_player_block(stale).game_state.x == 150
      assert_received {:combat, {:swing_resume, ^token}}
      refute StatusStorage.has_status?(:player, @holder, :sc_utsusemi)
      assert {%{secondary: %{damage: 50}}, :ok} = DamageApplication.resume_swing(pending)
    end

    test "a registered player without an owner settles both hands in place" do
      {holder, _attacker, hit} = player_block(73, 10)
      :ok = UnitRegistry.register_unit(:player, @holder, PlayerState, holder.game_state, nil)
      assert {%{primary: %{damage: 0}, secondary: %{damage: 50}}, :ok} = start_swing(swing(), hit)
      refute StatusStorage.has_status?(:player, @holder, :sc_utsusemi)
      refute_received {:combat, {:swing_resume, _}}
    end

    test "a zero left hand and an unevaded right hand settle immediately" do
      {holder, _attacker, hit} = player_block(73, 10)
      single = %{swing() | secondary: %{damage: 0, is_critical: false}, raw_total: 100}
      assert {%{primary: %{damage: 0}}, :ok} = start_swing(single, hit)
      land_player_block(holder)
      refute_received {:combat, {:swing_resume, _}}
      assert {%HandedAttack{}, :ok} = start_swing(swing(), hit)
    end
  end

  describe "parked player sessions" do
    setup do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
      stub(Targeting, :validate_enemy, fn _, _ -> :ok end)
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> :ok end)
      raw = fn _, _, _ -> {:ok, %{damage: 10, is_critical: false}} end
      stub(DamageCalculator, :calculate_damage, raw)
      stub(DamageCalculator, :calculate_secondary_hand_damage, raw)
      :ok
    end

    test "a queued action observes the second push and spend, and neither hand splashes" do
      holder = register_dual_wielder(@holder, 151, self())
      state = register_dual_wielder(@holder + 1, 150, self())
      state = put_in(state.game_state.stats.modifiers.equipment, %{splash_range: 1})
      register_dual_wielder(@holder + 2, 166, self())
      :ok = Interpreter.apply_status(:player, @holder, :sc_utsusemi, val1: 5, duration: 60_000)
      {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)

      stub(CombatActionHandler, :handle_auto_attack, fn state, _ ->
        {:ok, {_, target, _}} = UnitRegistry.get_unit(:player, @holder)

        send(
          self(),
          {:observed, target.x, StatusStorage.get_status(:player, @holder, :sc_utsusemi).val2}
        )

        {:noreply, state}
      end)

      {:noreply, queued} = PlayerSession.handle_info({:combat, {:auto_attack, @holder}}, parked)
      holder = land_player_block(holder)
      assert_received {:combat, {:swing_resume, _}} = first
      {:noreply, waiting} = PlayerSession.handle_info(first, queued)
      refute_received {:observed, _, _}
      land_player_block(holder)
      assert_received {:combat, {:swing_resume, _}} = second
      assert {:noreply, %{parked_swing: nil}} = PlayerSession.handle_info(second, waiting)
      assert_received {:observed, 165, 1}
      refute_received {:"$gen_cast", {:combat, {:cicada_block, _}}}
    end

    test "Enchant Poison on a vanished holder skips target effects and frees the held charge" do
      holder = spawn_link(fn -> receive do: (:exit -> :ok) end)
      register_dual_wielder(@holder, 151, holder)
      state = register_dual_wielder(@holder + 1, 150, self())
      :ok = StatusStorage.apply_status(:player, @holder + 1, :sc_encpoison, val1: 5)
      {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
      :ok = UnitRegistry.unregister_unit(:player, @holder)
      send(holder, :exit)
      assert_receive {:DOWN, _, :process, ^holder, _} = down

      assert {:noreply, %{game_state: finished, parked_swing: nil}} =
               PlayerSession.handle_info(down, parked)

      assert finished.last_attack_timestamp != 0
      assert {:evaded, _} = Cicada.evade(:player, @holder, melee())
    end

    test "losing the holder during its second block never delivers to a replacement" do
      owner = self()

      pid =
        spawn_link(fn ->
          receive do
            {:"$gen_cast", {:combat, {:cicada_block, _}}} = first -> send(owner, first)
          end

          receive do: (:exit -> :ok)
        end)

      holder = register_dual_wielder(@holder, 151, pid)
      state = register_dual_wielder(@holder + 1, 150, self())
      :ok = Interpreter.apply_status(:player, @holder, :sc_utsusemi, val1: 5, duration: 60_000)
      {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
      assert_receive {:"$gen_cast", {:combat, {:cicada_block, _}} = first}
      {:noreply, holder} = PlayerSession.handle_cast(first, holder)
      assert_received {:combat, {:swing_resume, _}} = resume
      {:noreply, waiting} = PlayerSession.handle_info(resume, parked)
      send(pid, :exit)
      assert_receive {:DOWN, _, :process, ^pid, _} = down
      :ok = UnitRegistry.register_unit(:player, @holder, PlayerState, holder.game_state, self())

      assert {:noreply, %{game_state: finished, parked_swing: nil}} =
               PlayerSession.handle_info(down, waiting)

      assert finished.last_attack_timestamp != 0
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
      assert {:evaded, _} = Cicada.evade(:player, @holder, melee())
      assert {:evaded, _} = Cicada.evade(:player, @holder, melee())
    end

    test "a holder dead at resume cannot yield drain HP" do
      holder = register_dual_wielder(@holder, 151, self())
      state = register_dual_wielder(@holder + 1, 150, self())

      state =
        put_in(state.game_state.stats.modifiers.equipment, %{
          hp_drain_rate: 1_000,
          hp_drain_percent: 100
        })

      DirectoryHelpers.receive_as(@holder + 1)
      {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
      holder = land_player_block(holder)
      dead = put_in(holder.game_state.stats.current_state.hp, 0)
      :ok = UnitRegistry.update_unit_state(:player, @holder, dead.game_state)
      assert_received {:combat, {:swing_resume, _}} = resume

      assert {:noreply, %{game_state: finished, parked_swing: nil}} =
               PlayerSession.handle_info(resume, parked)

      assert finished.last_attack_timestamp != 0
      refute_received {:combat, {:apply_heal, _, _}}
      refute_received {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}
    end

    test "a dead attacker that leaves before its off-hand's landing time never lands it" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 60_000 end)
      {holder, dead, _launched} = dead_parked_attacker()

      assert {:noreply, waiting} =
               PlayerSession.handle_info(
                 {:DOWN, dead.connection_monitor_ref, :process, self(), :normal},
                 dead
               )

      assert {:stop, :normal, %{parked_swing: nil}} = resume(holder, waiting)
      refute_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "a dead attacker that leaves after its off-hand's landing time lands it before stopping" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 2 end)
      {holder, dead, launched} = dead_parked_attacker()
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 2 end)

      assert {:noreply, waiting} =
               PlayerSession.handle_info(
                 {:DOWN, dead.connection_monitor_ref, :process, self(), :normal},
                 dead
               )

      assert {:stop, :normal, %{parked_swing: nil}} = resume(holder, waiting)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "a dead attacker's character select after its off-hand's landing time lands it first" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 2 end)
      {holder, dead, launched} = dead_parked_attacker()
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 2 end)

      assert {:noreply, waiting} =
               PlayerSession.handle_info({:message, %Respawn{type: 1}}, dead)

      assert {:stop, :normal, %{parked_swing: nil}} = resume(holder, waiting)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "a character select is judged by the logout window at its arrival, not at replay" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 60_000 end)
      {holder, dead, _launched} = dead_parked_attacker()
      closes_at = System.monotonic_time(:millisecond) + 50
      open = %{dead | canlog_at: closes_at - 10_000}

      assert {:noreply, waiting} = PlayerSession.handle_info({:message, %Respawn{type: 1}}, open)
      assert eventually(fn -> System.monotonic_time(:millisecond) > closes_at end)

      assert {:noreply, %{parked_swing: nil, input_at: nil}} = resume(holder, waiting)
      assert_received {:send, _channel, {_tag, %RespawnResult{type: 1, ok: false}}}
    end

    test "a hit already due when its swing resumes lands before the next message" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 2 end)
      {holder, dead, launched} = dead_parked_attacker()
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 2 end)

      assert {:noreply, resumed} = resume(holder, dead)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}

      assert {:stop, :normal, _state} =
               PlayerSession.handle_info({:message, %Respawn{type: 1}}, resumed)
    end

    test "a swing parked during replay carries the earlier hit, which lands after its block" do
      {holder, second, parked, launched} = reparking_attacker()
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 1_000 end)

      assert {:noreply, reparked} = resume(holder, parked)
      assert reparked.parked_swing
      refute_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}

      assert {:noreply, %{parked_swing: nil}} = resume_second(second, reparked)
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "a stop during the second park before the carried hit is due drops it" do
      {holder, second, parked, launched} = reparking_attacker()
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 10 end)
      assert {:noreply, reparked} = resume(holder, parked)
      assert reparked.parked_swing

      {:noreply, dead} =
        PlayerSession.handle_cast({:unit, {:apply_damage, 100_000, {:mob, 1}}}, reparked)

      assert eventually(fn -> System.monotonic_time(:millisecond) - dead.canlog_at > 10_000 end)
      down = {:DOWN, dead.connection_monitor_ref, :process, self(), :normal}
      assert {:noreply, leaving} = PlayerSession.handle_info(down, dead)
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 1_000 end)

      assert {:stop, :normal, _state} = resume_second(second, leaving)
      refute_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "a hit timer read during a park keeps its landing time ahead of a later stop" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 20 end)
      stub(AttackSpeed, :calculate_delay_from_stats, fn _stats -> 10 end)
      holder = register_dual_wielder(@holder, 151, self())
      register_dual_wielder(@holder + 2, 149, forwarder(:plain))
      :ok = Interpreter.remove_status(:player, @holder + 2, :sc_utsusemi)
      state = register_dual_wielder(@holder + 1, 150, self())
      state = %{state | connection_monitor_ref: make_ref()}
      stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)

      {:noreply, swung} = CombatActionHandler.handle_attack_request(state, @holder + 2, 0)
      assert_receive {:combat, {:land_hits, _at}} = timer, 1_000
      {:noreply, parked} = CombatActionHandler.handle_attack_request(swung, @holder, 0)
      assert parked.parked_swing

      {:noreply, dead} =
        PlayerSession.handle_cast({:unit, {:apply_damage, 100_000, {:mob, 1}}}, parked)

      assert eventually(fn -> System.monotonic_time(:millisecond) - dead.canlog_at > 10_000 end)
      down = {:DOWN, dead.connection_monitor_ref, :process, self(), :normal}
      assert {:noreply, leaving} = PlayerSession.handle_info(down, dead)
      assert {:noreply, read_late} = PlayerSession.handle_info(timer, leaving)

      assert {:stop, :normal, _state} = resume(holder, read_late)
      assert_receive {:plain, {:"$gen_cast", {:unit, {:apply_damage, _, _, _}}}}, 1_000
    end

    test "connection loss while the first swing is parked lingers through its tail" do
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 2 end)
      holder = register_dual_wielder(@holder, 151, self())
      state = register_dual_wielder(@holder + 1, 150, self())
      ref = make_ref()
      state = %{state | connection_monitor_ref: ref, canlog_at: nil}
      %{account_id: account, character_id: id} = state.game_state
      user = OnlineUser.new(account, "Wielder", :zone_server, id, @map)
      stub(SessionManager, :get_online_user, fn ^account -> {:ok, user} end)
      stub(SessionManager, :rebind_online, fn ^account, ^user, _session -> :ok end)
      {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
      launched = System.monotonic_time(:millisecond)

      assert {:noreply, lingering} =
               PlayerSession.handle_info({:DOWN, ref, :process, self(), :normal}, parked)

      assert is_reference(lingering.lingering)
      assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 2 end)
      land_player_block(holder)
      assert_received {:combat, {:swing_resume, _}} = resume

      assert {:noreply, %{game_state: finished, parked_swing: nil}} =
               PlayerSession.handle_info(resume, lingering)

      assert finished.last_attack_timestamp != 0
      assert_received {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}
    end

    test "holder exit completes the swing before queued requests, tick and attack intent, in mailbox order" do
      owner = self()
      holder = spawn_link(fn -> receive do: (:exit -> :ok) end)
      _target = register_dual_wielder(@holder, 151, holder)
      state = register_dual_wielder(@holder + 1, 150, self())
      assert {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
      token = parked.parked_swing.token

      assert {:noreply, ^parked} =
               PlayerSession.handle_info({:combat, {:swing_resume, make_ref()}}, parked)

      stub(CombatActionHandler, :handle_attack_request, fn state, id, _ ->
        send(owner, {:ran, id, state.game_state.last_attack_timestamp})
        {:noreply, state}
      end)

      stub(CombatActionHandler, :handle_auto_attack, fn state, id ->
        send(owner, {:ran, id, state.game_state.last_attack_timestamp})
        {:noreply, state}
      end)

      inputs = [
        {:message, %ActionRequest{action: 0, target_id: 1}},
        {:combat, {:auto_attack, 2}},
        {:attack_intent, {:player, 3}}
      ]

      queued =
        Enum.reduce(inputs, parked, fn input, state ->
          {:noreply, state} = PlayerSession.handle_info(input, state)
          state
        end)

      refute_received {:ran, _, _}
      :ok = UnitRegistry.unregister_unit(:player, @holder)
      send(holder, :exit)
      assert_receive {:DOWN, _, :process, ^holder, _} = down

      assert {:noreply, %{parked_swing: nil, game_state: finished} = state} =
               PlayerSession.handle_info(down, queued)

      timestamp = finished.last_attack_timestamp
      assert timestamp != 0

      ids =
        for _ <- inputs do
          assert_received {:ran, id, ^timestamp}
          id
        end

      assert ids == [1, 2, 3]

      assert {:noreply, ^state} =
               PlayerSession.handle_info({:combat, {:swing_resume, token}}, state)
    end

    test "two dual wielders can process each other's block while both swings are parked" do
      owner = self()
      stub(AttackSpeed, :amotion_from_stats, fn _stats -> 2 end)

      tasks =
        for {id, x, target} <- [{@holder, 150, @holder + 1}, {@holder + 1, 151, @holder}] do
          Task.async(fn ->
            state = register_dual_wielder(id, x, self())
            send(owner, {:ready, self()})
            assert_receive :attack, 2_000
            {:noreply, state} = CombatActionHandler.handle_attack_request(state, target, 0)
            launched = System.monotonic_time(:millisecond)
            send(owner, {:parked, state.parked_swing.token})
            assert_receive :settle, 2_000
            assert_receive {:"$gen_cast", {:combat, {:cicada_block, _}} = block}, 2_000
            {:noreply, state} = PlayerSession.handle_cast(block, state)
            assert_receive {:combat, {:swing_resume, _}} = resume, 2_000
            assert eventually(fn -> System.monotonic_time(:millisecond) > launched + 2 end)
            {:noreply, state} = PlayerSession.handle_info(resume, state)
            assert_receive {:"$gen_cast", {:unit, {:apply_damage, 3, _, _}}}, 2_000
            assert is_nil(state.parked_swing)
            assert state.game_state.last_attack_timestamp != 0
          end)
        end

      for _ <- tasks, do: assert_receive({:ready, _}, 2_000)
      for task <- tasks, do: send(task.pid, :attack)
      for _ <- tasks, do: assert_receive({:parked, _}, 2_000)
      for task <- tasks, do: send(task.pid, :settle)
      Enum.each(tasks, &Task.await/1)
    end
  end

  # A dual wielder whose swing a Cicada holder parked, killed while it waits
  # and past its logout window, with the monotonic ms right after the swing.
  defp dead_parked_attacker do
    holder = register_dual_wielder(@holder, 151, self())
    state = register_dual_wielder(@holder + 1, 150, self())
    state = %{state | connection_monitor_ref: make_ref()}
    stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
    {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
    launched = System.monotonic_time(:millisecond)

    {:noreply, dead} =
      PlayerSession.handle_cast({:unit, {:apply_damage, 100_000, {:mob, 1}}}, parked)

    assert dead.game_state.action_state == :dead
    assert eventually(fn -> System.monotonic_time(:millisecond) - dead.canlog_at > 10_000 end)
    {holder, dead, launched}
  end

  defp resume(holder, waiting) do
    land_player_block(holder)
    assert_received {:combat, {:swing_resume, _}} = resume
    PlayerSession.handle_info(resume, waiting)
  end

  # A stand-in session process that hands every message to the test, tagged.
  defp forwarder(tag) do
    test = self()

    spawn_link(fn ->
      Stream.repeatedly(fn -> receive do: (message -> send(test, {tag, message})) end)
      |> Stream.run()
    end)
  end

  # A dual wielder (1 s motion, 10 ms attack delay) whose swing at one Cicada
  # holder is parked with an attack request at a second holder queued behind
  # it, which parks in turn when replayed; with the monotonic ms after the swing.
  defp reparking_attacker do
    stub(AttackSpeed, :amotion_from_stats, fn _stats -> 1_000 end)
    stub(AttackSpeed, :calculate_delay_from_stats, fn _stats -> 10 end)
    stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
    holder = register_dual_wielder(@holder, 151, self())
    second = register_dual_wielder(@holder + 2, 149, forwarder(:second))
    state = register_dual_wielder(@holder + 1, 150, self())
    state = %{state | connection_monitor_ref: make_ref()}
    {:noreply, parked} = CombatActionHandler.handle_attack_request(state, @holder, 0)
    launched = System.monotonic_time(:millisecond)

    request = {:message, %ActionRequest{action: 0, target_id: @holder + 2}}
    {:noreply, parked} = PlayerSession.handle_info(request, parked)
    {holder, second, parked, launched}
  end

  defp resume_second(second, waiting) do
    assert_receive {:second, {:"$gen_cast", {:combat, {:cicada_block, _}} = block}}, 1_000
    {:noreply, _second} = PlayerSession.handle_cast(block, second)
    assert_receive {:combat, {:swing_resume, _}} = resume, 1_000
    PlayerSession.handle_info(resume, waiting)
  end

  defp register_dual_wielder(id, x, pid) do
    player =
      PlayerState.new(
        Aesir.Factory.build(:character, id: id, last_map: @map, last_x: x, last_y: 150)
      )

    player = %{player | pending_map_load: nil}
    player = put_in(player.stats.right_hand, build(:weapon_hand, slot: :right_hand))
    player = put_in(player.stats.left_hand, build(:weapon_hand, slot: :left_hand))
    :ok = SpatialIndex.add_unit(:player, id, x, 150, @map)
    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, pid)
    :ok = Interpreter.apply_status(:player, id, :sc_utsusemi, val1: 1, duration: 60_000)
    build(:session_state, game_state: player)
  end

  defp player_block(skill_id, level) do
    stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)

    character =
      Aesir.Factory.build(:character, id: @holder, last_map: @map, last_x: 150, last_y: 150)

    holder = %{PlayerState.new(character) | pending_map_load: nil}

    entry = %{
      skill_id: skill_id,
      level: level,
      rate: 1_000,
      flag: BattleFlags.fill_battle(0),
      force: 0,
      card_id: 0
    }

    holder = put_in(holder.stats.modifiers.equipment[{:auto_cast, :when_hit}], [entry])
    holder = put_in(holder.stats.current_state.hp, 30)
    holder = put_in(holder.stats.derived_stats.max_hp, 1_000)
    :ok = UnitRegistry.register_unit(:player, @holder, PlayerState, holder, self())
    :ok = SpatialIndex.add_unit(:player, @holder, 150, 150, @map)
    :ok = Interpreter.apply_status(:player, @holder, :sc_utsusemi, val1: 1, duration: 60_000)
    attacker_state = %{holder | character_id: @holder + 1, x: 149}
    :ok = UnitRegistry.register_unit(:player, @holder + 1, PlayerState, attacker_state, self())
    attacker = PlayerState.to_combatant(attacker_state)
    target = PlayerState.to_combatant(holder)
    flag = BattleFlags.build(:weapon, :short, false)

    hit = %{
      dmg_type: :physical,
      is_short: true,
      skill_id: nil,
      skill_level: nil,
      proc: EquipProcDispatch.spec(attacker, target, holder, flag)
    }

    {build(:session_state, game_state: holder), attacker, hit}
  end

  defp calculated_swing(weapon, attacker, target) do
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    raw = fn _, _, _ -> {:ok, %{damage: 100, is_critical: false}} end
    stub(DamageCalculator, :calculate_damage, raw)
    stub(DamageCalculator, :calculate_secondary_hand_damage, raw)
    right = build(:weapon_hand, subtype: weapon, slot: :right_hand)
    left = if weapon == :dagger, do: %{right | slot: :left_hand}

    {:ok, swing} =
      HandedAttack.calculate(
        build(:player_state),
        %{attacker | right_hand: right, left_hand: left},
        target
      )

    swing
  end

  defp start_swing(swing, hit),
    do:
      DamageApplication.apply_weapon_swing(
        :player,
        self(),
        @holder,
        swing,
        hit,
        {:player, @holder + 1}
      )

  defp land_player_block(holder) do
    assert_received {:"$gen_cast", {:combat, {:cicada_block, _}} = block}
    {:noreply, state} = PlayerSession.handle_cast(block, holder)
    state
  end

  describe "block-level procs" do
    @attacker 5_312

    test "a long block runs the attacker's bAddEff at its arrow rate, never EDP or polymorph" do
      mob = holder()
      apply!(:sc_utsusemi, 5)
      attacker = player_attacker(alive?: true)
      :ok = StatusStorage.apply_status(:player, @attacker, :sc_edp, val1: 5, val2: 10_000)
      record_procs()

      assert {0, _hit} = settle(block_hit(attacker, mob, :long))

      assert_received {:applied, :mob, @holder, :sc_stun, params}
      assert params[:success_rate] == 5.0
      refute_received {:applied, _type, _id, :sc_dpoison, _params}
      refute_received {:polymorph, _replacement}
    end

    test "a short block rolls bAddEff without its arrow rate" do
      mob = holder()
      apply!(:sc_utsusemi, 5)
      attacker = player_attacker(alive?: true)
      record_procs()

      assert {0, _hit} = settle(block_hit(attacker, mob, :short))

      assert_received {:applied, :mob, @holder, :sc_stun, params}
      assert params[:success_rate] == 3.0
    end

    test "a living attacker's autobonus activates from the holder's counter stage, not at the evasion" do
      mob = holder()
      apply!(:sc_utsusemi, 5)
      attacker = player_attacker(alive?: true)
      record_procs()

      assert {0, _hit} = settle(block_hit(attacker, mob, :short))

      refute_received {:"$gen_cast", {:equipment, _autobonus}}

      assert_received {:"$gen_cast",
                       {:combat,
                        {:cicada_block,
                         %{
                           attacker: {:player, @attacker},
                           event: %{hit_class: :block, damage: 0, counter_effects?: true}
                         } = block}} = request}

      {:noreply, _mob} = MobSession.handle_cast(request, mob)

      assert_received {:"$gen_cast", {:equipment, {:autobonus_activate, {10, 0}, {:host, 1}}}}
      assert [_bonus] = block.attack_bonuses
    end

    test "a dead attacker runs the additional stage and no counter stage" do
      mob = holder()
      apply!(:sc_utsusemi, 5)
      attacker = player_attacker(alive?: false)
      record_procs()

      assert {0, _hit} = settle(block_hit(attacker, mob, :short))

      assert_received {:applied, :mob, @holder, :sc_stun, _params}
      assert_received {:"$gen_cast", {:combat, {:cicada_block, %{event: nil}}}}
      refute_received {:"$gen_cast", {:equipment, _autobonus}}
    end
  end

  describe "the holder's spend" do
    test "a recast while a block is outstanding starts fresh: the next hit evades on it and the old block spends none of it" do
      mob = holder()
      apply!(:sc_utsusemi, 1)
      assert {0, _first} = settle(melee())

      apply!(:sc_utsusemi, 1)

      assert {0, _second} = settle(melee())
      land_pushes(mob)
      refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    end

    test "a counter recast is spent after the stage even when an outside recast replaced the held entry" do
      holder()
      apply!(:sc_utsusemi, 1)
      {0, {:evaded, reservation}} = absorb(melee())
      apply!(:sc_utsusemi, 1)
      :ok = Cicada.open_stage(:mob, @holder, reservation)

      apply!(:sc_utsusemi, 5)

      assert :ok = Cicada.spend(:mob, @holder, reservation)
      assert %StatusEntry{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    end

    test "blocks held across a counter recast spend the refreshed entry, which also holds the stage's own charge" do
      holder()
      apply!(:sc_utsusemi, 3)
      {0, {:evaded, first}} = absorb(melee())
      {0, {:evaded, second}} = absorb(melee())
      :ok = Cicada.open_stage(:mob, @holder, first)
      apply!(:sc_utsusemi, 5)

      assert {0, {:evaded, during_stage}} = absorb(melee())
      assert {100, :hit} = absorb(melee())

      assert :ok = Cicada.spend(:mob, @holder, first)
      assert %StatusEntry{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
      assert :ok = Cicada.spend(:mob, @holder, second)
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
      assert :ok = Cicada.spend(:mob, @holder, during_stage)
      refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    end

    test "a Mirror Image the counter stage cast is spent though the hit reserved none" do
      holder()
      apply!(:sc_utsusemi, 5)
      {0, {:evaded, reservation}} = absorb(melee())
      :ok = Cicada.open_stage(:mob, @holder, reservation)

      apply!(:sc_bunsinjyutsu, 3)

      assert :ok = Cicada.spend(:mob, @holder, reservation)
      assert %StatusEntry{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
      assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_bunsinjyutsu)
    end
  end

  defp player_attacker(alive?: alive?) do
    mods =
      CombatTestHelper.equip_modifiers(%{
        {:add_eff, :sc_stun} => 300,
        {:arrow_add_eff, :sc_stun} => 200,
        class_change: 10_000
      })

    attacker =
      build(:player_combatant,
        unit_id: @attacker,
        position: {155, 150},
        equip_modifiers: mods,
        equip_autobonuses: %{
          {10, 0} => %{
            trigger: :attack,
            battle_flag: BattleFlags.fill_battle(0),
            rate: 1_001,
            source_order: {0, 0},
            source_identity: {:host, 1}
          }
        }
      )

    state =
      if alive?,
        do: PlayerState.new(Aesir.Factory.build(:character)),
        else: build(:player_state, action_state: :dead)

    :ok = UnitRegistry.register_unit(:player, @attacker, PlayerState, state, self())
    attacker
  end

  defp block_hit(attacker, mob, range) do
    flag = BattleFlags.build(:weapon, range, false)

    %{
      dmg_type: :physical,
      is_short: range == :short,
      skill_id: nil,
      proc: EquipProcDispatch.spec(attacker, MobState.to_combatant(mob), 1_000, flag)
    }
  end

  defp record_procs do
    test_pid = self()

    stub(Interpreter, :apply_status, fn unit_type, unit_id, status_id, params ->
      send(test_pid, {:applied, unit_type, unit_id, status_id, params})
      :ok
    end)

    stub(MobSession, :polymorph, fn _pid, replacement_id ->
      send(test_pid, {:polymorph, replacement_id})
      :ok
    end)

    stub(PolymorphPool, :pick, fn -> 1_002 end)
  end

  defp holder(modes \\ []) do
    {x, y} = @cell

    mob =
      build(:mob_state,
        instance_id: @holder,
        map_name: @map,
        x: x,
        y: y,
        mob_data: TestMob.definition(modes: modes)
      )

    :ok = UnitRegistry.register_unit(:mob, @holder, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, @holder, x, y, @map)
    mob
  end

  defp apply!(status_id, level),
    do: :ok = Interpreter.apply_status(:mob, @holder, status_id, val1: level, duration: 60_000)

  defp absorb(hit), do: Interpreter.absorb_hit(:mob, @holder, 100, hit)

  defp settle(hit), do: DamageApplication.prepare_unit_damage(:mob, @holder, 100, hit, nil)

  defp pause_after_utsusemi_reserved do
    test_pid = self()

    stub(StatusStorage, :update_charge_ledger, fn unit_type, unit_id, status_id, fun ->
      held? =
        call_original(StatusStorage, :update_charge_ledger, [unit_type, unit_id, status_id, fun])

      if status_id == :sc_utsusemi and held? == true and self() != test_pid do
        send(test_pid, {:spent, self()})
        receive do: (:resume -> :ok)
      end

      held?
    end)
  end

  defp finished({:ok, result}, _task), do: result
  defp finished(nil, task), do: Task.await(task)

  defp land_pushes(mob) do
    receive do
      {:"$gen_cast", {kind, _push} = request} when kind in [:movement, :combat] ->
        {:noreply, mob} = MobSession.handle_cast(request, mob)
        land_pushes(mob)
    after
      0 -> mob
    end
  end

  defp melee, do: %{dmg_type: :physical, is_short: true, skill_id: nil, proc: proc()}

  defp proc({x, y} \\ @cell) do
    attacker = build(:mob_state, instance_id: 5_311, map_name: @map, x: x, y: y)
    target = %{unit_type: :mob, unit_id: @holder}
    flag = BattleFlags.build(:weapon, :short, false)
    EquipProcDispatch.spec(MobState.to_combatant(attacker), target, 1_000, flag)
  end

  defp swing do
    %HandedAttack{
      primary: %{damage: 100, is_critical: false},
      secondary: %{damage: 50, is_critical: false},
      raw_total: 150,
      display_divisions: 1,
      outcome: :hit,
      primary_element: :neutral
    }
  end

  defp swing_hit(mob) do
    {x, y} = @cell
    attacker = build(:mob_state, instance_id: 5_311, map_name: @map, x: x, y: y)
    flag = BattleFlags.build(:weapon, :short, false)

    %{
      dmg_type: :physical,
      is_short: true,
      element: :neutral,
      skill_id: nil,
      skill_level: nil,
      proc:
        EquipProcDispatch.spec(
          MobState.to_combatant(attacker),
          MobState.to_combatant(mob),
          1_000,
          flag
        )
    }
  end
end
