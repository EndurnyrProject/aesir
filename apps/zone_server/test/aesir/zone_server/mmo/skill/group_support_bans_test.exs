defmodule Aesir.ZoneServer.Mmo.Skill.GroupSupportBansTest do
  # Hermode's field registers on a per-test skill-unit manager and its real
  # status applies run like the existing Hermode suite, which is sync.
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AlAngelus
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsAdrenaline
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsOverthrust
  alias Aesir.ZoneServer.Mmo.Skills.Clown.CgHermode
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdBattleorder
  alias Aesir.ZoneServer.Mmo.Skills.Other.CashBlessing
  alias Aesir.ZoneServer.Mmo.Skills.Priest.PrRedemptio
  alias Aesir.ZoneServer.Mmo.Skills.Sniper.SnWindwalk
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.GuildAuraSource
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  @party_id 10
  @guild_id 5

  describe "party buffs" do
    test "a :pvp-banned caster in a party buffs nobody, itself included; alone it buffs itself" do
      capture_applies()
      stub_party([1, 2])
      register(player(2, 11, 10, party_id: @party_id))

      banned = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp]))
      assert {:ok, _} = AlAngelus.cast(banned, :self, 1, AlAngelus.definition())
      refute_received {:applied, _id, :sc_angelus}

      solo = %{banned | party_id: 0}
      assert {:ok, _} = AlAngelus.cast(solo, :self, 1, AlAngelus.definition())
      assert_received {:applied, 1, :sc_angelus}
      refute_received {:applied, 2, :sc_angelus}
    end

    test "a :pvm ban leaves party buffs alone and an immune member still receives Angelus" do
      capture_applies()
      stub_party([1, 2])
      register(player(2, 11, 10, party_id: @party_id, attack_immune: true))

      caster = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvm]))
      assert {:ok, _} = AlAngelus.cast(caster, :self, 1, AlAngelus.definition())
      assert_received {:applied, 1, :sc_angelus}
      assert_received {:applied, 2, :sc_angelus}
    end

    test "party splash: a banned caster's Wind Walk reaches nobody" do
      capture_applies()
      stub_party([1, 2])
      register(player(2, 11, 10, party_id: @party_id))

      banned = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp]))
      assert {:ok, _} = SnWindwalk.cast(banned, :self, 1, SnWindwalk.definition())
      refute_received {:applied, _id, :sc_windwalk}
    end

    test "Adrenaline Rush by a banned caster reaches no axe-wielding member, nor the caster" do
      capture_applies()
      stub_party([1, 2])
      register(axe(player(2, 11, 10, party_id: @party_id)))

      banned = register(axe(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp])))
      assert {:ok, _} = BsAdrenaline.cast(banned, :self, 1, BsAdrenaline.definition())
      refute_received {:applied, _id, :sc_adrenaline}
    end

    test "Power Thrust by a banned caster in a party reaches no armed member, nor the caster" do
      capture_applies()
      stub_party([1, 2])
      register(axe(player(2, 11, 10, party_id: @party_id)))

      banned = register(axe(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp])))
      assert {:ok, _} = BsOverthrust.cast(banned, :self, 1, BsOverthrust.definition())
      refute_received {:applied, _id, :sc_overthrust}
    end

    test "a cash party buff by a banned caster reaches nobody" do
      stub_party([1, 2])
      member = register(player(2, 11, 10, party_id: @party_id))
      banned = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp]))
      reject(&StatusInterpreter.apply_status_with_events/4)

      refute Targeting.cash_party_recipient?(banned, banned)
      refute Targeting.cash_party_recipient?(banned, member)

      assert [] =
               PartyBuff.apply_cash(banned, CashBlessing.definition(), val1: 1, duration: 1_000)
    end
  end

  describe "guild support" do
    setup do
      stub(GuildManager, :get, fn @guild_id -> {:ok, %{master_char_id: 1}} end)
      :ok
    end

    test "Battle Orders by a banned master reaches no guildmate; an immune one still gets it" do
      capture_applies()
      register(player(2, 11, 10, guild_id: @guild_id, attack_immune: true))

      master = register(player(1, 10, 10, guild_id: @guild_id))
      assert {:ok, _} = GdBattleorder.cast(master, :self, 1, GdBattleorder.definition())
      assert_received {:applied, 1, :sc_battleorder}
      assert_received {:applied, 2, :sc_battleorder}

      banned = register(%{master | combat_bans: MapSet.new([:pvp])})
      assert {:ok, _} = GdBattleorder.cast(banned, :self, 1, GdBattleorder.definition())
      refute_received {:applied, _id, :sc_battleorder}
    end

    test "Leadership skips members blocked against the guild master; immunity does not" do
      capture_applies()
      register(player(2, 11, 10, guild_id: @guild_id, attack_immune: true))
      master = register(player(1, 10, 10, guild_id: @guild_id))

      GuildAuraSource.on_tick({:player, 1}, %{val1: 1}, %{target_id: 1})
      assert_received {:applied, 2, :sc_gd_leadership}

      register(%{master | combat_bans: MapSet.new([:pvp])})
      GuildAuraSource.on_tick({:player, 1}, %{val1: 1}, %{target_id: 1})
      refute_received {:applied, _id, :sc_gd_leadership}
    end
  end

  test "Redemptio by a banned priest counts no corpse and applies no penalties in the skill effect" do
    stub_party([1, 2])
    corpse = %{player(2, 11, 10, party_id: @party_id) | action_state: :dead}
    register(put_in(corpse.stats.current_state.hp, 0))
    reject(&PlayerSession.resurrect/3)

    priest = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp]))

    assert {:failed, ^priest, :no_targets} =
             PrRedemptio.cast(priest, :self, 1, PrRedemptio.definition())
  end

  describe "Wand of Hermode" do
    setup do
      :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 30, 30)})
      manager = start_supervised!({Manager, name: nil, schedule_tick: fn _, _ -> :ok end})
      Process.put({Manager, :server}, manager)
      :ok
    end

    @tag game_mode: :renewal
    test "renewal: a banned caster grants Hermode to no ally, itself included" do
      register(player(2, 11, 10, party_id: @party_id))
      register(player(3, 10, 11, guild_id: @guild_id))

      banned =
        register(player(1, 10, 10, party_id: @party_id, guild_id: @guild_id, combat_bans: [:pvp]))

      assert {:ok, _} = CgHermode.cast(banned, :self, 1, CgHermode.definition())
      for id <- 1..3, do: refute(StatusStorage.has_status?(:player, id, :sc_hermode))
    end

    @tag game_mode: :pre_renewal
    test "classic: a banned caster's field does not strip an ally's buffs on entry" do
      register(player(2, 11, 10, party_id: @party_id))

      assert :ok =
               StatusInterpreter.apply_status(:player, 2, :sc_blessing, caster_id: 2, val1: 10)

      banned = register(player(1, 10, 10, party_id: @party_id, combat_bans: [:pvp]))
      assert {:ok, _} = CgHermode.cast(banned, :self, 1, CgHermode.definition())
      assert StatusStorage.has_status?(:player, 2, :sc_blessing)
    end
  end

  defp capture_applies do
    test_pid = self()

    stub(StatusInterpreter, :apply_status, fn :player, id, status, _params ->
      send(test_pid, {:applied, id, status})
      :ok
    end)
  end

  defp stub_party(member_ids) do
    party = %PartyState{
      party_id: @party_id,
      name: "Support",
      leader_char_id: hd(member_ids),
      exp_share: false,
      item_pickup_share: false,
      members: Map.new(member_ids, &{&1, Member.new(&1, "Char#{&1}", 99, true, "prontera")})
    }

    stub(PartyManager, :get, fn @party_id -> {:ok, party} end)
  end

  defp player(id, x, y, attrs) do
    {bans, attrs} = Keyword.pop(attrs, :combat_bans, [])

    %Character{
      id: id,
      account_id: id,
      name: "Support #{id}",
      class: 4020,
      base_level: 80,
      job_level: 50,
      sex: "M",
      last_map: "prontera",
      last_x: x,
      last_y: y,
      str: 10,
      agi: 10,
      vit: 0,
      int: 10,
      dex: 10,
      luk: 0
    }
    |> PlayerState.new()
    |> struct!([combat_bans: MapSet.new(bans)] ++ attrs)
  end

  defp axe(%PlayerState{stats: stats} = player),
    do: %{player | stats: %{stats | equipment: %Equipment{right_hand: 1301}}}

  defp register(%PlayerState{} = player) do
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    player
  end
end
