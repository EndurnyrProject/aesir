defmodule Aesir.ZoneServer.Mmo.Skills.LordKnight.LkTensionrelaxTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestWait

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.QuestPersistence
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    Aesir.TestEtsSetup.setup_ets_tables(%{})
    Mimic.copy(Persistence)
    Mimic.copy(CharacterPersistence)
    Mimic.copy(StatusPersistence)
    Mimic.copy(QuestPersistence)
    stub(Persistence, :load_inventory, fn _ -> [] end)
    stub(CharacterPersistence, :update_stats, fn _id, _changes, _opts -> {:ok, %Character{}} end)

    stub(CharacterPersistence, :update_character, fn _id, _changes, _opts ->
      {:ok, %Character{}}
    end)

    stub(StatusPersistence, :restore_on_spawn, fn state -> state end)
    stub(StatusPersistence, :save_statuses, fn _ -> :ok end)
    stub(SkillCooldownPersistence, :restore_on_spawn, fn state -> state end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _game_state -> :ok end)
    stub(QuestPersistence, :load_on_spawn, fn state -> state end)
    stub(Auth, :get_account!, fn _ -> %Account{group_id: 0} end)
    :ok
  end

  test "a cast from the owning session applies the buff and sits after mailbox processing" do
    character = %Character{
      id: 5_114,
      account_id: 5_115,
      name: "LK",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      sex: "M",
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 90,
      job_level: 50,
      class: 7,
      sp: 100
    }

    {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})
    GenServer.cast(pid, {:skill, {:auto_cast, 358, 1, :self}})

    assert_eventually(fn ->
      StatusStorage.has_status?(:player, character.id, :sc_tensionrelax) and
        PlayerSession.get_state(pid).game_state.action_state == :sitting
    end)
  end
end
