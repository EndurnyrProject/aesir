defmodule Aesir.ZoneServer.Unit.Player.HandoffExportTest do
  # Supervised sessions use the shared sandbox and registry.
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.CharacterStatus
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Commons.SessionManager
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Factory
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Pet.PetState
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.Handlers.SocialHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.Handoff
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.Unit.Vending.Registry, as: Shops

  setup :set_mimic_from_context

  setup do
    character = insert(:prontera_character, save_map: "payon", save_x: 162, save_y: 58)
    %{id: id, account_id: account} = character

    :ok =
      SessionManager.create_session(account, %{
        username: "export",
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

    on_exit(fn ->
      ref = Process.monitor(source)
      assert_receive {:DOWN, ^ref, :process, ^source, _}, 2000
      SessionManager.end_session(account)
    end)

    {:ok, source: source, id: id, account: account, meta: %{from: source, map: "prontera"}}
  end

  test "the pull transfers ownership in the reply and leaves the source watching the new session",
       ctx do
    %{source: source, id: id} = ctx
    redirect(source)
    target = self()
    assert {:ok, export} = Handoff.request(ctx.meta, target)
    assert export.source == source
    assert %{pending: ^export, target: ^target} = :sys.get_state(source)
    assert {:ok, %{pid: ^target}} = Directory.whereis(id)
    assert UnitRegistry.get_unit(:player, id) == {:error, :not_found}
    assert UnitRegistry.moved_to(id) == target
    assert Registry.lookup(Aesir.ZoneServer.ProcessRegistry, {:player_session, id}) == []
    assert %Character{last_x: 120, last_y: 100} = Repo.get!(Character, id)
    GenServer.cast(source, :handoff_confirmed)
    GenServer.stop(source)
    assert UnitRegistry.moved_to(id) == nil
  end

  test "only portable rows, timers and pending replies go with the player", ctx do
    %{source: source, id: id} = ctx
    %{handoff: %{deadline: deadline}} = redirect(source)
    test = self()
    hom = System.unique_integer([:positive]) + 60_000_000
    pet = hom + 1
    units = [player: id, homunculus: hom, pet: pet]

    for {type, gid} <- units do
      if type != :player, do: assert(UnitRegistry.claim_unit_id(gid, type))
      StatusStorage.next_generation(type, gid)
      StatusStorage.apply_status(type, gid, :sc_blessing, val1: 5, duration: 60_000)
    end

    Shops.put(id, source, %{title: "Apples"})
    row = build(:pet, id: pet)

    :sys.replace_state(source, fn state ->
      player = %{state.game_state | pending_inventory_notify: [{:removed, 2, 1}]}

      companion =
        Factory.build(:homunculus_state,
          world_gid: hom,
          owner_character_id: id,
          lifecycle: :active
        )

      lock = fn -> {test, Process.monitor(test), 11} end

      state = %{
        state
        | game_state: player,
          homunculus: companion,
          pet: %{PetState.from_row(row, player) | world_gid: pet},
          interaction_lock: lock.(),
          dialog_backups: [{lock.(), true}],
          warmth: %{monitor: Process.monitor(test), token: make_ref()},
          npc_timer: %{monitor: Process.monitor(test), npc_pid: test}
      }

      SocialHandler.request(state, :party_invite, test, %{})
    end)

    assert_received {:social, {:request, :party_invite, _, {^source, ref}}}
    frame = {:chat_notice, %Aesir.Net.ChatNotice{text: "on the way"}}
    send(source, {:send, :world, frame})
    PlayerSession.warp(source, "geffen", 120, 100)
    assert {:ok, export} = Handoff.request(ctx.meta, test)
    GenServer.cast(source, :handoff_confirmed)
    assert_receive {:send, _, {:item_removed, _}}
    assert export.session.game_state.pending_inventory_notify == []
    assert export.shop == %{title: "Apples"}
    assert Shops.get(id) == :error
    assert export.outbox == [{:world, frame}]
    assert export.deferred == [{:movement, {:warp, "geffen", 120, 100}}]
    assert %{^ref => %{timer: timer}} = export.session.social_requests

    assert Enum.any?(
             export.timers,
             &(&1.handle == timer and &1.msg == {:social, {:unanswered, ref}})
           )

    refute Enum.any?(export.timers, &(&1.handle == deadline))

    assert %{
             connection_pid: nil,
             connection_monitor_ref: nil,
             directory_monitor_ref: nil,
             game_state: %{process_pid: nil},
             interaction_lock: {^test, nil, 11},
             dialog_backups: [{{^test, nil, 11}, true}],
             warmth: %{monitor: nil},
             npc_timer: %{monitor: nil}
           } = export.session

    :sys.get_state(source)
    assert {:monitors, [{:process, ^test}]} = Process.info(source, :monitors)
    assert {:links, [supervisor]} = Process.info(source, :links)
    assert supervisor == Process.whereis(PlayerSupervisor)

    for {type, gid} <- units do
      refute UnitRegistry.unit_id_exists?(gid)
      assert StatusStorage.get_unit_statuses(type, gid) == []

      assert %{statuses: [%{val1: 5}], counters: %{generation: _}} =
               Enum.find(export.statuses, &(&1.unit_type == type and &1.unit_id == gid))
    end
  end

  test "a pending checkout carries the seller identity but not its monitor", ctx do
    %{source: source, id: id} = ctx
    seller = self()
    vendor = Factory.build(:player_state, character_id: id - 1)
    UnitRegistry.register_player(vendor, seller)
    on_exit(fn -> UnitRegistry.unregister_player(vendor.character_id, seller) end)

    request = %Aesir.Net.VendingPurchaseRequest{
      vendor_unit_id: vendor.character_id,
      request_id: 1,
      shop_id: "shop"
    }

    :sys.replace_state(source, fn state ->
      {:noreply, state} = VendingHandler.handle_purchase_request(state, request)
      state
    end)

    redirect(source)
    assert {:ok, export} = Handoff.request(ctx.meta, seller)
    GenServer.cast(source, :handoff_confirmed)
    assert %{seller_pid: ^seller, monitor: nil, result: nil} = export.session.vending_purchase
  end

  test "an unconfirmed death logs out once with the original status and fallback flags", ctx do
    %{source: source, id: id} = ctx
    redirect(source)
    :sys.replace_state(source, &put_in(&1.handoff.flags, %{nosave: true}))
    stub(MapFlags, :flags, fn "prontera" -> raise ArgumentError end)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
    test = self()

    stub(CharacterPersistence, :update_position, fn char, x, y, map ->
      send(
        test,
        {:save, {map, x, y}, Directory.by_account(ctx.account), UnitRegistry.get_player_pid(id)}
      )

      CharacterPersistence.update_position(char, x, y, map, [])
    end)

    Lifecycle.subscribe()
    monitor = Process.monitor(source)
    task = Task.async(fn -> Handoff.request(ctx.meta, self()) end)
    assert {:ok, _} = Task.await(task)
    assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2000

    for _ <- 1..2 do
      assert_received {:save, {"payon", 162, 58}, {:ok, %{pid: ^source}}, {:ok, ^source}}
    end

    refute_received {:save, _, _, _}
    assert_received {:unit_lifecycle, %{unit_id: ^id}}
    refute_received {:unit_lifecycle, %{unit_id: ^id}}
    assert %Character{last_map: "payon", last_x: 162, last_y: 58} = Repo.get!(Character, id)

    assert %CharacterStatus{val1: 5} =
             Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")

    assert UnitRegistry.moved_to(id) == nil
    assert UnitRegistry.get_unit(:player, id) == {:error, :not_found}
  end

  test "a failed arrival saves the time left on the source's clock", ctx do
    %{source: source, id: id} = ctx
    redirect(source)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
    monitor = Process.monitor(source)

    arrival =
      Task.async(fn ->
        {:ok, export} = Handoff.request(ctx.meta, self())
        Handoff.Time.rebase(export, 3_600_000)
      end)

    assert %{statuses: [%{statuses: [%{expires_at: moved}]} | _]} = Task.await(arrival)
    assert moved > System.monotonic_time(:millisecond) + 3_600_000
    assert_receive {:DOWN, ^monitor, :process, ^source, :normal}, 2000

    assert %CharacterStatus{remaining_ms: left} =
             Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")

    assert left in 50_000..60_000
  end

  @tag :capture_log
  test "a failed position drain still saves the original status at logout", ctx do
    %{source: source, id: id} = ctx
    redirect(source)
    StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)

    stub(CharacterPersistence, :update_position, fn char, x, y, map ->
      if Process.put(:failed_drain, true),
        do: CharacterPersistence.update_position(char, x, y, map, []),
        else: {:error, :failed}
    end)

    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}

    assert %CharacterStatus{val1: 5} =
             Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")

    assert %Character{last_x: 120, last_y: 100} = Repo.get!(Character, id)
    assert UnitRegistry.moved_to(id) == nil
  end

  for failure <- [:refused, :raised] do
    @tag :capture_log
    test "a staged inventory write that is #{failure} keeps the player here and lands at logout",
         ctx do
      %{source: source, id: id} = ctx
      potions = insert(:inventory_item, character: Repo.get!(Character, id), amount: 9)
      spent = insert(:inventory_item, character: Repo.get!(Character, id))
      StatusStorage.apply_status(:player, id, :sc_blessing, val1: 5, duration: 60_000)
      redirect(source)

      :sys.replace_state(source, fn state ->
        both = %{0 => potions, 1 => spent}
        one = %{0 => potions}
        seven = %{0 => %{potions | amount: 7}}
        five = %{0 => %{potions | amount: 5}}

        staged = [
          {both, one, {:removed, 1}},
          {one, seven, {:reduced, 0, 7}},
          {seven, five, {:reduced, 0, 5}}
        ]

        update_in(state.game_state, &%{&1 | inventory: five, pending_inventory_persist: staged})
      end)

      stub(InventoryOps, :apply_change, fn char, old, new, change ->
        if change == {:reduced, 0, 7} and is_nil(Process.put(:failed_write, true)),
          do: failed_write(unquote(failure)),
          else: call_original(InventoryOps, :apply_change, [char, old, new, change])
      end)

      assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
      assert UnitRegistry.moved_to(id) == nil
      assert Repo.get(InventoryItem, spent.id) == nil
      assert Repo.get!(InventoryItem, potions.id).amount == 5

      assert %CharacterStatus{val1: 5} =
               Repo.get_by!(CharacterStatus, char_id: id, status_type: "sc_blessing")
    end
  end

  test "the deadline wins over a waiting pull and a second pull cannot replace it", ctx do
    %{source: source} = ctx
    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
    %{handoff: %{ticket: %{token: deadline}}} = redirect(source)
    :sys.replace_state(source, &put_in(&1.handoff.ticket.node, :other@host))
    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
    :sys.replace_state(source, &put_in(&1.handoff.ticket.node, node()))
    token = make_ref()
    parked = %{token: token, monitor: make_ref(), finish: &{:noreply, &1}, inputs: []}
    :sys.replace_state(source, &%{&1 | parked_swing: parked})
    tag = pull_async(source)
    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
    ref = Process.monitor(source)
    send(source, {:handoff, {:deadline, deadline}})
    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
    send(source, {:combat, {:swing_resume, token}})
    assert_receive {:DOWN, ^ref, :process, ^source, :normal}, 2000
    refute_received {^tag, {:ok, _}}
  end

  test "a lost directory entry does not strand a matching move", ctx do
    %{source: source} = ctx
    redirect(source)

    :sys.replace_state(source, fn state ->
      Process.demonitor(state.directory_monitor_ref, [:flush])
      GenServer.stop(state.directory_entry)
      state
    end)

    assert {:ok, _} = Handoff.request(ctx.meta, self())
    GenServer.cast(source, :handoff_confirmed)
    assert Handoff.request(ctx.meta, self()) == {:error, :handoff_failed}
  end

  for first <- [:landing, :swing] do
    test "waits for the swing and a departed companion hit, #{first} first", ctx do
      %{source: source} = ctx
      redirect(source)
      mob = System.unique_integer([:positive]) + 90_000_000
      target = Factory.build(:mob_state, instance_id: mob, map_name: "geffen", x: 101, y: 100)
      UnitRegistry.register_unit(:mob, mob, MobState, target, self())
      SpatialIndex.add_unit(:mob, mob, 101, 100, "geffen")

      on_exit(fn ->
        SpatialIndex.remove_unit(:mob, mob)
        UnitRegistry.unregister_unit(:mob, mob)
      end)

      test = self()
      now = System.monotonic_time(:millisecond)

      impact = %DelayedHit.Impact{
        token: make_ref(),
        target: {:mob, mob},
        target_pid: test,
        started_at: now,
        max_distance: 15
      }

      landing = %DelayedHit.Landing{
        at: now + 150,
        caster: {:homunculus, 7101},
        impact: impact,
        land: fn hom, _ ->
          send(test, {:landed, self()})
          hom
        end
      }

      token = make_ref()

      :sys.replace_state(source, fn state ->
        hom =
          Factory.build(:homunculus_state,
            world_gid: 7101,
            owner_character_id: ctx.id,
            map_name: "geffen",
            x: 100,
            y: 100
          )

        DelayedHit.track(landing)

        parked = %{
          token: token,
          monitor: Process.monitor(test),
          finish: &{:noreply, &1},
          inputs: []
        }

        %{state | parked_swing: parked, departed_homunculus: hom}
      end)

      tag = pull_async(source)
      settle_first(unquote(first), source, token)
      :sys.get_state(source)
      refute_received {^tag, _}
      send(source, {:combat, {:swing_resume, token}})
      assert_receive {:landed, ^source}, 1000
      assert_receive {^tag, {:ok, _}}, 1000
      GenServer.cast(source, :handoff_confirmed)
    end
  end

  defp failed_write(:refused), do: {:error, :failed}
  defp failed_write(:raised), do: raise(DBConnection.ConnectionError, "lost")

  defp settle_first(:swing, source, token), do: send(source, {:combat, {:swing_resume, token}})

  defp settle_first(:landing, source, _) do
    Aesir.TestWait.assert_eventually(fn -> :sys.get_state(source).parked_swing.inputs != [] end)
  end

  defp pull_async(source) do
    tag = make_ref()
    send(source, {:"$gen_call", {self(), tag}, {:handoff_export, self()}})
    tag
  end

  defp redirect(source) do
    :sys.replace_state(source, fn state ->
      ticket = %{node: node(), map: "prontera", ip: "127.0.0.1", port: 5133, token: "token"}
      player = %{state.game_state | x: 120, y: 100, pending_map_load: :warp}
      Handoff.begin(%{state | game_state: player, handoff: %Handoff{ticket: ticket}})
    end)
  end
end
