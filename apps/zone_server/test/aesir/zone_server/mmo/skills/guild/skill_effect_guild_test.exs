defmodule Aesir.ZoneServer.Mmo.Skills.Guild.SkillEffectGuildTest do
  @moduledoc """
  A guild skill shows its own effect once, on a caster whose guild exists,
  before any guildmate is reached. Restore then shows Heal's number on each
  guildmate from that guildmate's own session: the HP and SP it actually
  regained from 90% of its maximums.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Member
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdBattleorder
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdEmergencycall
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdRestore
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GuildArea
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @guild_id 7
  @heal 28

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    test_pid = self()

    stub(Broadcast, :to_in_range, fn
      map, x, y, _range, %SkillEffect{} = packet ->
        send(test_pid, {:effect, {map, x, y}, packet})
        :ok

      _map, _x, _y, _range, _packet ->
        :ok
    end)

    stub(CharacterPersistence, :update_stats, fn _id, _attrs, _opts -> :ok end)
    :ok
  end

  test "the caster shows the guild skill once" do
    master = register(player(@guild_id, {100, 100}))
    member = register(player(@guild_id, {103, 100}))
    stub_guild(master, [master, member])

    assert {:ok, _caster} = GdBattleorder.cast(master, :self, 1, GdBattleorder.definition())

    master_id = master.character_id
    assert_received {:effect, {"prontera", 100, 100}, %SkillEffect{skill_id: 10_010} = effect}
    assert %{src_id: ^master_id, target_id: ^master_id, level: 1, result: 1} = effect
    refute_received {:effect, _origin, %SkillEffect{}}
    assert StatusStorage.has_status?(:player, member.character_id, :sc_battleorder)
  end

  test "Urgent Call shows the skill once on the caster whose guild exists" do
    master = register(player(@guild_id, {100, 100}))
    stub_guild(master, [master])

    assert {:ok, _caster} = GdEmergencycall.cast(master, :self, 1, GdEmergencycall.definition())

    master_id = master.character_id

    assert_received {:effect, {"prontera", 100, 100},
                     %SkillEffect{skill_id: 10_013, src_id: ^master_id, target_id: ^master_id}}

    refute_received {:effect, _origin, %SkillEffect{}}
  end

  test "a caster whose guild is gone shows nothing" do
    guildless = register(player(0, {100, 100}))
    orphan = register(player(@guild_id, {110, 100}))
    stub(GuildManager, :get, fn @guild_id -> {:error, :not_found} end)

    assert {:ok, _caster} = GdBattleorder.cast(guildless, :self, 1, GdBattleorder.definition())
    assert {:ok, _caster} = GdEmergencycall.cast(orphan, :self, 1, GdEmergencycall.definition())

    refute_received {:effect, _origin, %SkillEffect{}}
  end

  test "Restore shows its own effect and leaves Heal's number to each guildmate's session" do
    master = register(player(@guild_id, {100, 100}), relay(:master))
    member = register(player(@guild_id, {103, 100}), relay(:member))
    stub_guild(master, [master, member])

    assert {:ok, _caster} = GdRestore.cast(master, :self, 1, GdRestore.definition())

    master_id = master.character_id
    assert_received {:effect, _origin, %SkillEffect{skill_id: 10_012, src_id: ^master_id}}
    refute_received {:effect, _origin, %SkillEffect{}}

    assert_receive {:master, {:"$gen_cast", {:unit, {:percent_restore, 90, 90, ^master_id}}}}
    assert_receive {:member, {:"$gen_cast", {:unit, {:percent_restore, 90, 90, ^master_id}}}}
  end

  test "guildmates on PvP ground without guilds, or on another battleground team, get nothing" do
    master = register(player(@guild_id, {100, 100}, battleground_team_id: 1))
    teammate = register(player(@guild_id, {101, 100}, battleground_team_id: 1))
    rival = register(player(@guild_id, {102, 100}, battleground_team_id: 2))
    stub_guild(master, [master, teammate, rival])
    stub_map_flags(%{battleground: true})

    assert {:ok, _caster} = GdBattleorder.cast(master, :self, 1, GdBattleorder.definition())

    assert StatusStorage.has_status?(:player, master.character_id, :sc_battleorder)
    assert StatusStorage.has_status?(:player, teammate.character_id, :sc_battleorder)
    refute StatusStorage.has_status?(:player, rival.character_id, :sc_battleorder)

    stub_map_flags(%{pvp: true, pvp_noguild: true})

    assert {:ok, _caster} = GdRestore.cast(master, :self, 1, GdRestore.definition())

    master_id = master.character_id
    assert_received {:"$gen_cast", {:unit, {:percent_restore, 90, 90, ^master_id}}}
    refute_received {:"$gen_cast", {:unit, {:percent_restore, _hp, _sp, _source}}}
  end

  @tag :capture_log
  test "Restore shows Heal's number on each member with the amount that member actually regained" do
    full_hp = session(vitals(1_000, 1_000, 100, 70), {100, 100})
    missing_hp = session(vitals(1_000, 50, 100, 0), {104, 100})

    assert {:noreply, full_after} = HealthHandler.percent_restore(90, 90, 1, full_hp)
    assert {:noreply, missing_after} = HealthHandler.percent_restore(90, 90, 1, missing_hp)

    assert %{hp: 1_000, sp: 100} = full_after.game_state.stats.current_state
    assert %{hp: 950, sp: 90} = missing_after.game_state.stats.current_state
    assert heal_effect(full_hp) == %{level: 30, src_id: 1, origin: {"prontera", 100, 100}}
    assert heal_effect(missing_hp) == %{level: 990, src_id: 1, origin: {"prontera", 104, 100}}
  end

  @tag :capture_log
  test "Frenzy stops only the HP part, and No Recovery stops neither" do
    frenzied = session(vitals(1_000, 500, 100, 0), {100, 100})
    no_recovery = session(vitals(1_000, 500, 100, 0), {104, 100})
    :ok = StatusStorage.apply_status(:player, frenzied.game_state.character_id, :sc_berserk)

    :ok =
      StatusStorage.apply_status(
        :player,
        no_recovery.game_state.character_id,
        :sc_norecover_state
      )

    assert {:noreply, frenzied_after} = HealthHandler.percent_restore(90, 90, 1, frenzied)
    assert {:noreply, no_recovery_after} = HealthHandler.percent_restore(90, 90, 1, no_recovery)

    assert %{hp: 500, sp: 90} = frenzied_after.game_state.stats.current_state
    assert %{hp: 1_000, sp: 90} = no_recovery_after.game_state.stats.current_state
    assert %{level: 90} = heal_effect(frenzied)
    assert %{level: 590} = heal_effect(no_recovery)
  end

  test "a dead member, or one at zero HP not yet marked dead, regains nothing and shows no effect" do
    dead = session(vitals(1_000, 0, 100, 0), {100, 100}, action_state: :dead)
    dying = session(vitals(1_000, 0, 100, 0), {104, 100}, action_state: :attacking)

    assert {:noreply, ^dead} = HealthHandler.percent_restore(90, 90, 1, dead)
    assert {:noreply, ^dying} = HealthHandler.percent_restore(90, 90, 1, dying)
    refute_received {:effect, _origin, %SkillEffect{}}
  end

  test "a member who logged out gets no effect and nothing raises" do
    gone = player(@guild_id, {100, 100})
    dead_pid = spawn(fn -> :ok end)
    ref = Process.monitor(dead_pid)
    assert_receive {:DOWN, ^ref, :process, ^dead_pid, _reason}
    :ok = UnitRegistry.register_player(gone, dead_pid)

    assert :ok = GuildArea.percent_restore(gone.character_id, 90, 90, 1)

    assert :ok =
             GuildArea.percent_restore(System.unique_integer([:positive]) + 1_000_000, 90, 90, 1)

    refute_received {:effect, _origin, %SkillEffect{}}
  end

  defp player(guild_id, {x, y}, attrs \\ []) do
    stats = %{combat_stats: %CombatStats{}}
    build(:player_state, Map.new([guild_id: guild_id, x: x, y: y, stats: stats] ++ attrs))
  end

  defp register(player, pid \\ self()) do
    :ok = UnitRegistry.register_player(player, pid)
    :ok = SpatialIndex.add_unit(:player, player.character_id, player.x, player.y, "prontera")
    player
  end

  defp relay(tag) do
    test_pid = self()
    spawn_link(fn -> relay_loop(test_pid, tag) end)
  end

  defp relay_loop(test_pid, tag) do
    receive do
      message ->
        send(test_pid, {tag, message})
        relay_loop(test_pid, tag)
    end
  end

  defp stub_map_flags(flags) do
    stub(MapFlags, :get, fn
      "prontera", flag when is_map_key(flags, flag) -> Map.fetch!(flags, flag)
      map_name, flag -> call_original(MapFlags, :get, [map_name, flag])
    end)
  end

  defp stub_guild(master, members) do
    members =
      members
      |> Enum.with_index()
      |> Map.new(fn {%{character_id: id}, slot} ->
        {id, %{Member.new(id, "m#{id}", 50, true, 19) | slot: slot}}
      end)

    guild = %GuildState{
      guild_id: @guild_id,
      name: "G",
      master_char_id: master.character_id,
      members: members
    }

    stub(GuildManager, :get, fn @guild_id -> {:ok, guild} end)
  end

  defp vitals(max_hp, hp, max_sp, sp) do
    %{
      combat_stats: %CombatStats{},
      current_state: %CurrentState{hp: hp, sp: sp},
      derived_stats: %DerivedStats{max_hp: max_hp, max_sp: max_sp}
    }
  end

  defp session(stats, position, attrs \\ []) do
    game_state = register(player(@guild_id, position, [stats: stats] ++ attrs))
    build(:session_state, game_state: game_state)
  end

  defp heal_effect(%{game_state: %{character_id: target_id}}) do
    assert_received {:effect, origin,
                     %SkillEffect{skill_id: @heal, target_id: ^target_id, result: 1} = effect}

    %{level: effect.level, src_id: effect.src_id, origin: origin}
  end
end
