defmodule Aesir.ZoneServer.Unit.Player.PlayerSessionTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Auth
  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.MapLoaded
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsRepairweapon
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.NpcInteractionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.QuestPersistence
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionState.PendingSkillTextInput
  alias Aesir.ZoneServer.Unit.Player.SkillCooldownPersistence
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.Player.Stats.Equipment
  alias Aesir.ZoneServer.Unit.Player.Stats.EquipmentFold
  alias Aesir.ZoneServer.Unit.Player.StatusPersistence
  alias Aesir.ZoneServer.Unit.Player.StatusSync
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # Test helper GenServer for receiving cast messages
  defmodule TestPlayerSession do
    use GenServer

    def init(test_pid) do
      {:ok, test_pid}
    end

    def handle_cast({:send_packet, packet}, test_pid) do
      send(test_pid, {:vanish_packet, packet})
      {:noreply, test_pid}
    end
  end

  defmodule ResurrectionSource do
    use GenServer

    alias Aesir.ZoneServer.Unit.Player.PlayerState
    alias Aesir.ZoneServer.Unit.SpatialIndex
    alias Aesir.ZoneServer.Unit.UnitRegistry

    def start_link(%PlayerState{} = game_state), do: GenServer.start_link(__MODULE__, game_state)

    def get_state(pid), do: GenServer.call(pid, :get_state)
    def warp(pid, map_name), do: GenServer.cast(pid, {:warp, map_name})

    @impl true
    def init(%PlayerState{} = game_state) do
      :ok = UnitRegistry.register_player(game_state, self())

      :ok =
        SpatialIndex.add_player(
          game_state.character_id,
          game_state.x,
          game_state.y,
          game_state.map_name
        )

      {:ok, game_state}
    end

    @impl true
    def handle_call(:get_state, _from, game_state),
      do: {:reply, %{game_state: game_state}, game_state}

    @impl true
    def handle_cast({:warp, map_name}, game_state) do
      :ok = SpatialIndex.remove_player(game_state.character_id)

      game_state = PlayerState.relocate(game_state, map_name, game_state.x, game_state.y)
      :ok = UnitRegistry.update_unit_state(:player, game_state.character_id, game_state)

      {:noreply, game_state}
    end

    def handle_cast(_message, game_state), do: {:noreply, game_state}
  end

  defmodule ExitingSession do
    use GenServer

    def start, do: GenServer.start(__MODULE__, :ok)

    @impl true
    def init(:ok), do: {:ok, :ok}

    @impl true
    def handle_call(_message, _from, state), do: {:stop, :shutdown, state}
  end

  defmodule ResurrectionCaller do
    use GenServer

    alias Aesir.ZoneServer.Unit.Player.PlayerSession
    alias Aesir.ZoneServer.Unit.Player.PlayerState
    alias Aesir.ZoneServer.Unit.SpatialIndex
    alias Aesir.ZoneServer.Unit.UnitRegistry

    def start_link(%PlayerState{} = game_state, target_pid),
      do: GenServer.start_link(__MODULE__, {game_state, target_pid})

    # A generous timeout: resurrection validation is pull-based over ETS with no
    # cross-session call-back, so this cannot deadlock. The default-length budget
    # still fails a genuine cyclic call while absorbing full-suite scheduler jitter
    # that a tight 500ms budget turned into a flake.
    def resurrect(pid), do: GenServer.call(pid, :resurrect, 5_000)

    @impl true
    def init({%PlayerState{} = game_state, target_pid}) do
      :ok = UnitRegistry.register_player(game_state, self())

      :ok =
        SpatialIndex.add_player(
          game_state.character_id,
          game_state.x,
          game_state.y,
          game_state.map_name
        )

      {:ok, %{game_state: game_state, target_pid: target_pid}}
    end

    @impl true
    def handle_call(:resurrect, _from, %{game_state: game_state, target_pid: target_pid} = state) do
      {:reply, PlayerSession.resurrect(target_pid, game_state.character_id, 30), state}
    end

    # The packets of what it sees nearby.
    @impl true
    def handle_cast({:send_packet, _packet}, state), do: {:noreply, state}
  end

  setup :verify_on_exit!
  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(Auth, :get_account!, fn _ -> %Account{group_id: 0} end)
    stub(Persistence, :load_inventory, fn _char_id -> [] end)
    stub(StatusPersistence, :restore_on_spawn, fn state -> state end)
    stub(StatusPersistence, :save_statuses, fn _char_id -> :ok end)
    stub(SkillCooldownPersistence, :restore_on_spawn, fn state -> state end)
    stub(SkillCooldownPersistence, :save_cooldowns, fn _game_state -> :ok end)
    stub(QuestPersistence, :load_on_spawn, fn state -> state end)

    character = %Character{
      id: 1,
      account_id: 100,
      name: "TestPlayer",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      class: 1,
      base_level: 99,
      job_level: 50,
      sex: "M",
      head_top: 1,
      head_mid: 0,
      head_bottom: 0,
      hair_color: 0,
      clothes_color: 0,
      str: 10,
      agi: 10,
      vit: 10,
      int: 10,
      dex: 10,
      luk: 10
    }

    {:ok, character: character}
  end

  describe "init/1" do
    test "rejects invalid persisted identity before registration and status restoration", %{
      character: character
    } do
      invalid_character = %{character | sex: "X"}
      reject(&StatusPersistence.restore_on_spawn/1)

      assert {:stop, :invalid_identity} =
               PlayerSession.init(%{character: invalid_character, connection_pid: self()})

      assert {:error, :not_found} = UnitRegistry.get_unit(:player, character.id)
    end

    test "initializes player session with correct state", %{character: character} do
      connection_pid = self()

      {:ok, state} =
        PlayerSession.init(%{
          character: character,
          connection_pid: connection_pid
        })

      assert state.game_state.character_id == character.id
      assert state.game_state.character_name == character.name
      assert state.connection_pid == connection_pid
      assert state.game_state.x == 50
      assert state.game_state.y == 50
      assert state.game_state.map_name == "prontera"
      assert state.game_state.movement_state == :standing
      assert state.game_state.walk_speed == 150
      assert state.game_state.view_range == 20
      assert SpiritSpheres.count(state.game_state.spirit_spheres) == 0
      assert state.game_state.spirit_sphere_revision == 0

      # Verify player is registered in UnitRegistry
      assert {:ok, {_module, %{account_id: 100}, _pid}} = UnitRegistry.get_unit(:player, 1)
    end

    test "runs the worn items' put-on scripts after restore and keeps a stronger restored status",
         %{character: character} do
      towel = %InventoryItem{id: 55, nameid: 2776, amount: 1, equip: 8, identify: 1}

      expect(Calculator, :calculate_stats, fn stats, 1, [], "prontera" ->
        EquipmentFold.wear(stats, [towel], "prontera")
      end)

      expect(StatusPersistence, :restore_on_spawn, fn state ->
        assert {:ok, {_module, _game_state, _pid}} = UnitRegistry.get_unit(:player, 1)

        assert :ok =
                 StatusInterpreter.apply_status(:player, 1, :sc_summer,
                   caster_id: 999,
                   val1: 9,
                   owner_refresh: :defer
                 )

        state
      end)

      expect(Calculator, :calculate_stats, fn stats, 1 -> stats end)

      assert {:ok, state} =
               PlayerSession.init(%{character: character, connection_pid: self()})

      assert state.put_on_items == %{55 => 0}
      assert StatusStorage.get_status(:player, 1, :sc_summer).val1 == 9
    end

    test "starts with no pending skill menu", %{character: character} do
      {:ok, state} =
        PlayerSession.init(%{character: character, connection_pid: self()})

      assert state.pending_skill_menu == nil
    end

    # The pending menu is process-local session state with no ETS/DB backing, so
    # a disconnect drops it with the session rather than orphaning it (contrast
    # StatusStorage, which terminate/2 has to clean up explicitly). Disconnecting
    # with a menu open must still tear the session down cleanly.
    test "a disconnect tears down a session holding a pending skill menu", %{
      character: character
    } do
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})

      state = %{
        state
        | pending_skill_menu: %{skill_id: 380, kind: :SKILLS, entry_ids: [11], level: 1}
      }

      assert :ok = PlayerSession.terminate(:normal, state)
      assert {:error, :not_found} = UnitRegistry.get_unit(:player, character.id)
    end

    test "registers the player but leaves the spawn to the map load", %{character: character} do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})

      assert state.game_state.pending_map_load == :login
      assert {:ok, _unit} = UnitRegistry.get_unit(:player, character.id)
      assert SpatialIndex.get_unit_position(:player, character.id) == {:error, :not_found}
    end

    test "routes a matching sphere expiry through the player-session writer", %{
      character: character
    } do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      now = System.monotonic_time(:millisecond)
      {spheres, _} = SpiritSpheres.new() |> SpiritSpheres.summon(now - 1, 5)

      state = %{
        state
        | game_state: %{
            state.game_state
            | spirit_spheres: spheres,
              spirit_sphere_timer_generation: 4,
              spirit_sphere_revision: 2
          }
      }

      assert {:noreply, %{game_state: game_state}} =
               PlayerSession.handle_info({:spirit_sphere_expire, 4}, state)

      assert SpiritSpheres.count(game_state.spirit_spheres) == 0
      assert game_state.spirit_sphere_revision == 3

      assert_receive {:send, :world,
                      {:spirit_sphere_update, %{count: 0, revision: 3, unit_id: 1}}}
    end

    test "disconnect cancels the owned sphere timer", %{character: character} do
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      timer_ref = Process.send_after(self(), :spirit_sphere_timer, 60_000)

      state = %{
        state
        | game_state: %{
            state.game_state
            | spirit_sphere_timer: timer_ref,
              spirit_sphere_timer_generation: 4
          }
      }

      assert :ok = PlayerSession.terminate(:normal, state)
      assert Process.cancel_timer(timer_ref) == false
    end

    test "disconnect cancels pending skill-text input", %{character: character} do
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      timer_ref = Process.send_after(self(), :skill_text_timeout, 60_000)

      pending = %PendingSkillTextInput{
        request_id: 42,
        skill_id: 9_001,
        level: 1,
        target: {:ground, 151, 150},
        timer_ref: timer_ref
      }

      assert :ok =
               PlayerSession.terminate(:normal, %{state | pending_skill_text_input: pending})

      assert Process.cancel_timer(timer_ref) == false
    end
  end

  describe "equipment proc routing" do
    test "routes activation casts and generation-tagged expiry infos", %{character: character} do
      key = {101, 0}

      registration = equip_registration()

      game_state = PlayerState.new(character)
      stats = %{game_state.stats | equip_autobonuses: %{key => registration}}

      state = %SessionState{
        connection_pid: self(),
        game_state: %{game_state | stats: stats}
      }

      stub(Calculator, :calculate_stats, fn stats, 1 -> stats end)
      stub(UnitRegistry, :update_unit_state, fn :player, 1, _game_state -> :ok end)
      stub(StatusSync, :send_stat_updates, fn _connection_pid, _stats -> :ok end)

      assert {:noreply, active} =
               PlayerSession.handle_cast(
                 {:equipment, {:autobonus_activate, key, registration.source_identity}},
                 state
               )

      assert %{^key => token} = active.game_state.stats.active_autobonuses

      assert {:noreply, expired} =
               PlayerSession.handle_info({:equip_autobonus_expire, key, token}, active)

      assert expired.game_state.stats.active_autobonuses == %{}
    end

    test "inventory changed reconciles statuses and requests quest refresh once", %{
      character: character
    } do
      game_state = PlayerState.new(character)
      towel = %InventoryItem{id: 55, nameid: 2776, amount: 1, equip: 8, identify: 1}
      stats = EquipmentFold.wear(game_state.stats, [towel], "prontera")

      state = %SessionState{
        connection_pid: self(),
        game_state: %{game_state | stats: stats}
      }

      :ok = UnitRegistry.register_player(state.game_state, self())
      stub(Calculator, :calculate_stats, fn stats, 1 -> stats end)
      stub(StatusSync, :send_stat_updates, fn _connection_pid, _stats -> :ok end)

      assert {:noreply, reconciled} = PlayerSession.handle_info(:inventory_changed, state)

      assert reconciled.put_on_items == %{55 => 0}
      assert StatusStorage.has_status?(:player, 1, :sc_summer)
      assert_receive :refresh_quest_info
      refute_receive :refresh_quest_info
    end
  end

  describe "UnitRegistry.register_player/2" do
    test "stores PlayerState so get_unit_info resolves player entity info", %{
      character: character
    } do
      game_state = PlayerState.new(character)

      assert :ok = UnitRegistry.register_player(game_state, self())

      assert {:ok, {PlayerState, %PlayerState{account_id: 100}, _pid}} =
               UnitRegistry.get_unit(:player, character.id)

      # Regression: previously the player was registered under the UnitRegistry
      # module itself, so this dispatched UnitRegistry.get_entity_info/1 and
      # crashed the session with an UndefinedFunctionError.
      assert {:ok, %{entity_type: :player}} = UnitRegistry.get_unit_info(:player, character.id)
    end
  end

  describe "movement handling" do
    test "request_move calculates path and starts movement", %{character: character} do
      map = build(:map_data, name: "prontera", width: 200, height: 200)
      stub(MapCache, :get, fn "prontera" -> {:ok, map} end)

      game_state = %{PlayerState.new(character) | pending_map_load: nil}
      state = build(:session_state, game_state: game_state)

      {:noreply, new_state} =
        PlayerSession.handle_info(
          {:message, %Aesir.Net.MoveRequest{dest_x: 60, dest_y: 60}},
          state
        )

      assert new_state.game_state.movement_state == :moving
      assert List.last(new_state.game_state.walk_path) == {60, 60}

      assert_receive {:send, :gameplay,
                      {:self_move,
                       %Aesir.Net.SelfMove{src_x: 50, src_y: 50, dst_x: 60, dst_y: 60}}}
    end

    test "movement_tick updates position along path", %{character: character} do
      expect(SpatialIndex, :update_unit_position, fn :player, 1, 51, 50, "prontera" -> :ok end)
      expect(SpatialIndex, :get_players_in_range, fn "prontera", 51, 50, 20 -> [] end)

      game_state = %{
        PlayerState.new(character)
        | walk_path: [{51, 50}, {52, 50}, {53, 50}],
          walk_speed: 150,
          movement_state: :moving
      }

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:noreply, new_state} = MovementHandler.handle_movement_tick(state)

      assert new_state.game_state.x == 51
      assert new_state.game_state.y == 50
      assert length(new_state.game_state.walk_path) == 2
    end
  end

  describe "visibility system" do
    test "player_entered_view sends spawn packet built from the registry", %{
      character: character
    } do
      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      other_game_state = %{PlayerState.new(other_character) | movement_state: :standing}

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         aid: 200,
                         gid: 2,
                         name: "OtherPlayer",
                         guild_id: 0,
                         guild_name: "",
                         emblem_id: 0,
                         moving: false
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view includes the current spirit-sphere state", %{character: character} do
      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      {spheres, _} = SpiritSpheres.new() |> SpiritSpheres.summon(100, 5)
      {spheres, _} = SpiritSpheres.summon(spheres, 200, 5)

      other_game_state = %{
        PlayerState.new(other_character)
        | spirit_spheres: spheres,
          spirit_sphere_revision: 7
      }

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      assert {:noreply, _} =
               PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         gid: 2,
                         spirit_sphere_count: 2,
                         spirit_sphere_revision: 7
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view spawn carries the unit's guild identity", %{character: character} do
      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}

      other_game_state = %{
        PlayerState.new(other_character)
        | movement_state: :standing,
          guild_id: 7
      }

      expect(GuildManager, :get, fn 7 ->
        {:ok, %GuildState{guild_id: 7, name: "Aesir", master_char_id: 2, emblem_id: 4}}
      end)

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         gid: 2,
                         guild_id: 7,
                         guild_name: "Aesir",
                         emblem_id: 4
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view spawn defaults guild fields when the entry is not live", %{
      character: character
    } do
      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}

      other_game_state = %{
        PlayerState.new(other_character)
        | movement_state: :standing,
          guild_id: 7
      }

      expect(GuildManager, :get, fn 7 -> {:error, :not_found} end)

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         gid: 2,
                         guild_id: 7,
                         guild_name: "",
                         emblem_id: 0
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view spawn derives appearance from the unit's equipped gear", %{
      character: character
    } do
      # Ribbon 2208 is a head_top with sprite view 17. Classic has no garment
      # view rows, so a private Muffler 2501 clone preserves the shared robe path.
      {:ok, muffler} = ItemManagement.get_item_by_id(2501)

      stub(ItemManagement, :get_item_by_id, fn
        2501 -> {:ok, %{muffler | view: 2}}
        item_id -> Mimic.call_original(ItemManagement, :get_item_by_id, [item_id])
      end)

      equipment =
        Stats.equipment_from_inventory([
          %InventoryItem{nameid: 2208, equip: 0x100},
          %InventoryItem{nameid: 2501, equip: 0x004}
        ])

      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      base = %{PlayerState.new(other_character) | movement_state: :standing}
      other_game_state = %{base | stats: %{base.stats | equipment: equipment}}

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         gid: 2,
                         accessory3: 17,
                         robe: 2
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view carries the unit's sprite-state aggregate in the spawn", %{
      character: character
    } do
      stub(StatusDisplay, :spawn_state, fn :player, 2 ->
        %{body_state: 3, health_state: 5, effect_state: 9, virtue: 7}
      end)

      stub(StatusDisplay, :active_icons, fn :player, 2 -> [] end)

      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      other_game_state = %{PlayerState.new(other_character) | movement_state: :standing}

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_receive {:send, :world,
                      {:unit_spawn,
                       %Aesir.Net.UnitSpawn{
                         gid: 2,
                         body_state: 3,
                         health_state: 5,
                         effect_state: 9,
                         virtue: 7
                       }}}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view follows the spawn with the unit's active icons to the observer", %{
      character: character
    } do
      test_pid = self()

      stub(StatusDisplay, :spawn_state, fn :player, 2 ->
        %{body_state: 0, health_state: 0, effect_state: 0, virtue: 0}
      end)

      icon = %Aesir.Net.StatusChange{unit_id: 2, efst: 0, on: true}
      stub(StatusDisplay, :active_icons, fn :player, 2 -> [icon] end)

      stub(Broadcast, :to_player, fn observer, packet ->
        send(test_pid, {:icon_to, observer, packet})
        :ok
      end)

      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      other_game_state = %{PlayerState.new(other_character) | movement_state: :standing}

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      assert_received {:icon_to, 1, ^icon}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view sends no icon follow-up when the unit has no active icons", %{
      character: character
    } do
      test_pid = self()

      stub(StatusDisplay, :spawn_state, fn :player, 2 ->
        %{body_state: 0, health_state: 0, effect_state: 0, virtue: 0}
      end)

      stub(StatusDisplay, :active_icons, fn :player, 2 -> [] end)

      stub(Broadcast, :to_player, fn observer, packet ->
        send(test_pid, {:icon_to, observer, packet})
        :ok
      end)

      other_character = %{character | id: 2, account_id: 200, name: "OtherPlayer"}
      other_game_state = %{PlayerState.new(other_character) | movement_state: :standing}

      other_pid = start_supervised!({Agent, fn -> nil end}, restart: :temporary)
      UnitRegistry.register_player(other_game_state, other_pid)

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 2}}, state)

      refute_received {:icon_to, _observer, _packet}

      Process.exit(other_pid, :kill)
    end

    test "player_entered_view is a no-op for an unknown player", %{character: character} do
      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast({:visibility, {:player_entered_view, 999}}, state)

      refute_receive {:send, _channel, _msg}
    end

    test "player_left_view sends vanish packet", %{character: character} do
      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast(
          {:visibility, {:player_left_view, 2, 200}},
          state
        )

      assert_receive {:send, :world,
                      {:unit_despawn,
                       %Aesir.Net.UnitDespawn{
                         gid: 2,
                         reason: 0
                       }}}
    end
  end

  describe "stats management" do
    test "update_base_stat recalculates and sends updates", %{character: character} do
      expect(Calculator, :calculate_stats, fn stats, player_id, nil, map_name ->
        assert player_id == character.id
        assert map_name == character.last_map
        %{stats | base_stats: %{stats.base_stats | str: 20}}
      end)

      game_state = PlayerState.new(character)

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:reply, :ok, new_state} =
        PlayerSession.handle_call(
          {:stats, {:update_base_stat, :str, 20}},
          {self(), make_ref()},
          state
        )

      assert new_state.game_state.stats.base_stats.str == 20

      assert_receive {:send, _channel, {_tag, %Aesir.Net.ParamChange{}}}
    end

    test "sync recalculate_stats via call updates all stats", %{character: character} do
      expect(Calculator, :calculate_stats, fn stats, player_id, nil, map_name ->
        assert player_id == character.id
        assert map_name == character.last_map
        stats
      end)

      game_state = PlayerState.new(character)

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:reply, stats, _new_state} =
        PlayerSession.handle_call(
          {:stats, :recalculate},
          {self(), make_ref()},
          state
        )

      assert stats == game_state.stats
    end

    test "async recalculate_stats via cast updates stats", %{character: character} do
      expect(Calculator, :calculate_stats, fn stats, player_id, nil, map_name ->
        assert player_id == character.id
        assert map_name == character.last_map

        %{
          stats
          | base_stats: %{stats.base_stats | str: 25},
            derived_stats: %{stats.derived_stats | max_hp: 500}
        }
      end)

      game_state = PlayerState.new(character)

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:noreply, new_state} =
        PlayerSession.handle_cast(
          {:stats, :recalculate},
          state
        )

      assert new_state.game_state.stats.base_stats.str == 25
      assert new_state.game_state.stats.derived_stats.max_hp == 500

      # Verify stats updates are sent to client
      assert_receive {:send, _channel, {_tag, %Aesir.Net.ParamChange{}}}
    end

    test "recalculate_stats via pubsub message updates stats", %{character: character} do
      expect(Calculator, :calculate_stats, fn stats, player_id, nil, map_name ->
        assert player_id == character.id
        assert map_name == character.last_map
        %{stats | base_stats: %{stats.base_stats | str: 25}}
      end)

      game_state = PlayerState.new(character)

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:noreply, new_state} = PlayerSession.handle_info({:stats, :recalculate}, state)

      assert new_state.game_state.stats.base_stats.str == 25
      assert_receive {:send, _channel, {_tag, %Aesir.Net.ParamChange{}}}
    end

    test "get_current_stats returns stats", %{character: character} do
      game_state = PlayerState.new(character)

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:reply, stats, _new_state} =
        PlayerSession.handle_call(
          {:stats, :get_current_stats},
          {self(), make_ref()},
          state
        )

      assert stats == game_state.stats
    end
  end

  describe "cast lifecycle" do
    setup do
      stub(Aesir.ZoneServer.Unit.Player.StatusSync, :send_stat_updates, fn _conn, _stats ->
        :ok
      end)

      stub(CharacterPersistence, :update_character, fn _id, _attrs, _opts -> {:ok, %{}} end)

      :ok
    end

    test "cast_complete with a matching token runs the behavior and returns to idle", %{
      character: character
    } do
      stub(Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, :apply_status, fn :player,
                                                                            1,
                                                                            :sc_increaseagi,
                                                                            _ ->
        :ok
      end)

      stub(Calculator, :calculate_stats, fn stats, 1 -> stats end)

      token = make_ref()
      state = casting_state(character, token, sp: 40)

      {:noreply, new_state} = PlayerSession.handle_info({:skill, {:cast_complete, token}}, state)

      assert new_state.game_state.action_state == :idle
      assert new_state.game_state.stats.current_state.sp == 40 - 18
    end

    test "cast_complete with a stale token is ignored", %{character: character} do
      reject(&Aesir.ZoneServer.Mmo.StatusEffect.Interpreter.apply_status/4)

      token = make_ref()
      state = casting_state(character, token, sp: 40)

      {:noreply, new_state} =
        PlayerSession.handle_info({:skill, {:cast_complete, make_ref()}}, state)

      assert new_state == state
      assert new_state.game_state.action_state == :casting
      assert new_state.game_state.stats.current_state.sp == 40
    end
  end

  describe "packet handling" do
    test "send_packet forwards packet to connection", %{character: character} do
      packet = %Aesir.Net.UnitDespawn{gid: character.id, reason: 0}

      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      {:noreply, _new_state} =
        PlayerSession.handle_cast(
          {:send_packet, packet},
          state
        )

      assert_receive {:send, :world, {:unit_despawn, ^packet}}
    end

    test "send_status_update sends correct packet type", %{character: character} do
      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      # Regular param emits a ParamChange.
      {:noreply, _} =
        PlayerSession.handle_cast(
          # STR param
          {:stats, {:send_status_update, 13, 100}},
          state
        )

      assert_receive {:send, _channel, {_tag, %Aesir.Net.ParamChange{}}}

      # The formerly-long (ZC_LONGPAR_CHANGE) experience param collapses into the
      # same ParamChange; uint64 carries the wide value without truncation.
      {:noreply, _} =
        PlayerSession.handle_cast(
          {:stats, {:send_status_update, 1, 999_999}},
          state
        )

      assert_receive {:send, _exp_channel, {_exp_tag, %Aesir.Net.ParamChange{value: 999_999}}}
    end

    test "send_status_updates sends multiple updates", %{character: character} do
      state = %{
        character: character,
        game_state: PlayerState.new(character),
        connection_pid: self()
      }

      status_map = %{
        # STR
        13 => 20,
        # AGI
        14 => 15,
        # VIT
        15 => 10
      }

      {:noreply, _} =
        PlayerSession.handle_cast(
          {:stats, {:send_status_updates, status_map}},
          state
        )

      assert_receive {:send, _ch1, {_t1, %Aesir.Net.ParamChange{}}}
      assert_receive {:send, _ch2, {_t2, %Aesir.Net.ParamChange{}}}
      assert_receive {:send, _ch3, {_t3, %Aesir.Net.ParamChange{}}}
    end
  end

  describe "terminate/2" do
    setup do
      # terminate/2 persists the final position synchronously. These tests run
      # without a DB sandbox, so stub the persistence layer to avoid hitting it.

      stub(CharacterPersistence, :update_position, fn _id, _x, _y, _map -> {:ok, %Character{}} end)

      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      :ok
    end

    test "saves the looks worn, which the character list shows", %{character: character} do
      # Knife, Guard and Ribbon.
      worn = %Equipment{right_hand: 1201, left_hand: 2101, head_top: 2208}
      game_state = PlayerState.new(character)
      game_state = %{game_state | stats: %{game_state.stats | equipment: worn}}

      expect(CharacterPersistence, :update_looks, fn 1, looks ->
        assert looks == %{
                 weapon: 1,
                 shield: 1,
                 head_top: 17,
                 head_mid: 0,
                 head_bottom: 0,
                 robe: 0
               }

        {:ok, %Character{}}
      end)

      state = %SessionState{
        game_state: game_state,
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = PlayerSession.terminate(:normal, state)
    end

    test "publishes exactly one normalized disconnect event", %{character: character} do
      :ok = Lifecycle.subscribe()
      expect(SpatialIndex, :get_visible_players, fn 1 -> [] end)
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)

      state = %SessionState{
        game_state: PlayerState.new(character),
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = PlayerSession.terminate(:normal, state)

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1,
                        reason: :disconnect,
                        old_map: "prontera",
                        new_map: nil
                      } = event}

      refute_receive {:unit_lifecycle, ^event}
    end

    test "disconnect removes a retained corpse and publishes departure after death", %{
      character: character
    } do
      :ok = Lifecycle.subscribe()

      SpatialIndex.add_player(1, 50, 50, "prontera")
      SpatialIndex.add_player(2, 55, 50, "prontera")
      SpatialIndex.update_visibility(1, 2, true)

      game_state = %{PlayerState.new(character) | action_state: :dead}

      state = %SessionState{
        game_state: game_state,
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = Lifecycle.publish_death(:player, 1, "prontera")

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1,
                        reason: :death,
                        old_map: "prontera",
                        new_map: nil
                      }}

      assert :ok = PlayerSession.terminate(:normal, state)

      assert {:error, :not_found} = SpatialIndex.get_position(1)
      refute 1 in SpatialIndex.get_players_on_map("prontera")
      refute SpatialIndex.can_see?(1, 2)

      assert_receive {:unit_lifecycle,
                      %Event{unit_type: :player, unit_id: 1, reason: :disconnect}}

      refute_receive {:unit_lifecycle, %Event{}}
    end

    test "a player logging out dead is saved at the save point", %{character: character} do
      test_pid = self()

      stub(CharacterPersistence, :update_position, fn 1, x, y, map ->
        send(test_pid, {:position, map, x, y})
        {:ok, %Character{}}
      end)

      game_state = %{
        PlayerState.new(character)
        | action_state: :dead,
          save_map: "geffen",
          save_x: 120,
          save_y: 100
      }

      state = %SessionState{
        game_state: game_state,
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = PlayerSession.terminate(:normal, state)
      assert_received {:position, "geffen", 120, 100}
    end

    test "ends unsaved statuses before saving and the rest after, through their end logic", %{
      character: character
    } do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      :ok = StatusStorage.apply_status(:player, 1, :sc_blessing, val1: 5, duration: 60_000)
      :ok = StatusStorage.apply_status(:player, 1, :sc_auto_counter, val1: 1, duration: 60_000)
      test_pid = self()

      expect(StatusPersistence, :save_statuses, fn 1 ->
        send(test_pid, {:saved, Enum.map(StatusStorage.get_unit_statuses(:player, 1), & &1.type)})
        :ok
      end)

      assert :ok = PlayerSession.terminate(:normal, state)

      assert_received {:saved, [:sc_blessing]}
      assert StatusStorage.get_unit_statuses(:player, 1) == []
    end

    test "a logout ending Berserk persists its HP penalty before the save", %{
      character: character
    } do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      stats = state.game_state.stats

      stats = %{
        stats
        | current_state: %{stats.current_state | hp: 900},
          derived_stats: %{stats.derived_stats | max_hp: 1_000}
      }

      state = %{state | game_state: %{state.game_state | stats: stats}}
      :ok = UnitRegistry.update_unit_state(:player, 1, state.game_state)
      test_pid = self()

      :ok =
        StatusStorage.apply_status(:player, 1, :sc_berserk,
          val1: 1,
          duration: 60_000,
          state: %{penalty_armed: true}
        )

      stub(CharacterPersistence, :update_stats, fn 1, fields, opts ->
        send(test_pid, {:persisted, fields, opts})
        {:ok, %Character{}}
      end)

      expect(StatusPersistence, :save_statuses, fn 1 ->
        send(test_pid, {:saved, StatusStorage.get_status(:player, 1, :sc_regeneration)})
        :ok
      end)

      assert :ok = PlayerSession.terminate(:normal, state)

      assert_received {:persisted, %{hp: 100}, opts}
      refute Keyword.get(opts, :async, false)
      assert {:messages, messages} = Process.info(self(), :messages)
      refute Enum.any?(messages, &match?({:persisted, _, _}, &1))
      assert_received {:saved, %StatusEntry{val1: 10, val4: 3}}
    end

    test "a logout while a cast's move waits writes its vitals once, queued vitals included", %{
      character: character
    } do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      test_pid = self()

      for function <- [:update_stats, :update_character] do
        stub(CharacterPersistence, function, fn 1, fields, opts ->
          send(test_pid, {:persisted, fields, opts})
          {:ok, %Character{}}
        end)
      end

      stub(StatusPersistence, :save_statuses, fn 1 -> :ok end)
      waiting = NpcInteractionHandler.after_script(state, & &1, :cast)
      :ok = PlayerSession.set_vitals(self(), sp: 0)

      assert :ok = PlayerSession.terminate(:normal, waiting)

      assert_received {:persisted, %{hp: _, sp: 0, zeny: _}, []}
      refute_received {:persisted, _fields, _opts}
    end

    test "a logout ends infinite statuses the save skips, keeping a refused infinite Endure", %{
      character: character
    } do
      {:ok, state} = PlayerSession.init(%{character: character, connection_pid: self()})
      test_pid = self()

      :ok =
        StatusStorage.apply_status(:player, 1, :sc_provoke, val1: 1, val4: 1, duration: 60_000)

      :ok = StatusStorage.apply_status(:player, 1, :sc_regeneration, val1: 1, duration: 60_000)
      :ok = StatusStorage.apply_status(:player, 1, :sc_endure, val1: 1, val4: 1, duration: 60_000)

      expect(StatusPersistence, :save_statuses, fn 1 ->
        types = Enum.map(StatusStorage.get_unit_statuses(:player, 1), & &1.type)
        send(test_pid, {:saved, Enum.sort(types)})
        :ok
      end)

      assert :ok = PlayerSession.terminate(:normal, state)

      assert_received {:saved, [:sc_endure, :sc_regeneration]}
      assert StatusStorage.get_unit_statuses(:player, 1) == []
    end

    test "publishes termination for an abnormal session stop", %{character: character} do
      :ok = Lifecycle.subscribe()
      expect(SpatialIndex, :get_visible_players, fn 1 -> [] end)
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)

      state = %SessionState{
        game_state: PlayerState.new(character),
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = PlayerSession.terminate(:shutdown, state)

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1,
                        reason: :termination,
                        old_map: "prontera",
                        new_map: nil
                      } = event}

      refute_receive {:unit_lifecycle, ^event}
    end

    test "an abnormal stop publishes termination even after death", %{
      character: character
    } do
      :ok = Lifecycle.subscribe()
      expect(SpatialIndex, :get_visible_players, fn 1 -> [] end)
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)

      game_state = %{PlayerState.new(character) | action_state: :dead}

      state = %SessionState{
        game_state: game_state,
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      assert :ok = Lifecycle.publish_death(:player, 1, "prontera")

      assert_receive {:unit_lifecycle,
                      %Event{
                        unit_type: :player,
                        unit_id: 1,
                        reason: :death,
                        old_map: "prontera",
                        new_map: nil
                      }}

      assert :ok = PlayerSession.terminate(:shutdown, state)

      assert_receive {:unit_lifecycle,
                      %Event{unit_type: :player, unit_id: 1, reason: :termination}}

      refute_receive {:unit_lifecycle, %Event{}}
    end

    test "cleans up ETS entries", %{character: character} do
      UnitRegistry.register_player(PlayerState.new(character), self())

      expect(SpatialIndex, :get_visible_players, fn 1 -> [] end)
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)

      state = %SessionState{
        game_state: PlayerState.new(character),
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      :ok = PlayerSession.terminate(:normal, state)

      assert {:error, :not_found} = UnitRegistry.get_player_pid(1)
    end

    test "handles dead connection process gracefully", %{character: character} do
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)
      expect(SpatialIndex, :get_visible_players, fn 1 -> [] end)

      dead_pid = spawn(fn -> :ok end)
      Process.exit(dead_pid, :kill)
      :timer.sleep(10)

      state = %SessionState{
        game_state: PlayerState.new(character),
        connection_pid: dead_pid,
        connection_monitor_ref: make_ref()
      }

      :ok = PlayerSession.terminate(:normal, state)
    end

    test "broadcasts vanish packet to visible players on disconnect", %{character: character} do
      # Create a test GenServer that will act as another player session
      test_pid = self()

      {:ok, other_pid} =
        GenServer.start_link(
          __MODULE__.TestPlayerSession,
          test_pid,
          []
        )

      UnitRegistry.register_player(
        %PlayerState{character_id: 2, account_id: 200, character_name: "TestPlayer"},
        other_pid
      )

      # Set up expectations for SpatialIndex
      expect(SpatialIndex, :get_visible_players, fn 1 -> [2] end)
      expect(SpatialIndex, :remove_player, fn 1 -> :ok end)
      expect(SpatialIndex, :clear_visibility, fn 1 -> :ok end)

      state = %SessionState{
        game_state: PlayerState.new(character),
        connection_pid: self(),
        connection_monitor_ref: make_ref()
      }

      # Call terminate directly to test the broadcast
      :ok = PlayerSession.terminate(:normal, state)

      # Verify vanish packet was sent to the other player
      assert_receive {:vanish_packet,
                      %Aesir.Net.UnitDespawn{
                        # character_id
                        gid: 1,
                        # logged_out reason
                        reason: 2
                      }},
                     500

      # Stop the test GenServer
      GenServer.stop(other_pid, :normal)
    end

    test "handles connection process death via :DOWN message", %{character: character} do
      # Start a process that will die
      connection_pid = spawn(fn -> :timer.sleep(100) end)

      # Initialize player session
      {:ok, state} =
        PlayerSession.init(%{
          character: character,
          connection_pid: connection_pid
        })

      # Verify the monitor reference was created
      assert is_reference(state.connection_monitor_ref)
      assert state.connection_pid == connection_pid

      # Kill the connection process
      Process.exit(connection_pid, :kill)

      # Simulate receiving the :DOWN message
      {:stop, :normal, _new_state} =
        PlayerSession.handle_info(
          {:DOWN, state.connection_monitor_ref, :process, connection_pid, :killed},
          state
        )
    end
  end

  describe "edge cases" do
    test "handles movement when path is empty", %{character: character} do
      game_state = %{
        PlayerState.new(character)
        | walk_path: [],
          movement_state: :moving
      }

      state = %{
        character: character,
        game_state: game_state,
        connection_pid: self()
      }

      {:noreply, new_state} = MovementHandler.handle_movement_tick(state)

      assert new_state.game_state.movement_state == :standing
      assert new_state.game_state.movement_state == :standing
    end

    test "raises when trying to send packet with nil connection_pid", %{character: character} do
      packet = %Aesir.Net.UnitDespawn{gid: character.id, reason: 0}

      state = build_state(character, nil)

      assert_raise RuntimeError, "No connection PID for player #{character.id}", fn ->
        PlayerSession.handle_cast(
          {:send_packet, packet},
          state
        )
      end
    end

    test "handles visibility update with self in range", %{character: character} do
      expect(SpatialIndex, :get_players_in_range, fn "prontera", 50, 50, 20 ->
        [1, 2, 3]
      end)

      # Only expect visibility updates for others
      expect(SpatialIndex, :update_visibility, fn 1, 2, true -> :ok end)
      expect(SpatialIndex, :update_visibility, fn 1, 3, true -> :ok end)

      game_state = MovementHandler.handle_visibility_update(PlayerState.new(character))

      assert MapSet.member?(game_state.visible_players, 1)
      assert MapSet.member?(game_state.visible_players, 2)
      assert MapSet.member?(game_state.visible_players, 3)
    end
  end

  describe "handle_info({:combat, {:apply_heal, amount, source_id}})" do
    test "delegates to HealthHandler and raises HP", %{character: character} do
      stub(UnitRegistry, :update_unit_state, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)

      game_state = PlayerState.new(character)

      game_state =
        put_in(
          game_state,
          [Access.key!(:stats), Access.key!(:current_state), Access.key!(:hp)],
          1
        )

      state = %{character: character, game_state: game_state, connection_pid: self()}

      {:noreply, new_state} = PlayerSession.handle_info({:combat, {:apply_heal, 10, nil}}, state)

      assert new_state.game_state.stats.current_state.hp == 11
    end
  end

  describe "handle_info({:combat, {:restore_sp, amount}})" do
    test "delegates to HealthHandler and restores SP", %{character: character} do
      stub(UnitRegistry, :update_unit_state, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)

      game_state = PlayerState.new(character)

      game_state =
        put_in(
          game_state,
          [Access.key!(:stats), Access.key!(:current_state), Access.key!(:sp)],
          1
        )

      state = %{character: character, game_state: game_state, connection_pid: self()}

      {:noreply, new_state} = PlayerSession.handle_info({:combat, {:restore_sp, 10}}, state)

      assert new_state.game_state.stats.current_state.sp == 11
    end
  end

  describe "handle_info({:combat, {:pvp_kill_credit, killer_id}})" do
    test "applies queued self-kill credit to reach the durable net value", %{
      character: character
    } do
      test_pid = self()
      stub(UnitRegistry, :update_unit_state, fn _, _, _ -> :ok end)

      stub(CharacterPersistence, :update_character, fn id, fields, opts ->
        send(test_pid, {:update_character, id, fields, opts})
        {:ok, %Character{}}
      end)

      game_state = %{PlayerState.new(character) | pvp_point: -5, pvp_won: 0}
      state = %{character: character, game_state: game_state, connection_pid: self()}

      {:noreply, new_state} =
        PlayerSession.handle_info({:combat, {:pvp_kill_credit, character.id}}, state)

      assert new_state.game_state.pvp_point == -4
      assert new_state.game_state.pvp_won == 1
      assert_received {:update_character, 1, %{pvp_point: -4, pvp_won: 1}, [async: true]}
    end
  end

  describe "cross-session health commands" do
    test "sit casts through the owning session only when idle", %{character: character} do
      {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})

      :sys.replace_state(pid, fn state ->
        %{state | game_state: %{state.game_state | action_state: :idle}}
      end)

      assert :ok = PlayerSession.sit(pid)
      assert %{game_state: %{action_state: :sitting}} = PlayerSession.get_state(pid)

      :sys.replace_state(pid, fn state ->
        %{state | game_state: %{state.game_state | action_state: :moving}}
      end)

      assert :ok = PlayerSession.sit(pid)
      assert %{game_state: %{action_state: :moving}} = PlayerSession.get_state(pid)
    end

    test "set_vitals casts through the owning session", %{character: character} do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)

      {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})
      assert :ok = PlayerSession.set_vitals(pid, hp: 100, sp: 0)

      assert %{game_state: %{stats: %{current_state: %{hp: 100, sp: 0}}}} =
               PlayerSession.get_state(pid)
    end

    test "resurrect revalidates and commits through the target session", %{character: character} do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})
      enter_map(pid)
      source_character = %{character | id: 2, account_id: 200, name: "ResurrectionSource"}
      {:ok, _source_pid} = ResurrectionSource.start_link(PlayerState.new(source_character))

      key = {101, 0}

      :sys.replace_state(pid, fn state ->
        stats = %{
          state.game_state.stats
          | equip_autobonuses: %{key => equip_registration()},
            active_autobonuses: %{key => 3}
        }

        %{state | game_state: %{state.game_state | stats: stats}}
      end)

      PlayerSession.apply_damage(pid, 1_000)
      assert %{game_state: dead_state} = PlayerSession.get_state(pid)
      assert dead_state.action_state == :dead
      assert dead_state.stats.equip_autobonuses == %{key => equip_registration()}
      assert dead_state.stats.active_autobonuses == %{key => 3}

      assert :ok = PlayerSession.resurrect(pid, 2, 30)

      assert %{game_state: game_state} = PlayerSession.get_state(pid)
      assert game_state.action_state == :idle

      assert game_state.stats.current_state.hp ==
               div(game_state.stats.derived_stats.max_hp * 30, 100)
    end

    test "returns a typed source error when a source warp is queued before resurrection", %{
      character: character
    } do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, target_pid} =
        PlayerSession.start_link(%{character: character, connection_pid: self()})

      source_character = %{character | id: 2, account_id: 200, name: "ResurrectionSource"}
      {:ok, source_pid} = ResurrectionSource.start_link(PlayerState.new(source_character))

      PlayerSession.apply_damage(target_pid, 1_000)
      assert %{game_state: %{action_state: :dead}} = PlayerSession.get_state(target_pid)

      ResurrectionSource.warp(source_pid, "geffen")
      assert %{game_state: %{map_name: "geffen"}} = ResurrectionSource.get_state(source_pid)

      assert {:error, :source_unavailable} = PlayerSession.resurrect(target_pid, 2, 30)
      assert %{game_state: %{action_state: :dead}} = PlayerSession.get_state(target_pid)
    end

    test "resurrection from a live source session does not create a cyclic call", %{
      character: character
    } do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      {:ok, target_pid} =
        PlayerSession.start_link(%{character: character, connection_pid: self()})

      enter_map(target_pid)
      source_character = %{character | id: 2, account_id: 200, name: "ResurrectionSource"}

      {:ok, source_pid} =
        ResurrectionCaller.start_link(PlayerState.new(source_character), target_pid)

      PlayerSession.apply_damage(target_pid, 1_000)
      assert %{game_state: %{action_state: :dead}} = PlayerSession.get_state(target_pid)

      assert :ok = ResurrectionCaller.resurrect(source_pid)
    end

    test "returns a typed stale error when a target warp is queued before resurrection", %{
      character: character
    } do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_character, fn _, _, _ -> :ok end)
      stub(CharacterPersistence, :update_position, fn _, _, _, _ -> {:ok, %Character{}} end)
      stub(CharacterPersistence, :update_looks, fn _, _ -> {:ok, %Character{}} end)

      stub(WarpHandler, :warp, fn state, "geffen", 1, 1 ->
        :ok = SpatialIndex.remove_player(state.game_state.character_id)

        game_state = PlayerState.relocate(state.game_state, "geffen", 1, 1)
        {:ok, %{state | game_state: game_state}}
      end)

      {:ok, target_pid} =
        PlayerSession.start_link(%{character: character, connection_pid: self()})

      source_character = %{character | id: 2, account_id: 200, name: "ResurrectionSource"}
      {:ok, _source_pid} = ResurrectionSource.start_link(PlayerState.new(source_character))

      PlayerSession.apply_damage(target_pid, 1_000)
      assert %{game_state: %{action_state: :dead}} = PlayerSession.get_state(target_pid)

      GenServer.cast(target_pid, {:movement, {:warp, "geffen", 1, 1}})
      assert %{game_state: %{map_name: "geffen"}} = PlayerSession.get_state(target_pid)

      assert {:error, :stale_target} = PlayerSession.resurrect(target_pid, 2, 30)
    end

    test "try_consume_sp charges synchronously without underflow", %{character: character} do
      stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)

      {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})
      %{game_state: initial_state} = PlayerSession.get_state(pid)
      initial_sp = initial_state.stats.current_state.sp

      assert :ok = PlayerSession.try_consume_sp(pid, 1)
      assert %{game_state: %{stats: %{current_state: %{sp: sp}}}} = PlayerSession.get_state(pid)
      assert sp == initial_sp - 1

      assert {:error, :insufficient_sp} = PlayerSession.try_consume_sp(pid, initial_sp)
      assert %{game_state: %{stats: %{current_state: %{sp: ^sp}}}} = PlayerSession.get_state(pid)
    end

    test "resurrect returns a typed error when the target session is unavailable" do
      pid = spawn(fn -> :ok end)
      ref = Process.monitor(pid)
      # Unbound reason: monitoring an already-exited process reports :noproc
      # rather than :normal. Either way the pid is dead, which is the point.
      assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

      assert {:error, :target_unavailable} = PlayerSession.resurrect(pid, 2_001, 30)
    end

    test "resurrect returns a typed error when the target exits during the call" do
      {:ok, pid} = ExitingSession.start()

      assert {:error, :target_unavailable} = PlayerSession.resurrect(pid, 2_001, 30)
    end
  end

  describe "cross-session inventory commands" do
    test "Repair Weapon repairs another player's row and charges the caster afterwards", %{
      character: character
    } do
      broken = %InventoryItem{
        id: 10,
        char_id: character.id,
        nameid: 1101,
        amount: 1,
        attribute: 1
      }

      stub(Persistence, :load_inventory, fn _char_id -> [broken] end)
      stub(Persistence, :transaction, fn operation -> operation.() end)

      expect(Persistence, :update_item, fn ^broken, %{attribute: 0} ->
        {:ok, %{broken | attribute: 0}}
      end)

      {:ok, target_pid} =
        PlayerSession.start_link(%{character: character, connection_pid: self()})

      material = %InventoryItem{nameid: 1_002, amount: 1, attribute: 0, equip: 0}

      caster = %PlayerState{
        character_id: 2,
        target_id: character.id,
        inventory: %{3 => material},
        pending_inventory_persist: [],
        map_name: "prontera",
        x: 50,
        y: 50
      }

      assert {:ok, repaired_caster} =
               BsRepairweapon.on_menu_reply(caster, %{id: 0, extras: []}, 1)

      assert repaired_caster.inventory == %{}
      assert PlayerSession.get_state(target_pid).game_state.inventory[0].attribute == 0

      # The row is no longer broken, so a repeated reply settles silently and
      # charges nothing.
      assert {:silent, ^caster} =
               BsRepairweapon.on_menu_reply(caster, %{id: 0, extras: []}, 1)
    end

    test "repair_item repairs once and rejects a stale repeat", %{character: character} do
      broken = %InventoryItem{
        id: 10,
        char_id: character.id,
        nameid: 1101,
        amount: 1,
        attribute: 1
      }

      stub(Persistence, :load_inventory, fn _char_id -> [broken] end)
      stub(Persistence, :transaction, fn operation -> operation.() end)

      expect(Persistence, :update_item, fn ^broken, %{attribute: 0} ->
        {:ok, %{broken | attribute: 0}}
      end)

      {:ok, pid} = PlayerSession.start_link(%{character: character, connection_pid: self()})

      assert :ok = PlayerSession.repair_item(pid, 0)
      assert PlayerSession.get_state(pid).game_state.inventory[0].attribute == 0
      assert {:error, :repair_failed} = PlayerSession.repair_item(pid, 0)
    end
  end

  # A player enters its map at the client's first map-load ack: the ack queues
  # the spawn, so the second round trip settles it.
  defp enter_map(pid) do
    PlayerSession.deliver_message(pid, %MapLoaded{})
    _synced = PlayerSession.get_state(pid)
    _spawned = PlayerSession.get_state(pid)
    :ok
  end

  defp equip_registration do
    %{
      item_id: 501,
      source_identity: {:host, 501},
      refine: 0,
      source_order: {0, 0},
      trigger: :attack,
      rate: 1_000,
      duration_ms: 60_000,
      battle_flag: 0,
      primary: [],
      secondary: [],
      secondary_effects: []
    }
  end

  defp build_state(character, connection_pid) do
    %{
      character: character,
      game_state: PlayerState.new(character),
      connection_pid: connection_pid
    }
  end

  # A player mid-cast of AL_INCAGI (id 29) on self, with the given token in the
  # cast context so the cast_complete handler can match (or reject) it.
  defp casting_state(character, token, opts) do
    sp = Keyword.fetch!(opts, :sp)
    base = PlayerState.new(character)

    stats =
      put_in(base.stats, [Access.key!(:current_state), Access.key!(:sp)], sp)

    context = %{
      skill_id: 29,
      skill_level: 1,
      target: :self,
      element: :neutral,
      started_at: 0,
      fixed_until: 0,
      total_until: 800,
      timer_ref: make_ref(),
      token: token,
      interruptible: true
    }

    {:ok, game_state} = PlayerState.transition_to(%{base | stats: stats}, :casting, context)

    %{
      character: character,
      game_state: game_state,
      connection_pid: self()
    }
  end
end
