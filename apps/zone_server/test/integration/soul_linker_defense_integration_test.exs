defmodule Aesir.ZoneServer.Integration.SoulLinkerDefenseIntegrationTest do
  @moduledoc """
  Kaizel, Kaahi and Kaite against attackers in other sessions, as the clients
  around their holder see them.
  """
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.Factory, only: [insert: 2]

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.GroundSkillCast
  alias Aesir.Net.ParamChange
  alias Aesir.Net.Resurrect
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillDamage
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @moduletag :capture_log

  @map "prontera"
  @wizard 9
  @soul_linker 4049

  @fire_bolt 19
  @storm_gust 89
  @kaizel 462
  @kaahi 463
  @kaite 465

  test "an observer sees a player killed under Kaizel stand up, never a corpse, having paid for one death" do
    # Prontera spares its dead the experience penalty.
    :ok = MapFlags.set_runtime(@map, :noexppenalty, false)
    observer = start_player(@soul_linker, {150, 150}, %{"#{@kaizel}" => 7})

    victim =
      start_player(
        @soul_linker,
        {152, 150},
        %{},
        [base_level: 50, base_exp: 10_000, job_level: 30, job_exp: 10_000],
        connection_pid: silent_connection()
      )

    victim_id = victim.character.id
    cast(observer, @kaizel, 7, victim_id)
    assert_eventually(fn -> StatusStorage.has_status?(:player, victim_id, :sc_kaizel) end, 6_000)
    flush_packets()

    swing_at(victim, 1_000_000)

    assert_receive {:packet_sent, %Resurrect{gid: ^victim_id}, _channel}, 2_000
    revived = get_player_state(victim.pid)
    refute_receive {:packet_sent, %UnitDespawn{gid: ^victim_id}, _channel}

    %{current_state: vitals, derived_stats: %{max_hp: max_hp}, progression: progression} =
      revived.stats

    assert {revived.x, revived.y} == {152, 150}
    assert vitals.hp == div(max_hp * 70, 100)

    # One death takes 1% of the experience to the next level: base level 50
    # needs 42165 in renewal and 115254 in classic, job level 30 needs 119700
    # and 174201.
    one_death = %{renewal: {421, 1_197}, pre_renewal: {1_152, 1_742}}[GameMode.mode()]
    assert {10_000 - progression.base_exp, 10_000 - progression.job_exp} == one_death
  end

  test "a monster's swing at a Kaahi holder heals it before its damage lands" do
    holder = start_player(@soul_linker, {152, 150}, %{"#{@kaahi}" => 7})
    holder_id = holder.character.id
    cast(holder, @kaahi, 7, holder_id)
    assert_eventually(fn -> StatusStorage.has_status?(:player, holder_id, :sc_kaahi) end)
    %{hp: hp, sp: sp} = vitals(holder)
    flush_packets()

    swing_at(holder, 500)

    # Level 7 pays 5 * 7 SP for 200 * 7 HP.
    assert next_param(StatusParams.sp()) == sp - 35
    assert next_param(StatusParams.hp()) == hp + 1_400
    hurt = next_param(StatusParams.hp())

    assert_receive {:packet_sent, %DamageDealt{target_id: ^holder_id, damage: damage}, _channel}
    assert damage > 0
    assert hurt == hp + 1_400 - damage
    assert vitals(holder).hp == hurt
  end

  test "a bolt cast at a Kaite holder damages its caster" do
    {wizard, holder} = start_kaite_duel()
    {wizard_id, holder_id} = {wizard.character.id, holder.character.id}
    {%{hp: wizard_hp}, %{hp: holder_hp}} = {vitals(wizard), vitals(holder)}

    cast(wizard, @fire_bolt, 1, holder_id)

    assert %{src_id: ^holder_id, target_id: ^wizard_id, damage: damage} = next_hit(@fire_bolt)
    assert damage > 0
    assert_eventually(fn -> vitals(wizard).hp == wizard_hp - damage end)
    assert vitals(holder).hp == holder_hp
    assert charges(holder) == 1
  end

  test "a Storm Gust over a Kaite holder damages its caster in classic only" do
    {wizard, holder} = start_kaite_duel()
    {wizard_id, holder_id} = {wizard.character.id, holder.character.id}
    {%{hp: wizard_hp}, %{hp: holder_hp}} = {vitals(wizard), vitals(holder)}
    {x, y} = holder.position

    simulate_incoming_message(wizard.pid, %GroundSkillCast{
      skill_id: @storm_gust,
      level: 1,
      x: x,
      y: y
    })

    hit = next_hit(@storm_gust)
    assert hit.damage > 0

    case GameMode.mode() do
      :pre_renewal ->
        assert {hit.src_id, hit.target_id} == {holder_id, wizard_id}
        assert_eventually(fn -> vitals(wizard).hp <= wizard_hp - hit.damage end)

      :renewal ->
        assert {hit.src_id, hit.target_id} == {wizard_id, holder_id}
        assert_eventually(fn -> vitals(holder).hp <= holder_hp - hit.damage end)
        assert vitals(wizard).hp == wizard_hp
        assert charges(holder) == 2
    end
  end

  # A Wizard out of its own Storm Gust's reach, and a Soul Linker holding the two
  # charges of a level 7 Kaite. Only the Wizard's client passes its messages on.
  defp start_kaite_duel do
    :ok = MapFlags.set_runtime(@map, :pvp, true)
    wizard = start_player(@wizard, {150, 150}, %{"#{@fire_bolt}" => 1, "#{@storm_gust}" => 1})

    holder =
      start_player(@soul_linker, {157, 150}, %{"#{@kaite}" => 7}, [],
        connection_pid: silent_connection()
      )

    cast(holder, @kaite, 7, holder.character.id)
    assert_eventually(fn -> charges(holder) == 2 end)
    flush_packets()
    {wizard, holder}
  end

  defp start_player(class, position, learned_skills, attrs \\ [], opts \\ []) do
    character =
      insert(
        :character,
        Keyword.merge(
          [
            class: class,
            base_level: 99,
            job_level: 50,
            vit: 99,
            dex: 99,
            int: 99,
            hp: 3_000,
            sp: 500,
            learned_skills: Map.put(learned_skills, "1", 9)
          ],
          attrs
        )
      )

    start_player_session([character: character, map_name: @map, position: position] ++ opts)
  end

  defp silent_connection, do: spawn_link(fn -> receive do: (:stop -> :ok) end)

  defp cast(player, skill_id, level, target_id) do
    simulate_incoming_message(player.pid, %SkillCast{
      skill_id: skill_id,
      level: level,
      target_id: target_id
    })
  end

  # An aggressive monster next to the player, whose swings always hit.
  defp swing_at(%{position: {x, y}} = player, atk) do
    mob =
      start_mob_session(
        map_name: @map,
        position: {x + 1, y},
        atk: atk,
        atk2: atk,
        modes: [:aggressive, :can_attack],
        awake: true
      )

    stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
    Mimic.allow(HitCalculations, self(), mob.pid)
    MobSession.hard_think(mob.pid, player.character.id)
  end

  defp next_param(param) do
    assert_receive {:packet_sent, %ParamChange{var_id: ^param, value: value}, _channel}, 2_000
    value
  end

  defp next_hit(skill_id) do
    assert_receive {:packet_sent, %SkillDamage{skill_id: ^skill_id} = hit, _channel}, 6_000
    hit
  end

  defp vitals(player), do: get_player_state(player.pid).stats.current_state

  defp charges(player) do
    case StatusStorage.get_status(:player, player.character.id, :sc_kaite) do
      nil -> 0
      %{val2: charges} -> charges
    end
  end
end
