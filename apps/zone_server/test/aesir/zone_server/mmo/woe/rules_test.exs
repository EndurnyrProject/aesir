defmodule Aesir.ZoneServer.Mmo.Woe.RulesTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Relations
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Woe.CastleDb
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Mmo.Woe.Rules

  setup :set_mimic_from_context

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    :ok = MapFlags.reload()
    :ok
  end

  test "castle ground and active siege are distinct from ordinary PvP" do
    assert Rules.ground?("aldeg_cas01")
    refute Rules.active?("aldeg_cas01")

    :ok = MapFlags.set_runtime("prontera", :gvg, true)
    assert Rules.ground?("prontera")
    assert Rules.active?("prontera")

    refute Rules.ground?("pvp_y_1-2")
    refute Rules.active?("pvp_y_1-2")
  end

  test "WoE:TE maps, TE castles and battlegrounds are siege ground whatever the agit" do
    for agit <- [false, true], flag <- [:gvg_te, :gvg_te_castle, :battleground] do
      :ok = MapFlags.set_agit(agit)
      :ok = MapFlags.set_runtime("prontera", flag, true)
      assert Rules.ground?("prontera")
      :ok = MapFlags.clear_runtime("prontera", flag)
    end

    :ok = MapFlags.set_agit(false)
    refute Rules.ground?("prontera")
  end

  test "ordinary hits retain 80 percent while skills use 60 percent" do
    assert Rules.damage_rate(%{dmg_type: :physical, is_short: true, skill_id: nil}) == 80
    assert Rules.damage_rate(%{dmg_type: :physical, is_short: false, skill_id: nil}) == 80

    for dmg_type <- [:physical, :magic, :misc] do
      assert Rules.damage_rate(%{dmg_type: dmg_type, skill_id: 5}) == 60
    end

    assert Rules.damage_rate(%{
             dmg_type: :physical,
             skill_id: 263,
             from_caster?: true
           }) == 60

    assert Rules.damage_rate(%{
             dmg_type: :physical,
             skill_id: nil,
             basic_attack?: true,
             from_caster?: true
           }) == 80
  end

  @tag game_mode: :pre_renewal
  test "pre-renewal Gloria Domini and Gravitation Field ignore the siege rate" do
    assert Rules.damage_rate(%{dmg_type: :misc, skill_id: 367}) == 100
    assert Rules.damage_rate(%{dmg_type: :misc, skill_id: 484}) == 100
  end

  @tag game_mode: :renewal
  test "renewal Gloria Domini and Gravitation Field take the skill siege rate" do
    assert Rules.damage_rate(%{dmg_type: :magic, skill_id: 367}) == 60
    assert Rules.damage_rate(%{dmg_type: :magic, skill_id: 484}) == 60
  end

  test "the siege rate cuts once per type bit, in steps, and floors at 1" do
    weapon_misc = %{dmg_type: :misc, skill_id: 152, weapon_flag?: true}

    assert Rules.apply_rate(50, 60, weapon_misc) == 18
    assert Rules.apply_rate(28, 60, weapon_misc) == 9
    assert Rules.apply_rate(1, 60, weapon_misc) == 1
    assert Rules.apply_rate(30, 60, %{dmg_type: :misc, skill_id: 152}) == 18
    assert Rules.apply_rate(50, 100, weapon_misc) == 50
    assert Rules.apply_rate(0, 60, weapon_misc) == 0
  end

  test "unrestricted items remain usable while Endure status is blocked on castle ground" do
    assert Rules.item_allowed?(14_529, "aldeg_cas01")
    assert Rules.item_allowed?(605, "aldeg_cas01")

    refute Rules.status_allowed?(:sc_endure, "aldeg_cas01")
    assert Rules.item_allowed?(501, "aldeg_cas01")
    assert Rules.status_allowed?(:sc_blessing, "aldeg_cas01")
    assert Rules.item_allowed?(14_529, "prontera")
    assert Rules.item_allowed?(605, "prontera")
    assert Rules.status_allowed?(:sc_endure, "prontera")
  end

  describe "owner-aware hostility for guild-owned mobs" do
    test "a hit on a guild-owned mob outside active siege is rejected regardless of skill" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, false)

      target = guardian_combatant(guild_id: 7)

      assert Rules.validate_target(player_combatant(guild_id: 8), target, %{skill_id: nil}) ==
               {:error, :siege_inactive}

      assert Rules.validate_target(player_combatant(guild_id: 8), target, %{skill_id: 5}) ==
               {:error, :siege_inactive}
    end

    test "a same-guild hit on a guild-owned mob is rejected during active siege regardless of skill" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)

      attacker = player_combatant(guild_id: 7)
      target = guardian_combatant(guild_id: 7)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == {:error, :owner_guild}
      assert Rules.validate_target(attacker, target, %{skill_id: 5}) == {:error, :owner_guild}
    end

    test "a different-guild or guildless hit on a guild-owned mob is allowed during active siege" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)

      target = guardian_combatant(guild_id: 7)

      for guild_id <- [8, 0], skill_id <- [nil, 5] do
        attacker = player_combatant(guild_id: guild_id)
        assert Rules.validate_target(attacker, target, %{skill_id: skill_id}) == :ok
      end
    end

    test "a guild-owned mob attacking its own guild's player is rejected" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)
      attacker = guardian_combatant(guild_id: 7)
      target = player_combatant(guild_id: 7)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == {:error, :owner_guild}
    end

    test "a guild-owned mob attacking a different guild's player is allowed" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, true)
      attacker = guardian_combatant(guild_id: 7)
      target = player_combatant(guild_id: 8)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == :ok
    end

    test "a guild-owned mob attacks nobody off active siege ground" do
      :ok = MapFlags.set_runtime("aldeg_cas01", :gvg, false)
      attacker = guardian_combatant(guild_id: 7)

      for guild_id <- [8, 0] do
        assert Rules.validate_target(attacker, player_combatant(guild_id: guild_id), %{
                 skill_id: nil
               }) == {:error, :siege_inactive}
      end
    end
  end

  describe "allied guilds are friendly on the hostility seam" do
    setup do
      :ok = CastleDb.reload()
      :ok = CastleStore.init()
      {:ok, castle} = CastleDb.by_map("aldeg_cas01")

      :ok = MapFlags.set_runtime(castle.map, :gvg, true)
      :ok = CastleStore.set_siege(castle.id, true)
      :ok = CastleStore.set_emperium(castle.id, 20_001)
      :ok = CastleStore.hydrate(%{castle.id => castle_owner_row(7)})

      %{castle: castle}
    end

    test "an attacker allied to the castle owner is refused against the live Emperium", %{
      castle: castle
    } do
      stub(Relations, :friendly?, fn 7, 9 -> true end)
      stub(GuildManager, :get, fn 9 -> {:ok, guild_state(9)} end)

      attacker = player_combatant(guild_id: 9)
      target = emperium_combatant(castle)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == {:error, :owner_guild}
    end

    test "an attacker allied to the castle owner is refused against a guardian" do
      stub(Relations, :friendly?, fn 7, 9 -> true end)

      attacker = player_combatant(guild_id: 9)
      target = guardian_combatant(guild_id: 7)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == {:error, :owner_guild}
    end

    test "a guardian is refused against a player allied to its guild" do
      stub(Relations, :friendly?, fn 7, 9 -> true end)

      attacker = guardian_combatant(guild_id: 7)
      target = player_combatant(guild_id: 9)

      assert Rules.validate_target(attacker, target, %{skill_id: nil}) == {:error, :owner_guild}
    end
  end

  describe "a castle Emperium outside the siege" do
    setup do
      :ok = CastleDb.reload()
      :ok = CastleStore.init()
      {:ok, castle} = CastleDb.by_map("aldeg_cas01")
      :ok = MapFlags.set_runtime(castle.map, :gvg, false)
      %{castle: castle, target: emperium_combatant(castle)}
    end

    test "is no target, owned or not", ctx do
      stub(GuildManager, :get, fn 8 -> {:ok, guild_state(8)} end)

      for owner_row <- [nil, castle_owner_row(7)] do
        if owner_row, do: :ok = CastleStore.hydrate(%{ctx.castle.id => owner_row})

        for guild_id <- [8, 0] do
          assert Rules.validate_target(player_combatant(guild_id: guild_id), ctx.target, %{
                   skill_id: nil
                 }) == {:error, :siege_inactive}
        end
      end
    end
  end

  describe "the Emperium refuses skill hits unless the skill may target it" do
    setup do
      :ok = CastleDb.reload()
      :ok = CastleStore.init()
      {:ok, castle} = CastleDb.by_map("aldeg_cas01")

      :ok = MapFlags.set_runtime(castle.map, :gvg, true)
      :ok = CastleStore.set_siege(castle.id, true)
      :ok = CastleStore.set_emperium(castle.id, 20_001)
      :ok = CastleStore.hydrate(%{castle.id => castle_owner_row(7)})
      stub(GuildManager, :get, fn 8 -> {:ok, guild_state(8)} end)
      stub(Relations, :friendly?, fn 7, 8 -> false end)

      %{attacker: player_combatant(guild_id: 8), target: emperium_combatant(castle)}
    end

    test "a normal attack and Gravitation Field reach it, a plain skill does not", ctx do
      assert Rules.validate_target(ctx.attacker, ctx.target, %{skill_id: nil}) == :ok
      assert Rules.validate_target(ctx.attacker, ctx.target, %{skill_id: 484}) == :ok

      assert Rules.validate_target(ctx.attacker, ctx.target, %{skill_id: 5}) ==
               {:error, :skill_not_allowed}
    end

    @tag game_mode: :pre_renewal
    test "pre-renewal Triple Attack reaches it", ctx do
      assert Rules.validate_target(ctx.attacker, ctx.target, %{skill_id: 263}) == :ok
    end

    @tag game_mode: :renewal
    test "renewal Triple Attack is refused", ctx do
      assert Rules.validate_target(ctx.attacker, ctx.target, %{skill_id: 263}) ==
               {:error, :skill_not_allowed}
    end
  end

  defp player_combatant(guild_id: guild_id) do
    build(:player_combatant, unit_id: 10_001, map_name: "aldeg_cas01")
    |> Map.merge(%{
      guild_id: guild_id,
      social_root: {:player, 10_001},
      reward_root: {:player, 10_001}
    })
  end

  defp guardian_combatant(guild_id: guild_id) do
    build(:mob_combatant,
      unit_id: 20_101,
      monster_id: 1286,
      map_name: "aldeg_cas01"
    )
    |> Map.merge(%{guild_id: guild_id, social_root: {:mob, 20_101}, reward_root: nil})
  end

  defp emperium_combatant(castle) do
    build(:mob_combatant,
      unit_id: 20_001,
      monster_id: 1288,
      map_name: castle.map
    )
    |> Map.merge(%{social_root: {:mob, 20_001}, reward_root: nil})
  end

  defp castle_owner_row(guild_id) do
    %{guild_id: guild_id, economy: 0, defense: 0, invested_economy: 0, invested_defense: 0}
  end

  defp guild_state(id), do: build(:guild_state, guild_id: id, learned_skills: %{10_000 => 1})
end
