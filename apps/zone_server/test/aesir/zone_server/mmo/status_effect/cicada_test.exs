defmodule Aesir.ZoneServer.Mmo.StatusEffect.CicadaTest do
  use ExUnit.Case, async: true

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory
  import Mimic

  alias Aesir.TestMob
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Combat.AttackValidator
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipProcDispatch
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.SkillAttack
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Removal
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Homunculus.HomunculusState
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  @map "prontera"
  @holder 5_310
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
    assert %StatusEntry{val2: 2, val3: 7} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    assert_received {:effect, {:mob, @holder}, :stormkick4}
    assert %MobState{x: 143, y: 150} = land_pushes(mob)
  end

  test "the Cicada step spends the charge and leaves the effect and the push to the settlement" do
    holder()
    apply!(:sc_utsusemi, 5)

    assert {0, {:evaded, 7}} = absorb(melee())
    assert %StatusEntry{val2: 2} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    refute_received {:effect, _, _}
    refute_received {:"$gen_cast", {:movement, _}}
  end

  test "Utsusemi lv1 ends after one evasion" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {0, {:evaded, 7}} = absorb(melee())
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    assert {100, :hit} = absorb(melee())
  end

  test "Utsusemi lv1 and Mirror Image lv3 each lose one charge to one hit, with one push" do
    holder()
    apply!(:sc_utsusemi, 1)
    apply!(:sc_bunsinjyutsu, 3)

    assert {0, _hit} = settle(melee())
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_bunsinjyutsu)
    assert_received {:"$gen_cast", {:movement, _push}}
    refute_received {:"$gen_cast", {:movement, _}}
  end

  test "Mirror Image alone evades without a push" do
    holder()
    apply!(:sc_bunsinjyutsu, 1)

    assert {0, {:evaded, nil}} = absorb(melee())
    refute StatusStorage.has_status?(:mob, @holder, :sc_bunsinjyutsu)
    apply!(:sc_bunsinjyutsu, 1)
    assert {0, _hit} = settle(melee())
    refute_received {:effect, _, _}
    refute_received {:"$gen_cast", {:movement, _}}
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

    assert Enum.count(results, &(&1 == {0, {:evaded, 7}})) == 1
    assert Enum.count(results, &(&1 == {100, :hit})) == 19
  end

  test "a hit arriving between another hit's two charge spends waits, so the last charges evade one hit" do
    holder()
    apply!(:sc_utsusemi, 1)
    apply!(:sc_bunsinjyutsu, 1)
    pause_after_utsusemi_ends()

    first = Task.async(fn -> absorb(melee()) end)
    assert_receive {:spent, first_pid}
    second = Task.async(fn -> absorb(melee()) end)
    second_early = Task.yield(second, 200)
    send(first_pid, :resume)

    results = [Task.await(first), finished(second_early, second)]

    assert Enum.sort(results) == [{0, {:evaded, 7}}, {100, :hit}]
    refute StatusStorage.has_status?(:mob, @holder, :sc_bunsinjyutsu)
  end

  test "a recast arriving between a hit's two charge spends waits, so the hit spends only what was held before" do
    holder()
    apply!(:sc_utsusemi, 1)
    pause_after_utsusemi_ends()

    hit = Task.async(fn -> absorb(melee()) end)
    assert_receive {:spent, hit_pid}

    recast =
      Task.async(fn ->
        apply!(:sc_utsusemi, 5)
        apply!(:sc_bunsinjyutsu, 3)
      end)

    recast_early = Task.yield(recast, 200)
    send(hit_pid, :resume)

    assert Task.await(hit) == {0, {:evaded, 7}}
    assert finished(recast_early, recast) == :ok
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
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    assert %MobState{x: 136, y: 150} = land_pushes(mob)
  end

  test "an infinite-defense holder's evaded contact is pushed once" do
    mob = holder()
    apply!(:sc_utsusemi, 3)
    hit = Map.put(swing_hit(mob), :infinite_defense, :plant)

    assert {%HandedAttack{primary: %{damage: 0}}, _delivery} =
             DamageApplication.apply_weapon_swing(:mob, self(), @holder, swing(), hit, nil)

    assert %StatusEntry{val2: 1} = StatusStorage.get_status(:mob, @holder, :sc_utsusemi)
    assert %MobState{x: 143, y: 150} = land_pushes(mob)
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

    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
  end

  test "a hit without an equipment-proc spec evades and spends without a push" do
    holder()
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(Map.delete(melee(), :proc))
    refute StatusStorage.has_status?(:mob, @holder, :sc_utsusemi)
    refute_received {:"$gen_cast", {:movement, _}}
  end

  test "a knockback-immune holder evades without moving" do
    mob = holder([:knockback_immune])
    apply!(:sc_utsusemi, 1)

    assert {0, _hit} = settle(melee())
    assert %MobState{x: 150, y: 150} = land_pushes(mob)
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

  defp pause_after_utsusemi_ends do
    test_pid = self()

    stub(Removal, :remove_status_if_current, fn unit_type, unit_id, status_id, entry ->
      removed? =
        call_original(Removal, :remove_status_if_current, [unit_type, unit_id, status_id, entry])

      if status_id == :sc_utsusemi do
        send(test_pid, {:spent, self()})
        receive do: (:resume -> :ok)
      end

      removed?
    end)
  end

  defp finished({:ok, result}, _task), do: result
  defp finished(nil, task), do: Task.await(task)

  defp land_pushes(mob) do
    receive do
      {:"$gen_cast", {:movement, _push} = request} ->
        {:noreply, mob} = MobSession.handle_cast(request, mob)
        land_pushes(mob)
    after
      0 -> mob
    end
  end

  defp melee, do: %{dmg_type: :physical, is_short: true, skill_id: nil, proc: proc()}

  defp proc(position \\ @cell), do: %{attacker: %{position: position, class: :normal}}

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
