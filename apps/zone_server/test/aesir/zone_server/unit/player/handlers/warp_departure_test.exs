defmodule Aesir.ZoneServer.Unit.Player.Handlers.WarpDepartureTest do
  use Aesir.DataCase, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ChatNotice
  alias Aesir.Net.GuildActionResult
  alias Aesir.Net.GuildInviteResponse
  alias Aesir.Net.MapMove
  alias Aesir.Net.PartyActionResult
  alias Aesir.Net.PartyInviteResponse
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.Destination
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Unit.Player.Handlers.GuildHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.PartyHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    for map <- ["geffen", "prontera"] do
      :ets.insert(EtsTable.table_for(:map_cache), {map, MapData.new(map, 300, 300)})
    end

    :ok
  end

  defp session(attrs, session_attrs \\ []) do
    character = %Character{
      id: System.unique_integer([:positive]),
      name: "Leaver",
      sex: "M",
      class: 0,
      base_level: 50,
      job_level: 50,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      last_map: "prontera",
      last_x: 150,
      last_y: 150
    }

    player = PlayerState.new(character)
    stats = Calculator.calculate_stats(player.stats, character.id, [])
    player = struct!(%{player | stats: stats, pending_map_load: nil}, attrs)
    :ok = UnitRegistry.register_player(player, self())
    :ok = SpatialIndex.add_player(player.character_id, player.x, player.y, player.map_name)
    build(:session_state, [{:game_state, player} | session_attrs])
  end

  defp stub_destination(fields) do
    stub(Destination, :describe, fn map, x, y, _guild_id ->
      {:ok,
       struct!(
         %Destination{
           map: map,
           x: x,
           y: y,
           node: node(),
           vending: :ok,
           castle_regen?: false,
           endure_allowed?: true
         },
         fields
       )}
    end)
  end

  describe "a destination another server answers for" do
    test "the departure follows the answers, not this server's tables" do
      stub_destination(
        x: 77,
        y: 78,
        vending: {:error, :map_restricted},
        castle_regen?: true,
        endure_allowed?: false
      )

      shop = %{shop_id: "shop", title: "Pots", items: []}
      state = session(%{vending_shop: shop})
      id = state.game_state.character_id
      :ok = StatusStorage.apply_status(:player, id, :sc_endure, duration: 10_000)

      assert {:ok, warped} = WarpHandler.warp(state, "geffen", 100, 120)

      assert {warped.game_state.x, warped.game_state.y} == {77, 78}
      assert warped.game_state.vending_shop == nil
      assert warped.castle_regen_map == "geffen"
      refute StatusStorage.has_status?(:player, id, :sc_endure)

      assert_received {:send, _,
                       {_, %ChatNotice{kind: :ERROR, text: "You can't open a shop on this map"}}}

      assert_received {:send, :control, {:map_move, %MapMove{map_name: "geffen", x: 77, y: 78}}}
    end

    test "a player is not moved to a map another server runs" do
      stub_destination(node: :zone@elsewhere)
      state = session(%{}, pending_party_invite: party_invite(build(:player_state)))

      assert WarpHandler.warp(state, "geffen", 100, 120) == {:error, :map_unavailable, state}

      assert {:ok, {_, _, "prontera"}} =
               SpatialIndex.get_unit_position(:player, state.game_state.character_id)

      refute_received {:send, _, _}
      refute_received {:"$gen_cast", _}
    end
  end

  describe "finish_arrival/1" do
    test "grants the castle bonus from the castle's live owner" do
      stub(CastleStore, :owned_by_guild?, fn "prontera", 10 -> true end)

      assert %{castle_regen_map: "prontera"} =
               WarpHandler.finish_arrival(session(%{guild_id: 10}))
    end

    test "recalculates the player where it stands without a second departure" do
      state = session(%{}, castle_regen_map: "prontera")

      assert WarpHandler.finish_arrival(state) == state

      assert_received {:"$gen_cast", {:stats, :recalculate}}
      refute_received {:"$gen_cast", {:stats, :recalculate}}
      refute_received {:send, _, _}

      assert {:ok, {_, _, "prontera"}} =
               SpatialIndex.get_unit_position(:player, state.game_state.character_id)
    end
  end

  describe "pending requests of a player leaving its map" do
    setup do
      character = Factory.insert(:starting_character, guild_id: 6)
      asker = PlayerState.new(character)
      :ok = UnitRegistry.register_player(asker, self())
      %{asker: asker}
    end

    for destination <- ["geffen", "prontera"] do
      test "a warp to #{destination} refuses them and tells who asked", %{asker: asker} do
        state = session(%{}, pending(asker))

        assert {:ok, warped} = WarpHandler.warp(state, unquote(destination), 100, 120)

        assert_refused(warped)
        refute_received {:send, _, {_, %PartyActionResult{}}}
        refute_received {:send, _, {_, %GuildActionResult{}}}
      end
    end

    test "a logout refuses them", %{asker: asker} do
      log_out(%{}, asker)

      assert_told_refused()
    end

    for loading <- [:login, :warp] do
      test "a logout during a #{loading} map load tells nobody", %{asker: asker} do
        log_out(%{pending_map_load: unquote(loading)}, asker)

        refute_received {:"$gen_cast", {:send_packet, _}}
      end
    end

    test "those received while the player loads a map outlive a second warp", %{asker: asker} do
      state = session(%{pending_map_load: :warp}, pending(asker))

      assert {:ok, warped} = WarpHandler.warp(state, "geffen", 100, 120)

      assert Map.take(warped, Keyword.keys(pending(asker))) |> Map.values() |> Enum.all?()
      refute_received {:"$gen_cast", {:send_packet, _}}
    end

    test "a player who joined a party since does not report its old party invite", %{asker: asker} do
      state = session(%{party_id: 9}, pending_party_invite: party_invite(asker))

      assert {:ok, %{pending_party_invite: nil}} =
               WarpHandler.warp(state, "prontera", 100, 120)

      refute_received {:"$gen_cast", {:send_packet, _}}
    end
  end

  test "declining a party or guild invite tells the inviter" do
    asker = build(:player_state)
    :ok = UnitRegistry.register_player(asker, self())

    state =
      session(%{},
        pending_party_invite: party_invite(asker),
        pending_guild_invite: guild_invite(asker)
      )

    {:noreply, state} =
      PartyHandler.handle_invite_response(%PartyInviteResponse{party_id: 7, accept: false}, state)

    {:noreply, _state} =
      GuildHandler.handle_invite_response(%GuildInviteResponse{guild_id: 8, accept: false}, state)

    assert_told_party_refused()
    assert_told_guild_refused()
  end

  defp log_out(attrs, asker) do
    stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, nil} end)
    stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, nil} end)
    stub(StatusPersistence, :save_statuses, fn _ -> :ok end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _ -> :ok end)
    state = session(attrs, [{:connection_monitor_ref, make_ref()} | pending(asker)])

    assert :ok = PlayerSession.terminate(:normal, state)
  end

  defp pending(asker) do
    [
      pending_party_invite: party_invite(asker),
      pending_guild_invite: guild_invite(asker),
      pending_alliance_request: %{
        from_guild_id: 6,
        from_guild_name: "Askers",
        requester_char_id: asker.character_id
      }
    ]
  end

  defp party_invite(asker), do: %{party_id: 7, inviter_char_id: asker.character_id, owner: self()}
  defp guild_invite(asker), do: %{guild_id: 8, inviter_char_id: asker.character_id, owner: self()}

  defp assert_refused(state) do
    assert state.pending_party_invite == nil
    assert state.pending_guild_invite == nil
    assert state.pending_alliance_request == nil
    assert_told_refused()
  end

  defp assert_told_refused do
    assert_told_party_refused()
    assert_told_guild_refused()

    assert_received {:"$gen_cast",
                     {:send_packet,
                      %GuildActionResult{
                        action: "alliance_result",
                        success: false,
                        error: :GUILD_ERR_ALLIANCE_DECLINED
                      }}}
  end

  defp assert_told_party_refused do
    assert_received {:"$gen_cast",
                     {:send_packet,
                      %PartyActionResult{
                        action: "invite_result",
                        success: false,
                        error: :INVITE_DECLINED,
                        target_name: "Leaver"
                      }}}
  end

  defp assert_told_guild_refused do
    assert_received {:"$gen_cast",
                     {:send_packet,
                      %GuildActionResult{
                        action: "invite_result",
                        success: false,
                        error: :GUILD_ERR_INVITE_DECLINED
                      }}}
  end
end
