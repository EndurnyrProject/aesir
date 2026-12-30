defmodule Aesir.ZoneServer.Unit.Player.HandoffRoundTripTest do
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.CharacterStatus
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.NpcInteract
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Script.Interaction
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.SpiritSphereHandler.TimerPlan
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: Shops
  alias Aesir.ZoneServer.Unit.WorldId

  setup :set_mimic_from_context

  @tag :capture_log
  test "an incoming session cannot evict the local character while its source is slow" do
    id = System.unique_integer([:positive])
    args = %{char_id: id, handoff: %{from: self(), map: "prontera"}, connection_pid: self()}
    {:ok, first} = PlayerSupervisor.start_player(args)
    assert_receive {:"$gen_call", from, {:handoff_export, ^first}}
    assert {:error, :already_online} = PlayerSupervisor.start_player(args)
    assert Process.alive?(first)
    {:ok, other} = PlayerSupervisor.start_player(%{args | char_id: id + 1})
    assert_receive {:"$gen_call", second, {:handoff_export, ^other}}
    GenServer.reply(second, {:error, :handoff_failed})
    assert PlayerSession.await_import(other) == {:error, :handoff_failed}
    monitor = Process.monitor(first)
    GenServer.reply(from, {:error, :handoff_failed})
    assert_receive {:DOWN, ^monitor, :process, ^first, :handoff_failed}
  end

  test "the same session arrives without a login and runs queued moves after sending its outbox" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    test = self()

    stub(WarpHandler, :handle_warp, fn map, _, _, state ->
      send(test, {:warp, map, state.handoff})
      {:noreply, state}
    end)

    for map <- ["geffen", "payon"] do
      send(source, {:send, :world, {:chat_notice, %Aesir.Net.ChatNotice{text: map}}})
      PlayerSession.warp(source, map, 110, 110)
    end

    :sys.get_state(source)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert PlayerSession.await_import(target) == {:ok, {"prontera", 120, 100}}
    state = :sys.get_state(target)
    assert state.connection_pid == test
    assert state.game_state.process_pid == target
    assert UnitRegistry.get_player_pid(id) == {:ok, target}
    assert {:ok, %{pid: ^target}} = Directory.by_account(state.game_state.account_id)
    assert %{pending: nil} = :sys.get_state(source)

    for map <- ["geffen", "payon"] do
      assert_receive {:send, :world, {:chat_notice, %{text: text}}}
      assert text == map
      assert_receive {:warp, destination, nil}
      assert destination == map
    end

    refute_received {:send, :world, {:chat_notice, _}}
    :sys.replace_state(target, &put_in(&1.game_state.combat_target_id, 245))
    Broadcast.publish_mob_despawn("prontera", 245)

    Aesir.TestWait.assert_eventually(fn ->
      is_nil(:sys.get_state(target).game_state.combat_target_id)
    end)

    GenServer.stop(target)
  end

  @tag :capture_log
  test "exhaustion after the first claim gives it back and never confirms" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    companions(source, id)
    test = self()

    stub(WorldId, :allocate, fn
      range, :homunculus ->
        {:ok, gid} = call_original(WorldId, :allocate, [range, :homunculus])
        send(test, {:claim, gid})
        {:ok, gid}

      _, :pet ->
        {:error, :exhausted}
    end)

    monitor = Process.monitor(source)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert PlayerSession.await_import(target) == {:error, :handoff_failed}
    assert_receive {:claim, gid}
    refute UnitRegistry.unit_id_exists?(gid)
    assert_receive {:DOWN, ^monitor, :process, ^source, :handoff_failed}, 2000
    assert Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing").val1 == 5
  end

  test "fresh companion identities own the same effects and tick phase, including cross-unit sources" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    {hom, pet} = companions(source, id)
    Shops.put(id, source, %{title: "Apples"})
    before = StatusStorage.get_status(:player, id, :sc_blessing)
    assert is_integer(before.next_tick_at)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert {:ok, _} = PlayerSession.await_import(target)
    state = :sys.get_state(target)
    new_hom = state.homunculus.world_gid
    new_pet = state.pet.world_gid
    assert state.homunculus.owner_session_pid == target
    assert new_hom != new_pet

    for {type, gid} <- [pet: new_pet, homunculus: new_hom] do
      refute gid in [hom, pet]
      assert UnitRegistry.unit_type_for(gid) == {:ok, type}
      assert StatusStorage.get_status(type, gid, :sc_blessing).source_id == new_pet
      assert StatusStorage.next_generation(type, gid) > 1
    end

    assert StatusStorage.get_status(:player, id, :sc_blessing) == %{before | source_id: new_hom}
    for old <- [hom, pet], do: refute(UnitRegistry.unit_id_exists?(old))
    assert {:ok, %{title: "Apples"}} = Shops.get(id)
    table = Aesir.ZoneServer.EtsTable.table_for(:vending_registry)
    assert [{^id, {^target, _}}] = :ets.lookup(table, id)
    Shops.take(id)

    for {type, gid} <- [pet: new_pet, homunculus: new_hom] do
      StatusStorage.export_unit(type, gid)
      UnitRegistry.release_unit_id(gid, type)
    end

    :sys.replace_state(target, &%{&1 | homunculus: nil, pet: nil})
    GenServer.stop(target)
  end

  defp companions(source, id) do
    hom = System.unique_integer([:positive]) + 60_000_000
    pet = hom + 1

    for {type, gid} <- [player: id, homunculus: hom, pet: pet] do
      if type != :player, do: assert(UnitRegistry.claim_unit_id(gid, type))
      StatusStorage.next_generation(type, gid)

      StatusStorage.apply_status(type, gid, :sc_blessing,
        caster_id: if(type == :player, do: hom, else: pet),
        val1: 5,
        tick: 30_000,
        duration: 60_000
      )
    end

    row = build(:pet, id: pet)

    companion =
      Factory.build(:homunculus_state,
        world_gid: hom,
        owner_character_id: id,
        owner_session_pid: source,
        lifecycle: :active
      )

    :sys.replace_state(source, fn state ->
      %{
        state
        | homunculus: companion,
          pet: %{PetState.from_row(row, state.game_state) | world_gid: pet}
      }
    end)

    {hom, pet}
  end

  test "a lost directory entry is replaced and every live watch belongs to the new session" do
    %{handoff: %{from: source}} = args = redirect()
    test = self()

    old =
      :sys.replace_state(source, fn state ->
        Process.demonitor(state.directory_monitor_ref, [:flush])
        GenServer.stop(state.directory_entry)
        lock = fn -> {test, Process.monitor(test), 11} end
        timer = SessionTimers.send_after(:natural_heal_tick, 60_000)

        %{
          state
          | interaction_lock: lock.(),
            dialog_backups: [{lock.(), true}],
            npc_timer: %{
              monitor: Process.monitor(test),
              npc_pid: test,
              timer: timer,
              deadline: System.monotonic_time(:millisecond) + 60_000
            },
            trade: %{pid: test, monitor: Process.monitor(test), partner_char_id: 17},
            warmth: %{target: %{owner: test}, monitor: Process.monitor(test), token: make_ref()},
            vending_purchase: %{seller_pid: test, monitor: Process.monitor(test), result: nil}
        }
      end)

    {:ok, target} = PlayerSupervisor.start_player(args)
    assert {:ok, _} = PlayerSession.await_import(target)
    state = :sys.get_state(target)
    assert state.directory_entry != old.directory_entry
    assert {:ok, %{pid: ^target}} = Directory.by_account(state.game_state.account_id)
    refs = watches(state)
    assert Enum.all?(refs, &is_reference/1)
    assert length(Enum.uniq(refs)) == 8
    assert Enum.all?(refs, &(&1 not in watches(old)))
    {:monitors, monitors} = Process.info(target, :monitors)
    assert Enum.count(monitors, &(&1 == {:process, test})) == 7
    assert {:process, state.directory_entry} in monitors

    :sys.replace_state(target, fn state ->
      send(
        test,
        {:timer, System.monotonic_time(:millisecond) + SessionTimers.read(old.npc_timer.timer)}
      )

      %{
        state
        | trade: nil,
          npc_timer: nil,
          warmth: nil,
          interaction_lock: nil,
          dialog_backups: [],
          vending_purchase: nil
      }
    end)

    assert_receive {:timer, deadline}
    assert_in_delta deadline, old.npc_timer.deadline, 20
    GenServer.stop(target)
  end

  defp watches(state) do
    [{{_, backup, _}, _}] = state.dialog_backups

    [
      state.directory_monitor_ref,
      state.connection_monitor_ref,
      elem(state.interaction_lock, 1),
      backup,
      state.trade.monitor,
      state.npc_timer.monitor,
      state.warmth.monitor,
      state.vending_purchase.monitor
    ]
  end

  @tag :capture_log
  test "a login cannot read before rollback saves, and a failed arrival leaves no rows or writes" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    stub(Handoff.Time, :measure, fn _ -> {:ok, 3_600_000} end)
    companions(source, id)
    Shops.put(id, source, %{title: "Apples"})
    test = self()

    stub(CharacterPersistence, :update_position, fn char, x, y, map ->
      send(test, {:position, self()})
      CharacterPersistence.update_position(char, x, y, map, [])
    end)

    stub(WarpHandler, :finish_arrival, fn state ->
      :sys.suspend(source)
      send(test, {:installed, state.homunculus.world_gid, state.pet.world_gid})

      receive do
        {:logout, :taken_over} -> raise "arrival interrupted"
      after
        2000 -> raise "login never came"
      end
    end)

    monitor = Process.monitor(source)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert_receive {:installed, hom, pet}, 2000

    try do
      assert PlayerSupervisor.take_over(id, 500) == {:error, :already_online}
      assert PlayerSession.await_import(target) == {:error, :handoff_failed}
      assert UnitRegistry.get_player_pid(id) == {:error, :not_found}
      assert Shops.get(id) == :error

      for {type, gid} <- [player: id, homunculus: hom, pet: pet] do
        refute UnitRegistry.unit_id_exists?(gid)
        assert StatusStorage.get_unit_statuses(type, gid) == []
      end

      assert_received {:position, ^source}
      refute_received {:position, _}

      Aesir.TestWait.assert_eventually(fn ->
        match?({:ok, %{pid: ^source}}, Directory.whereis(id))
      end)
    after
      :sys.resume(source)
    end

    assert_receive {:DOWN, ^monitor, :process, ^source, :handoff_failed}, 2000
    assert_received {:position, ^source}
    refute_received {:position, _}

    assert %CharacterStatus{remaining_ms: left} =
             Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")

    assert left in 50_000..60_000
  end

  @tag :capture_log
  test "an arrival that outlasts its deadline unwinds and leaves the save to the source" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    companions(source, id)
    test = self()
    deadline = System.monotonic_time(:millisecond) + 100

    stub(WarpHandler, :finish_arrival, fn state ->
      send(test, {:installed, self(), state.homunculus.world_gid})

      receive do
        :finish -> state
      end
    end)

    monitor = Process.monitor(source)
    {:ok, target} = PlayerSupervisor.start_player(Map.put(args, :deadline, deadline))
    assert_receive {:installed, ^target, hom}, 2000
    Aesir.TestWait.assert_eventually(fn -> System.monotonic_time(:millisecond) >= deadline end)
    send(target, :finish)
    assert PlayerSession.await_import(target) == {:error, :handoff_failed}
    refute UnitRegistry.unit_id_exists?(hom)
    assert StatusStorage.get_unit_statuses(:homunculus, hom) == []
    assert_receive {:DOWN, ^monitor, :process, ^source, :handoff_failed}, 2000
    assert Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing").val1 == 5
  end

  @tag :capture_log
  test "a failed arrival that lost its directory entry still keeps logins out until the source saved" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    test = self()

    stub(WarpHandler, :finish_arrival, fn state ->
      :sys.suspend(source)
      GenServer.stop(state.directory_entry)
      raise "arrival interrupted"
    end)

    # What a login finds once the arriving session's own row no longer answers it.
    stub(UnitRegistry, :unregister_player, fn char, pid ->
      result = call_original(UnitRegistry, :unregister_player, [char, pid])
      send(test, {:owner, pid, Directory.whereis(char)})
      result
    end)

    monitor = Process.monitor(source)
    {:ok, target} = PlayerSupervisor.start_player(args)

    try do
      assert PlayerSession.await_import(target) == {:error, :handoff_failed}
      assert_received {:owner, ^target, {:ok, %{pid: ^source}}}
      assert PlayerSupervisor.take_over(id, 50) == {:error, :already_online}
    after
      :sys.resume(source)
    end

    assert_receive {:DOWN, ^monitor, :process, ^source, :handoff_failed}, 2000
    assert %{last_x: 120, last_y: 100} = Repo.get!(Character, id)
    assert PlayerSupervisor.take_over(id) == :ok
  end

  @tag :capture_log
  test "an uncertain clock never pulls the waiting writer or replaces its deadline" do
    %{handoff: %{from: source}} = args = redirect()
    original = :sys.get_state(source)
    stub(Handoff.Time, :measure, fn _ -> {:error, :handoff_failed} end)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert PlayerSession.await_import(target) == {:error, :handoff_failed}
    assert :sys.get_state(source).handoff == original.handoff
    assert {:ok, ^source} = UnitRegistry.get_player_pid(args.char_id)
    GenServer.stop(source)
  end

  test "a script waiting on the old session continues its menu on the new transport" do
    %{handoff: %{from: source}, char_id: id} = args = redirect()
    test = self()

    :sys.replace_state(source, fn state ->
      ctx =
        Factory.build(:script_ctx,
          char_id: id,
          game_state: state.game_state,
          connection_pid: source,
          npc_gid: 123
        )

      {:ok, pid} =
        Interaction.start(source, __MODULE__, ctx, fn ctx ->
          ctx = ctx |> Dsl.mes("Hi") |> Dsl.next()
          {ctx, choice} = Dsl.select(ctx, ["A", "B"])
          send(test, {:chose, choice})
          ctx
        end)

      %{state | interaction_lock: {pid, Process.monitor(pid), 123}}
    end)

    Aesir.TestWait.assert_eventually(fn -> :sys.get_state(source).handoff.outbox != [] end)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert {:ok, _} = PlayerSession.await_import(target)
    assert_receive {:send, _, {:npc_dialog, %{expect: :NEXT, text: "Hi"}}}
    :sys.replace_state(target, &put_in(&1.game_state.pending_map_load, nil))
    PlayerSession.deliver_message(target, %NpcInteract{npc_id: 123, response: {:continue, true}})
    assert_receive {:send, _, {:npc_dialog, %{expect: :MENU, options: ["A", "B"]}}}
    PlayerSession.deliver_message(target, %NpcInteract{npc_id: 123, response: {:choice, 2}})
    assert_receive {:chose, 2}
    assert :sys.get_state(target).game_state.temp_vars["menu"] == 2
    Aesir.TestWait.assert_eventually(fn -> is_nil(:sys.get_state(target).interaction_lock) end)
    GenServer.stop(target)
  end

  test "arrival translates the live deadlines once and carries the cart, memberships and variables" do
    stub(Handoff.Time, :measure, fn _ -> {:ok, 8_000} end)
    %{handoff: %{from: source}} = args = redirect()
    original = :sys.get_state(source)
    at = System.monotonic_time(:millisecond) + 60_000
    ref = make_ref()
    cart = %{0 => build(:inventory_item)}
    before = busy(original, at, ref, cart)
    expected = busy(original, at + 8_000, ref, cart)
    :sys.replace_state(source, fn _ -> before end)
    {:ok, target} = PlayerSupervisor.start_player(args)
    assert {:ok, _} = PlayerSession.await_import(target)
    state = :sys.get_state(target)

    fields = [
      :canlog_at,
      :input_at,
      :equip_lock_until,
      :progress_bar,
      :npc_timer,
      :pending_trade_invite,
      :homunculus_runtime,
      :pet_runtime,
      :homunculus
    ]

    assert Map.take(state, fields) == Map.take(expected, fields)

    player_fields = [
      :act_delay_until,
      :walk_delay_until,
      :attack_lock_until,
      :last_attack_timestamp,
      :last_warp_at,
      :last_emote_at,
      :skill_cooldowns,
      :combo,
      :taekwon_combo,
      :spirit_spheres,
      :spirit_sphere_timer_plan,
      :pending_step,
      :casting,
      :cart,
      :cart_type,
      :party_id,
      :guild_id,
      :temp_vars
    ]

    assert Map.take(state.game_state, player_fields) ==
             Map.take(expected.game_state, player_fields)

    :sys.replace_state(target, fn state ->
      %{
        state
        | game_state: %{original.game_state | process_pid: self()},
          homunculus: nil,
          npc_timer: nil,
          pending_trade_invite: nil
      }
    end)

    GenServer.stop(target)
  end

  defp busy(state, at, ref, cart) do
    player = %{
      state.game_state
      | act_delay_until: at,
        walk_delay_until: at + 1,
        attack_lock_until: at + 2,
        last_attack_timestamp: at - 3,
        last_warp_at: at - 4,
        last_emote_at: at - 5,
        skill_cooldowns: %{10 => at + 6},
        combo: %Combo{stage: :thrust, deadline: at + 7, generation: 1},
        taekwon_combo: %TaekwonCombo{
          skill_id: 421,
          deadline: at + 8,
          duration: 2000,
          generation: ref
        },
        spirit_spheres: %SpiritSpheres{
          entries: [%SpiritSpheres.Entry{id: 1, expires_at: at + 9}],
          next_id: 2
        },
        spirit_sphere_timer_plan: %TimerPlan{generation: 1, expires_at: at + 9},
        pending_step: {at + 10, 150, ref},
        casting: %{
          started_at: at - 11,
          fixed_until: at + 12,
          total_until: at + 13,
          token: ref,
          skill_id: 19
        },
        cart: cart,
        cart_type: 1,
        party_id: 45,
        guild_id: 46,
        temp_vars: %{"step" => 3}
    }

    hom =
      Factory.build(:homunculus_state,
        id: 1,
        owner_character_id: player.character_id,
        world_gid: nil,
        walk_delay_until: at + 14,
        act_delay_until: at + 15,
        cooldowns: %{8001 => at + 16}
      )

    %{
      state
      | game_state: player,
        canlog_at: at - 17,
        input_at: at - 18,
        equip_lock_until: at + 19,
        progress_bar: %{npc_gid: 123, deadline: at + 20},
        npc_timer: %{deadline: at + 21, npc_pid: nil, monitor: nil},
        pending_trade_invite: %{token: ref, expires_at: at + 22},
        homunculus: hom,
        homunculus_runtime: %{
          state.homunculus_runtime
          | clocks_online: true,
            active_deadline_ms: at + 23,
            hp_regen_deadline_ms: at + 24,
            sp_regen_deadline_ms: at + 25,
            last_basic_attack_at_ms: at - 26,
            movement_step: {at + 27, 200}
        },
        pet_runtime: %{
          state.pet_runtime
          | next_walk_at_ms: at + 28,
            can_move_at_ms: at + 29,
            can_act_at_ms: at + 30
        }
    }
  end

  defp redirect do
    %{id: id, account_id: account} = character = insert(:prontera_character)

    :ok =
      SessionManager.create_session(account, %{
        username: "move",
        login_id1: 1,
        login_id2: 2,
        auth_code: 3
      })

    {:ok, source} =
      PlayerSupervisor.start_player(%{
        entry: :login,
        character: character,
        connection_pid: self()
      })

    on_exit(fn -> SessionManager.end_session(account) end)

    :sys.replace_state(source, fn state ->
      # Only the source VM would have this local name.
      Registry.unregister(Aesir.ZoneServer.ProcessRegistry, {:player_session, id})
      ticket = %{node: node(), map: "prontera", ip: "127.0.0.1", port: 5133, token: "token"}
      player = %{state.game_state | x: 120, y: 100, pending_map_load: :warp}
      Handoff.begin(%{state | game_state: player, handoff: %Handoff{ticket: ticket}})
    end)

    %{char_id: id, handoff: %{from: source, map: "prontera"}, connection_pid: self()}
  end
end
