defmodule Aesir.ZoneServer.Unit.Player.JailPersistenceTest do
  use Aesir.DataCase, async: false
  use Mimic

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Registry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  @moduletag :capture_log

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Registry.load_definitions()

    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        userid: "statususer",
        user_pass: "password",
        sex: "M",
        email: "status@example.com"
      })
      |> Repo.insert()

    {:ok, character} =
      Character.new(%{
        account_id: account.id,
        char_num: 0,
        name: "StatusChar",
        class: 0,
        str: 5,
        agi: 5,
        vit: 5,
        int: 5,
        dex: 5,
        luk: 5,
        hp: 100,
        max_hp: 150,
        sp: 50,
        max_sp: 75,
        last_map: "prontera.gat",
        last_x: 100,
        last_y: 200,
        base_exp: 0,
        job_exp: 0
      })
      |> Repo.insert()

    player = PlayerState.new(character)
    :ok = UnitRegistry.register_player(player, self())
    stub(StatusSync, :send_stat_updates, fn _, _ -> :ok end)
    stub(StatusSync, :send_param, fn _, _, _ -> :ok end)
    %{id: character.id, player: player}
  end

  test "a prisoner keeps the cell through death and cannot be recalled off the map", %{
    id: id,
    player: player
  } do
    for name <- ["sec_pri", "geffen"] do
      :ets.insert(EtsTable.table_for(:map_cache), {name, MapData.new(name, 300, 300)})
    end

    prisoner = %{player | map_name: "sec_pri", x: 49, y: 75, save_map: "geffen"}
    dead = put_in(%{prisoner | action_state: :dead}.stats.current_state.hp, 0)
    nosave = fn _, :nosave -> true end
    assert {"geffen", _, _} = PlayerState.saved_point(dead, nosave)
    :ok = Interpreter.apply_status(:player, id, :sc_jailed, val1: 2)
    assert {"sec_pri", 49, 75} = PlayerState.saved_point(dead, nosave)
    assert {"sec_pri", 49, 75} = PlayerState.saved_point(prisoner, nosave)
    state = %SessionState{game_state: dead, connection_pid: self()}
    assert {:error, :warp_restricted, revived} = WarpHandler.recall(state, "geffen", 25, 30)
    assert revived.game_state.stats.current_state.hp > 0
    assert {:error, :warp_restricted, ^revived} = WarpHandler.warp(revived, "geffen", 25, 30)
    assert {:ok, moved} = WarpHandler.warp(revived, "sec_pri", 24, 75)
    assert moved.game_state.x == 24
  end

  test "jail starts on a corpse and survives death, clearing and dispel", %{
    id: id,
    player: player
  } do
    dead = put_in(%{player | action_state: :dead}.stats.current_state.hp, 0)
    UnitRegistry.update_unit_state(:player, id, dead)
    assert {:error, :target_dead} = Interpreter.apply_status(:player, id, :sc_blessing, val1: 1)
    assert :ok = Interpreter.apply_status(:player, id, :sc_jailed, val1: 2)
    Interpreter.remove_on_death(:player, id)
    ClearBuffs.clear({:player, id}, [:buffs, :debuffs, :refresh, :hermode])
    Dispel.dispel({:player, id})
    assert Interpreter.has_active_flag?(:player, id, :no_warp)
  end

  test "a restored sentence retains the original cell and partial first minute", %{
    id: id,
    player: player
  } do
    assert :ok =
             Interpreter.apply_status(:player, id, :sc_jailed,
               val1: 3,
               val3: 44,
               val4: 137,
               return_map: "geffen",
               first_tick: 30_000
             )

    jail = StatusStorage.get_status(:player, id, :sc_jailed)
    assert jail.tick == 60_000
    assert jail.expires_at == nil
    StatusPersistence.save_statuses(id)
    StatusStorage.clear_unit_statuses(:player, id)
    StatusPersistence.restore_on_spawn(%{game_state: player, connection_pid: self()})

    assert %{val1: 3, val3: 44, val4: 137, return_map: "geffen", next_tick_at: at} =
             StatusStorage.get_status(:player, id, :sc_jailed)

    assert at >= jail.next_tick_at
    assert at <= System.monotonic_time(:millisecond) + 30_000
  end
end
