defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkTurnkickTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.Knockback, as: KnockbackPacket
  alias Aesir.Net.SkillDamage
  alias Aesir.Net.SpecialEffect
  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.AutoTriggerFlag
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.EquipAddEff
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skills.Taekwon.TkTurnkick
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.CombatActionHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :setup_ets_tables
  setup :set_mimic_from_context

  # The caster stands at {10, 10} and kicks the monster at {12, 10}; two
  # monsters are within one cell of it and one is two cells away. Every
  # monster is the caster's level with 60 VIT and 0 LUK, so the 200% splash
  # stun ends at an 80% chance in both modes. Each monster's session is a
  # process forwarding what it receives, tagged with the monster.
  @primary 9720
  @east 9721
  @south 9722
  @far 9723
  @effect_spinedbody 414

  setup do
    caster = build(:player_state, x: 10, y: 10, stats: caster_stats(%{}))
    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())
    map = MapData.new(caster.map_name, 40, 40)
    :ets.insert(EtsTable.table_for(:map_cache), {caster.map_name, map})

    stats = %{str: 10, agi: 10, vit: 60, int: 5, dex: 10, luk: 0}

    sessions =
      Map.new([{@primary, 12, 10}, {@east, 13, 10}, {@south, 12, 11}, {@far, 14, 10}], fn
        {id, x, y} ->
          mob =
            build(:mob_state,
              instance_id: id,
              x: x,
              y: y,
              map_name: caster.map_name,
              mob_data: TestMob.definition(level: 20, stats: stats)
            )
            |> TestMob.publish()

          pid = forwarder({:mob, id})
          :ok = UnitRegistry.register_unit(:mob, id, MobState, mob, pid)
          :ok = SpatialIndex.add_unit(:mob, id, x, y, caster.map_name)
          {{:mob, id}, pid}
      end)

    # An attack with base damage 100 turns the requested ratio into damage.
    stub(DamageCalculator, :calculate_damage, fn _source, _target, opts ->
      {:ok, %{damage: Keyword.fetch!(opts, :skill_ratio), is_critical: false}}
    end)

    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)

    stub(Broadcast, :to_in_range, fn _, x, y, _, packet ->
      send(self(), {:broadcast, {x, y}, packet})
      :ok
    end)

    stub(Broadcast, :to_in_range, fn _, x, y, _, packet, _opts ->
      send(self(), {:broadcast, {x, y}, packet})
      :ok
    end)

    stub(Resistance, :roll_rate, fn rate ->
      send(self(), {:status_roll, rate})
      true
    end)

    %{caster: caster, sessions: sessions}
  end

  test "each other monster around a damaged target is pushed, then held, then told", %{
    caster: caster,
    sessions: sessions
  } do
    :ok = MapFlags.set_runtime(caster.map_name, :pvp, true)
    rival = build(:player_state, x: 13, y: 11, map_name: caster.map_name, stats: caster.stats)
    rival_ref = {:player, rival.character_id}
    sessions = Map.put(sessions, rival_ref, forwarder(rival_ref))
    pid = sessions[rival_ref]
    :ok = UnitRegistry.register_unit(:player, rival.character_id, PlayerState, rival, pid)
    :ok = SpatialIndex.add_player(rival.character_id, rival.x, rival.y, rival.map_name)

    assert {:ok, ^caster} = cast(caster, 3)

    assert_received {:broadcast, _,
                     %SkillDamage{skill_id: 417, target_id: @primary, damage: 279, div: 3}}

    for id <- [@east, @south],
        do: assert([{:blow, {10, 10}, 2, :riders}, :told] = steps(sessions, {:mob, id}))

    assert [:told] = steps(sessions, {:mob, @primary})
    assert [] = steps(sessions, {:mob, @far})
    assert [] = steps(sessions, rival_ref)
  end

  test "a pushed monster lands, then takes its riders and Spined Body at the new cell", %{
    caster: caster,
    sessions: sessions
  } do
    assert {:ok, _caster} = cast(caster, 1)

    landed = replay(sessions, @east)

    assert {landed.x, landed.y} == {15, 10}

    assert [
             {:landed, {15, 10}},
             {:roll, 8_000},
             {:effect, {15, 10}}
           ] = events()

    assert %{val1: 1} = StatusStorage.get_status(:mob, @east, :sc_stun)
    assert %{val1: 1} = StatusStorage.get_status(:mob, @east, :sc_noaction)
  end

  test "siege ground keeps the monster in place but not out of its riders", %{
    caster: caster,
    sessions: sessions
  } do
    :ok = MapFlags.set_runtime(caster.map_name, :gvg, true)

    assert {:ok, _caster} = cast(caster, 1)

    landed = replay(sessions, @east)

    assert {landed.x, landed.y} == {13, 10}
    assert [{:roll, 8_000}, {:effect, {13, 10}}] = events()
    assert StatusStorage.get_status(:mob, @east, :sc_stun)
    assert StatusStorage.get_status(:mob, @east, :sc_noaction)
  end

  for {mode, stun_ms} <- [renewal: 2_300, pre_renewal: 2_000] do
    @tag game_mode: mode
    test "the stun lasts #{stun_ms} ms against 60 VIT and No Action 2 s in #{mode}", %{
      caster: caster
    } do
      before = System.monotonic_time(:millisecond)
      assert :ok = TkTurnkick.deferred(riders(caster, 7), mob(@east))
      later = System.monotonic_time(:millisecond)

      assert %{expires_at: stun_end} = StatusStorage.get_status(:mob, @east, :sc_stun)
      assert stun_end in (before + unquote(stun_ms))..(later + unquote(stun_ms))

      assert %{expires_at: hold_end} = StatusStorage.get_status(:mob, @east, :sc_noaction)
      assert hold_end in (before + 2_000)..(later + 2_000)
    end
  end

  test "No Action alone stops a monster that resisted the stun", %{caster: caster} do
    stub(Resistance, :roll_rate, fn _rate -> false end)

    assert :ok = TkTurnkick.deferred(riders(caster, 1), mob(@east))

    refute StatusStorage.get_status(:mob, @east, :sc_stun)
    refute Interpreter.can_move?(:mob, @east)
    refute Interpreter.can_attack?(:mob, @east)
  end

  test "a monster that teleported out of the splash before it was reached is left alone", %{
    caster: caster,
    sessions: sessions
  } do
    teleported = %{mob(@east) | x: 25, y: 25, deferred_epoch: 1}
    :ok = UnitRegistry.update_unit_state(:mob, @east, teleported)

    assert {:ok, _caster} = cast(caster, 1)

    assert [] = steps(sessions, {:mob, @east})
    assert [{:blow, {10, 10}, 2, :riders}, :told] = steps(sessions, {:mob, @south})
  end

  test "a monster that died before its riders takes none", %{caster: caster} do
    assert :ok = TkTurnkick.deferred(riders(caster, 1), %{mob(@east) | is_dead: true})

    for status <- [:sc_stun, :sc_noaction],
        do: refute(StatusStorage.get_status(:mob, @east, status))
  end

  test "the caster's misc item effects reach a pushed monster before its stun, weapon ones never" do
    misc = EquipAddEff.bonus({:add_eff, {:sc_hallucination, AutoTriggerFlag.id(:misc)}}, 2_500)
    weapon = EquipAddEff.bonus({:add_eff, :sc_slowdown}, 3_500)
    entries = [%{misc | duration: 1_000}, %{weapon | duration: 1_000}]
    equipment = EquipAddEff.register(%{}, entries)
    caster = build(:player_state, x: 10, y: 10, stats: caster_stats(%{equipment: equipment}))
    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())

    assert :ok = TkTurnkick.deferred(riders(caster, 1), mob(@east))

    assert_receive {:to, {:mob, @east},
                    {:"$gen_cast", {:casting, {:status_changed, :sc_hallucination, :apply}}}},
                   1_000

    assert [{:roll, 2_500}, {:roll, 8_000} | _effect] = events()
    assert StatusStorage.get_status(:mob, @east, :sc_hallucination)
  end

  test "the caster's equipment knockback never pushes the struck target", %{sessions: sessions} do
    stats = caster_stats(%{equipment: %{{:add_skill_blow, 417} => 3}})
    caster = build(:player_state, x: 10, y: 10, stats: stats)
    :ok = UnitRegistry.register_unit(:player, caster.character_id, PlayerState, caster, self())

    assert {:ok, _caster} = cast(caster, 1)

    assert [:told] = steps(sessions, {:mob, @primary})
  end

  test "the splash's skill-used notice reaches a primary its hit kills", %{
    caster: caster,
    sessions: sessions
  } do
    {:ok, {_module, primary, _pid}} = UnitRegistry.get_unit(:mob, @primary)
    :ok = UnitRegistry.update_unit_state(:mob, @primary, %{primary | hp: 1})

    stub(MobSession, :apply_damage, fn _pid, damage, _attacker, _metadata ->
      {:ok, {_module, live, _pid}} = UnitRegistry.get_unit(:mob, @primary)
      dead = %{live | hp: max(live.hp - damage, 0), is_dead: live.hp <= damage}
      :ok = UnitRegistry.update_unit_state(:mob, @primary, dead)
    end)

    assert {:ok, ^caster} = cast(caster, 3)
    assert [:told] = steps(sessions, {:mob, @primary})

    assert_receive {:combat, {:land_hits, at}}, 2_000
    CombatActionHandler.land_hits(build(:session_state, game_state: caster), at)

    assert {:ok, {_module, %MobState{is_dead: true}, _pid}} =
             UnitRegistry.get_unit(:mob, @primary)
  end

  describe "a primary hit for no damage opens no splash" do
    test "when it misses", %{caster: caster, sessions: sessions} do
      stub(HitCalculations, :calculate_hit_result, fn _, _ -> :miss end)

      assert {:ok, _caster} = cast(caster, 1)
      assert_untouched(sessions)
    end

    test "when Kyrie Eleison blocks all of it", %{caster: caster, sessions: sessions} do
      :ok =
        Interpreter.apply_status(:mob, @primary, :sc_kyrie,
          val1: 10,
          val2: 10_000,
          val3: 10,
          bypass_resistance: true
        )

      assert {:ok, _caster} = cast(caster, 1)
      assert_untouched(sessions)
    end

    test "when the target is refused", %{caster: caster, sessions: sessions} do
      ally = build(:player_state, x: 13, y: 11, map_name: caster.map_name, stats: caster.stats)
      :ok = UnitRegistry.register_unit(:player, ally.character_id, PlayerState, ally, self())
      :ok = SpatialIndex.add_player(ally.character_id, ally.x, ally.y, ally.map_name)
      target = {:unit, {:player, ally.character_id}}

      assert {:error, _reason} = TkTurnkick.cast(caster, target, 1, TkTurnkick.definition())
      assert_untouched(sessions)
    end
  end

  defp caster_stats(equipment) do
    %{
      combat_stats: %CombatStats{hit: 1},
      current_state: %{sp: 25},
      derived_stats: %{aspd: 170},
      progression: %{base_level: 20, job_level: 20},
      modifiers: equipment
    }
  end

  defp cast(caster, level),
    do: TkTurnkick.cast(caster, {:unit, {:mob, @primary}}, level, TkTurnkick.definition())

  defp mob(id) do
    {:ok, {MobState, mob, _pid}} = UnitRegistry.get_unit(:mob, id)
    mob
  end

  defp riders(caster, level), do: {PlayerState.to_combatant(caster), level}

  defp assert_untouched(sessions) do
    for id <- [@east, @south], do: assert([] = steps(sessions, {:mob, id}))

    for id <- [@east, @south],
        status <- [:sc_stun, :sc_noaction],
        do: refute(StatusStorage.get_status(:mob, id, status))
  end

  # Runs the push a monster received through its own session's handler, from
  # its registered state, and returns where it ended up.
  defp replay(sessions, id) do
    [request] =
      for {:"$gen_cast", {:movement, {:blow, _, _, _, _}} = request} <-
            inbox(sessions, {:mob, id}),
          do: request

    {:noreply, landed} = MobSession.handle_cast(request, mob(id))
    landed
  end

  # What a monster's session received that belongs to the kick, in order.
  defp steps(sessions, ref) do
    sessions
    |> inbox(ref)
    |> Enum.flat_map(fn
      {:"$gen_cast", {:movement, {:blow, _stamp, from, distance, opts}}} ->
        [blow(from, distance, opts)]

      {:"$gen_cast", {:movement, {:knockback, _, _, _, _, _}}} ->
        [:knocked]

      {:"$gen_cast", {:ai, {:skill_event, _source, {:skillused, 417}, _tick}}} ->
        [:told]

      _other ->
        []
    end)
  end

  defp blow(from, distance, opts) do
    case Keyword.get(opts, :then) do
      {TkTurnkick, _payload} -> {:blow, from, distance, :riders}
      _none -> {:blow, from, distance, :bare}
    end
  end

  defp inbox(sessions, ref) do
    send(Map.fetch!(sessions, ref), :sync)
    collect(ref, [])
  end

  defp collect(ref, acc) do
    receive do
      {:to, ^ref, :sync} -> Enum.reverse(acc)
      {:to, ^ref, message} -> collect(ref, [message | acc])
    after
      1_000 -> flunk("#{inspect(ref)} never synced")
    end
  end

  # The ordered landings, status rolls and Spined Body effects since the cast.
  defp events do
    Enum.flat_map(drain(), fn
      {:broadcast, cell, %KnockbackPacket{}} -> [{:landed, cell}]
      {:status_roll, rate} -> [{:roll, rate}]
      {:broadcast, cell, %SpecialEffect{effect_id: @effect_spinedbody}} -> [{:effect, cell}]
      _other -> []
    end)
  end

  defp drain do
    receive do
      {:to, _ref, _message} -> drain()
      message -> [message | drain()]
    after
      0 -> []
    end
  end

  defp forwarder(ref) do
    test = self()
    start_supervised!(Supervisor.child_spec({Task, fn -> forward(test, ref) end}, id: ref))
  end

  defp forward(test, ref) do
    receive do
      message -> send(test, {:to, ref, message})
    end

    forward(test, ref)
  end
end
