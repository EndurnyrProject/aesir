defmodule Aesir.ZoneServer.Mmo.FragmentClaimTest do
  @moduledoc """
  The Crystal Fragment a Wizard-linked caster spends when a Kaite sends its spell
  back: what it cancels, when it is not spent, and that none cancels two hits.
  The caster's session removes the fragments with its real handlers.
  """
  use Aesir.DataCase, async: false
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory
  import ExUnit.CaptureLog

  alias Aesir.Factory, as: Rows
  alias Aesir.Net.DamageDealt
  alias Aesir.Net.ItemRemoved
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Mmo.Combat.MagicAttack
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzStormgust
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.PlayerStateFixture
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Persistence
  alias Aesir.ZoneServer.Unit.Player.Handlers.InventoryOps
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.StateCommit
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  defmodule Session do
    @moduledoc "Runs the inventory requests a player's session gets and hands the test the others."
    use GenServer

    def start_link(args), do: GenServer.start_link(__MODULE__, args)

    @impl true
    def init({state, seed, test_pid}) do
      Process.put({EtsTable, :seed}, seed)
      {:ok, {state, test_pid}}
    end

    @impl true
    def handle_cast({:inventory, _request} = message, {state, test_pid}) do
      {:noreply, state} = PlayerSession.handle_cast(message, state)
      {:noreply, {state, test_pid}}
    end

    def handle_cast(message, {_state, test_pid} = data) do
      send(test_pid, {:session, message})
      {:noreply, data}
    end

    @impl true
    def handle_call({:commit_inventory, inventory}, _from, {state, test_pid}) do
      state = StateCommit.commit(state, %{state.game_state | inventory: inventory})
      {:reply, :ok, {state, test_pid}}
    end

    @impl true
    def handle_info(_message, data), do: {:noreply, data}
  end

  @holder 900_201
  @crusader 900_202
  @field "prontera"
  @fragment 7_321
  @fire_bolt 19

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    test_pid = self()
    stub(Targeting, :validate_enemy, fn _attacker, _target -> :ok end)
    stub(Resistance, :roll_rate, fn _rate -> true end)

    stub(Broadcast, :to_in_range, fn _map, _x, _y, _range, packet ->
      send(test_pid, {:packet, packet})
      :ok
    end)

    stub(MagicDamageCalculator, :calculate_magic_damage, fn _attacker, _target, _opts ->
      {:ok, %{damage: 100, is_critical: false}}
    end)

    :ok
  end

  test "one fragment makes a spell Kaite sent back do nothing" do
    test_pid = self()
    caster = linked_caster(2, equipment: %{def_ele: :water, reduce_damage_return: 35})
    :ok = StatusInterpreter.apply_status(:player, caster.id, :sc_energycoat)
    kaite_holder(1)

    strike(caster, additional_effect: fn _source, _target -> send(test_pid, :on_hit) end)

    assert_cancelled(caster)
    refute_received :on_hit
    refute_received {:session, {:unit, {:energy_coat_debit, _generation, _sp}}}
    assert charges() == 0
    assert fragments(caster) == 1
    # The inventory's second row, shown as spent by a skill.
    assert_received {:send, _channel, {_tag, %ItemRemoved{index: 3, amount: 1, reason: 1}}}
  end

  test "each reflected hit spends its own fragment until none is left" do
    caster = linked_caster(3)
    kaite_holder(4)

    for left <- [2, 1, 0] do
      strike(caster)
      assert_cancelled(caster)
      assert fragments(caster) == left
    end

    strike(caster)
    assert_reflected(caster)
  end

  test "the reflection lands without a fragment, without a link and under another link" do
    for caster <- [linked_caster(0), caster(1), linked_caster(1, job: :sage)] do
      held = fragments(caster)
      kaite_holder(1)

      strike(caster)
      assert_reflected(caster)
      assert fragments(caster) == held
    end
  end

  test "a reflection by equipment spends no fragment" do
    caster = linked_caster(1)
    kaite_holder(1, equipment: %{magic_damage_return: 100})

    strike(caster)
    assert_reflected(caster)
    assert charges() == 1
    assert fragments(caster) == 1
  end

  test "five reflections landing together on one fragment cancel exactly one" do
    for _round <- 1..20 do
      caster = linked_caster(1)
      kaite_holder(5)
      # Nothing is removed before every hit has asked.
      :ok = :sys.suspend(caster.session)

      1..5
      |> Enum.map(fn _ -> Task.async(fn -> strike(caster) end) end)
      |> Task.await_many()

      :ok = :sys.resume(caster.session)

      assert Enum.sort(shown(caster)) == [0, 100, 100, 100, 100]
      assert charges() == 0
      assert fragments(caster) == 0
    end
  end

  @tag game_mode: :pre_renewal
  test "a classic ground spell's hit is cancelled from its field's process" do
    caster = linked_caster(1)
    kaite_holder(2)
    StatusStorage.increment_storm_gust_counter(:player, @holder)
    for _hit <- 1..3, do: StatusStorage.increment_storm_gust_counter(:player, caster.id)

    storm_gust(caster)

    assert_cancelled(caster)
    assert fragments(caster) == 0
    refute StatusStorage.has_status?(:player, caster.id, :sc_freeze)
    # A reflected hit that dealt nothing clears the holder's count.
    assert StatusStorage.storm_gust_counter(:player, @holder) == 0

    storm_gust(caster)
    assert_reflected(caster)
  end

  test "the caster's Magic Rod still takes SP from a cancelled spell" do
    caster = linked_caster(1)
    :ok = StatusStorage.apply_status(:player, caster.id, :sc_magicrod, val1: 5, val2: 100)
    kaite_holder(1)

    strike(caster)
    assert_cancelled(caster)
    # A level 1 Fire Bolt costs 12 SP.
    assert_receive {:session, {:unit, {:restore_sp, 12}}}
    assert fragments(caster) == 0
  end

  test "a cancelled spell still meets the caster's Devotion link" do
    caster = linked_caster(2)
    crusader(105)
    devote(caster)
    kaite_holder(2)
    id = caster.id

    strike(caster)
    assert_received {:packet, %DamageDealt{src_id: ^id, target_id: ^id, damage: 0}}
    assert StatusStorage.has_status?(:player, id, :sc_devotion)

    crusader(150)
    strike(caster)
    refute_received {:packet, %DamageDealt{}}
    refute StatusStorage.has_status?(:player, id, :sc_devotion)
    assert fragments(caster) == 0
  end

  describe "a fragment claimed but not removed yet" do
    test "stays claimed when another cast replaces the link" do
      caster = linked_caster(1)
      kaite_holder(2)
      :ok = :sys.suspend(caster.session)

      strike(caster)
      assert_shown(caster, 0)
      link!(caster.id, :wizard)
      strike(caster)
      assert_shown(caster, 100)

      :ok = :sys.resume(caster.session)
      assert fragments(caster) == 0
    end

    test "is counted once when the link is replaced after its removal" do
      caster = linked_caster(2)
      kaite_holder(3)

      strike(caster)
      assert fragments(caster) == 1
      link!(caster.id, :wizard)
      strike(caster)
      assert fragments(caster) == 0
      strike(caster)

      assert shown(caster) == [0, 0, 100]
    end

    test "is owed no longer once the session no longer has one" do
      caster = linked_caster(1)
      kaite_holder(2)
      inventory = inventory(caster)
      :ok = :sys.suspend(caster.session)
      strike(caster)
      assert_shown(caster, 0)

      # The session gives the fragment away first.
      :sys.replace_state(caster.session, fn {state, test_pid} ->
        {%{state | game_state: %{state.game_state | inventory: %{}}}, test_pid}
      end)

      :ok = :sys.resume(caster.session)
      assert inventory(caster) == %{}
      refute_received {:send, _channel, {_tag, %ItemRemoved{}}}

      :ok = GenServer.call(caster.session, {:commit_inventory, inventory})
      strike(caster)
      assert_shown(caster, 0)
      assert fragments(caster) == 0
    end

    test "does not pay twice when its removal cannot be stored" do
      caster = linked_caster(1)
      kaite_holder(2)
      stub(InventoryOps, :remove, fn _id, _inventory, _index, 1 -> {:error, :unavailable} end)

      log =
        capture_log(fn ->
          strike(caster)
          assert_shown(caster, 0)
          assert fragments(caster) == 1
        end)

      assert log =~ "Crystal Fragment"
      strike(caster)
      assert_shown(caster, 100)
    end
  end

  test "a fragment the session just got counts as soon as the change is announced" do
    caster = linked_caster(0)
    item = Rows.insert(:inventory_item, character: caster.row, nameid: @fragment, amount: 1)
    {state, _test_pid} = :sys.get_state(caster.session)
    state = put_in(state.game_state.inventory, %{0 => item})

    assert SoulLink.claim_fragment({:player, caster.id}) == :none
    assert {:noreply, _state} = PlayerSession.handle_info(:inventory_changed, state)
    assert SoulLink.claim_fragment({:player, caster.id}) == :cancelled
  end

  defp assert_cancelled(%{id: id}) do
    assert_received {:packet,
                     %SkillDamage{src_id: @holder, target_id: ^id, damage: 0, missed: true}}

    assert_receive {:session, {:unit, {:apply_damage, 0, {:player, @holder}, _hit}}}
    refute_received {:packet, %SkillDamage{}}
  end

  defp assert_reflected(%{id: id}) do
    assert_received {:packet, %SkillDamage{src_id: @holder, target_id: ^id, damage: 100}}
    assert_receive {:session, {:unit, {:apply_damage, 100, {:player, @holder}, _hit}}}
    refute_received {:packet, %SkillDamage{}}
  end

  defp assert_shown(caster, damage), do: assert(shown(caster) == [damage])

  # What the caster was shown taking since the last look, in order.
  defp shown(%{id: id} = caster) do
    receive do
      {:packet, %SkillDamage{src_id: @holder, target_id: ^id, damage: damage}} ->
        [damage | shown(caster)]
    after
      0 -> []
    end
  end

  # The fragments the caster has once its session handled every request, which
  # must be what is stored.
  defp fragments(caster) do
    amount = caster |> inventory() |> Inventory.held_amount(@fragment)
    stored = for %{nameid: @fragment} = item <- Persistence.load_inventory(caster.id), do: item
    assert stored |> Enum.map(& &1.amount) |> Enum.sum() == amount
    amount
  end

  defp inventory(caster) do
    {state, _test_pid} = :sys.get_state(caster.session)
    state.game_state.inventory
  end

  defp charges do
    case StatusStorage.get_status(:player, @holder, :sc_kaite) do
      %{val2: charges} -> charges
      nil -> 0
    end
  end

  defp strike(caster, opts \\ []) do
    spell = [skill_id: @fire_bolt, skill_level: 1, element: :fire, skip_range: true]

    MagicAttack.execute_magic_attack(
      caster.player,
      {:player, @holder},
      Keyword.merge(spell, opts)
    )
  end

  defp storm_gust(caster) do
    group =
      build(:skill_unit_group,
        skill_id: 89,
        skill_name: :wz_stormgust,
        level: 1,
        caster_id: caster.id,
        caster_type: :player,
        map_name: @field,
        center: {101, 100},
        interval: 450
      )

    fn -> WzStormgust.on_unit_hit(group, {101, 100}, {:player, @holder}, 0) end
    |> Task.async()
    |> Task.await()
  end

  defp linked_caster(fragments, opts \\ []) do
    caster = caster(fragments, opts)
    link!(caster.id, Keyword.get(opts, :job, :wizard))
    caster
  end

  defp link!(id, link) do
    :ok =
      StatusInterpreter.apply_status(:player, id, :sc_spirit,
        val1: 1,
        val2: SoulLink.skill_id(link),
        duration: 600_000
      )
  end

  defp caster(fragments, opts \\ []) do
    row = Rows.insert(:character)
    potion = Rows.insert(:inventory_item, character: row)

    inventory =
      if fragments > 0 do
        item =
          Rows.insert(:inventory_item, character: row, nameid: @fragment, amount: fragments)

        %{0 => potion, 1 => item}
      else
        %{0 => potion}
      end

    {:ok, job_id} = AvailableJobs.job_name_to_id(Keyword.get(opts, :job, :wizard))
    opts = Keyword.merge(opts, job_id: job_id, inventory: inventory)
    player = player(row.id, 100, opts)
    seed = Process.get({EtsTable, :seed})

    session =
      start_supervised!(
        {Session, {build(:session_state, game_state: player), seed, self()}},
        id: make_ref()
      )

    register(player, session)
    %{id: row.id, row: row, player: player, session: session}
  end

  # A Kaite with this many charges left.
  defp kaite_holder(charges, opts \\ []) do
    holder = player(@holder, 103, opts)
    register(holder, idle_session())
    :ok = StatusStorage.apply_status(:player, @holder, :sc_kaite, val1: 7, val2: charges)
  end

  defp crusader(x), do: @crusader |> player(x, []) |> register(idle_session())

  defp devote(caster) do
    link = make_ref()

    :ok =
      StatusStorage.apply_status(:player, caster.id, :sc_devotion,
        caster_id: @crusader,
        state: %{peer: {:player, @crusader}, link_id: link, range: 10}
      )

    :ok =
      StatusStorage.apply_status(:player, @crusader, :sc_devoted_by,
        caster_id: @crusader,
        state: %{links: %{caster.id => %{peer: {:player, caster.id}, link_id: link}}}
      )
  end

  defp player(id, x, opts) do
    PlayerStateFixture.build(%{
      character_id: id,
      account_id: id,
      map_name: @field,
      x: x,
      y: 100,
      dir: 0,
      inventory: Keyword.get(opts, :inventory, %{}),
      stats: %{
        current_state: %{hp: 1_000, sp: 100},
        derived_stats: %{max_hp: 1_000, max_sp: 100, aspd: 150},
        combat_stats: %CombatStats{},
        progression: %{job_id: Keyword.get(opts, :job_id, 0), base_level: 1, job_level: 1},
        modifiers: %{equipment: Keyword.get(opts, :equipment, %{})}
      }
    })
  end

  defp register(player, session) do
    :ok = UnitRegistry.register_player(player, session)
    :ok = SpatialIndex.add_player(player.character_id, player.x, 100, @field)
  end

  defp idle_session,
    do: start_supervised!({Task, fn -> receive(do: (:stop -> :ok)) end}, id: make_ref())
end
