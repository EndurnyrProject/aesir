defmodule Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandlerTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.Net.Resurrect
  alias Aesir.Net.SkillEffect
  alias Aesir.Net.UnitDespawn
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.DirectoryHelpers
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.JobManagement
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Homunculus.Handlers.CommandHandler, as: HomunculusCommandHandler
  alias Aesir.ZoneServer.Unit.Lifecycle
  alias Aesir.ZoneServer.Unit.Lifecycle.Event
  alias Aesir.ZoneServer.Unit.Pet.Handlers.HungerHandler
  alias Aesir.ZoneServer.Unit.Player.DieCounter
  alias Aesir.ZoneServer.Unit.Player.Handlers.ExperienceHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.HealthHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.StatusManager
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @moduletag :capture_log

  @level 50

  setup :set_mimic_from_context
  setup :setup_ets_tables

  setup do
    stub(CharacterPersistence, :update_stats, fn _id, _fields, _opts -> {:ok, %Character{}} end)

    stub(CharacterPersistence, :update_character, fn _id, _fields, _opts ->
      {:ok, %Character{}}
    end)

    :ok
  end

  describe "a killing hit on a Super Novice at 99% experience" do
    test "leaves the player standing at full HP and SP, invincible, under Mental Strength 5" do
      state = session()
      before = System.monotonic_time(:millisecond)
      {:noreply, saved} = kill(state)
      later = System.monotonic_time(:millisecond)

      %{game_state: %{stats: stats} = player} = saved
      %{character_id: id} = player

      assert {player.action_state, {player.x, player.y}} == {:idle, {150, 150}}
      assert stats.current_state.hp == stats.derived_stats.max_hp
      assert stats.current_state.sp == stats.derived_stats.max_sp
      assert Invincibility.active?({:player, id})

      steel_body = StatusStorage.get_status(:player, id, :sc_steelbody)
      assert steel_body.val1 == 5
      assert steel_body.expires_at in (before + 150_000)..(later + 150_000)

      {hp, max_hp} = {StatusParams.hp(), stats.derived_stats.max_hp}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: ^hp, value: ^max_hp}}}
    end

    test "costs nothing a death costs" do
      before = %{session() | homunculus: build(:homunculus_state, lifecycle: :active)}
      %{character_id: id} = before.game_state
      :ok = Interpreter.apply_status(:player, id, :sc_blessing, val1: 10, duration: 60_000)

      {:noreply, saved} = kill(before)

      assert StatusStorage.has_status?(:player, id, :sc_blessing)
      assert saved.game_state.stats.progression == before.game_state.stats.progression
      assert saved.game_state.zeny == before.game_state.zeny
      assert DieCounter.count(saved.game_state) == 3
      assert SpiritSpheres.count(saved.game_state.spirit_spheres) == 2
      assert saved.homunculus == before.homunculus
    end

    test "shows observers a resurrection and no corpse, and is no death to the world" do
      :ok = Lifecycle.subscribe()
      state = session()
      %{character_id: id} = state.game_state

      kill(state)

      assert_received {:"$gen_cast", {:send_packet, %Resurrect{gid: ^id}}}
      assert_received {:send, _channel, {_tag, %Resurrect{gid: ^id}}}
      refute_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^id}}}
      refute_received {:unit_lifecycle, %Event{unit_id: ^id, reason: :death}}
    end

    test "is still a hit the player lived through" do
      {timer, casting} = casting(session())
      notice = %{notify_on_survive: {self(), __MODULE__, :rider}}

      {:noreply, saved} = HealthHandler.apply_damage(500, {:mob, 7}, notice, casting)

      assert saved.game_state.casting == nil
      assert Process.read_timer(timer) == false
      assert_received {:skill, {:deferred, __MODULE__, :rider}}
    end

    test "saves from a script's HP loss too" do
      state = session()
      {:noreply, saved} = HealthHandler.apply_forced_heal(-500, 0, state)

      assert PlayerState.living?(saved.game_state)

      assert saved.game_state.stats.current_state.hp ==
               saved.game_state.stats.derived_stats.max_hp
    end

    test "in Frenzy, which refuses the full heal, leaves 2 HP and the Frenzy" do
      state = session()
      %{character_id: id} = state.game_state
      :ok = StatusStorage.apply_status(:player, id, :sc_berserk, val1: 1, duration: 60_000)

      {:noreply, saved} = kill(state)

      assert saved.game_state.stats.current_state.hp == 2

      assert saved.game_state.stats.current_state.sp ==
               saved.game_state.stats.derived_stats.max_sp

      assert StatusStorage.has_status?(:player, id, :sc_berserk)
    end

    test "in Frenzy with full recovery equipment is back at full HP" do
      state = session()

      :ok =
        StatusStorage.apply_status(:player, state.game_state.character_id, :sc_berserk, val1: 1)

      state = put_in(state.game_state.stats.modifiers.equipment, %{restart_full_recover: 1})

      assert {:saved, saved} = RevivalHandler.guardian_angel(at_zero_hp(state))

      %{current_state: current, derived_stats: derived} = saved.game_state.stats
      assert current.hp == derived.max_hp
    end

    test "on a GvG map stays in place and loses its PvP points" do
      map = "revival_gvg"
      :ok = MapFlags.set_runtime(map, :gvg, true)
      state = session(%{map_name: map, pvp_point: -7})
      %{character_id: id} = state.game_state

      expect(CharacterPersistence, :update_character, fn ^id, %{pvp_point: 0}, _opts ->
        {:ok, %Character{}}
      end)

      {:noreply, saved} = kill(state)

      assert %{map_name: ^map, x: 150, y: 150, pending_map_load: nil, pvp_point: 0} =
               saved.game_state
    end

    test "off GvG maps the PvP points stay" do
      {:noreply, saved} = kill(session(%{pvp_point: -7}))
      assert saved.game_state.pvp_point == -7
    end
  end

  describe "who is saved" do
    test "a Super Novice or Super Baby, no other class" do
      for job <- [:super_novice, :super_baby] do
        assert {:saved, _state} = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end

      for job <- [:novice, :swordman, :soul_linker] do
        assert :none = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end
    end

    @tag game_mode: :renewal
    test "the expanded Super Novice classes too" do
      for job <- [:super_novice_e, :super_baby_e, :hyper_novice] do
        assert {:saved, _state} = RevivalHandler.guardian_angel(session(%{}, progression(job)))
      end
    end

    test "nobody below 99% of the next level" do
      almost = %{progression(:super_novice) | base_exp: needed(:super_novice) - 1}
      assert :none = RevivalHandler.guardian_angel(session(%{}, almost))
    end

    # The limit is 99_999_999, so 99_000_000 is the first experience at 99% of it.
    test "at the maximum base level the experience limit stands for the next level" do
      {:ok, job} = JobManagement.get_job_by_name(:super_novice)
      top = %{progression(:super_novice) | base_level: job.max_base_level}

      assert :none = RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 0}))
      assert :none = RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 98_999_999}))

      assert {:saved, _state} =
               RevivalHandler.guardian_angel(session(%{}, %{top | base_exp: 99_000_000}))
    end
  end

  describe "once per base level" do
    test "the second death of the level is a death" do
      {:noreply, saved} = kill(session())
      {:noreply, dead} = kill(saved)

      assert dead.game_state.action_state == :dead
      assert DieCounter.count(dead.game_state) == 4
    end

    test "a base level gained from experience arms it again, experience alone does not" do
      {:noreply, saved} = kill(session())

      {:noreply, same_level} = ExperienceHandler.handle_gain_exp(1, 0, saved)
      assert same_level.game_state.stats.progression.base_level == @level
      assert :none = RevivalHandler.guardian_angel(same_level)

      {:ok, next} = JobManagement.get_base_exp(:super_novice, @level)
      {:noreply, leveled} = ExperienceHandler.handle_gain_exp(next, 0, saved)
      assert leveled.game_state.stats.progression.base_level == @level + 1

      # Carried over 99% of level 50; put the player at 99% of level 51.
      exp = needed(:super_novice, @level + 1)
      leveled = put_in(leveled.game_state.stats.progression.base_exp, exp)
      assert {:saved, _state} = RevivalHandler.guardian_angel(leveled)
    end
  end

  describe "the angel's blessing at a base level gained from experience" do
    test "buffs a Super Novice at level 1 for 2 minutes" do
      %{character_id: id, stats: stats} = gain_level(:super_novice)
      barrier = div(stats.derived_stats.max_hp * 12, 100)

      assert %{val1: 1, val2: 5} = held(id, :sc_impositio, 120_000)
      assert %{val1: 1, val2: suffragium} = held(id, :sc_suffragium, 120_000)
      assert suffragium == if(GameMode.mode() == :renewal, do: 10, else: 15)
      assert %{val1: 1, val2: ^barrier, val3: 5} = held(id, :sc_kyrie, 120_000)
      assert %{val1: 1} = held(id, :sc_magnificat, 120_000)
      assert %{val1: 1} = held(id, :sc_gloria, 120_000)
      refute StatusStorage.has_status?(:player, id, :sc_blessing)
      assert stats.modifiers.status_effects.luk == 30
    end

    test "buffs every TaeKwon class at level 10 for 10 minutes" do
      for job <- [:taekwon, :star_gladiator, :soul_linker] do
        %{character_id: id} = gain_level(job)

        assert %{val1: 10, val2: 10} = held(id, :sc_blessing, 600_000)
        assert %{val1: 10, val2: 12} = held(id, :sc_increaseagi, 600_000)
        refute StatusStorage.has_status?(:player, id, :sc_kyrie)
      end
    end

    test "gives other classes nothing, nor experience without a level" do
      %{character_id: id} = gain_level(:knight)
      assert StatusStorage.get_unit_statuses(:player, id) == []

      state = session()
      ExperienceHandler.handle_gain_exp(1, 0, state)
      assert StatusStorage.get_unit_statuses(:player, state.game_state.character_id) == []
    end

    defp gain_level(job) do
      {:ok, next} = JobManagement.get_base_exp(job, @level)

      {:noreply, state} =
        ExperienceHandler.handle_gain_exp(next, 0, session(%{}, progression(job)))

      assert state.game_state.stats.progression.base_level == @level + 1
      state.game_state
    end

    defp held(id, status, duration) do
      entry = StatusStorage.get_status(:player, id, status)
      assert_in_delta entry.expires_at, System.monotonic_time(:millisecond) + duration, 5_000
      entry
    end
  end

  describe "a death under Kaizel" do
    test "stands the player up in place at 10% per level of the max HP its statuses gave" do
      for {level, percent} <- [{1, 10}, {7, 70}] do
        state = kaizel_session(level)
        plain_max = state.game_state.stats.derived_stats.max_hp
        # A maximum a status raised by a quarter; its end takes the raise back.
        raised_max = div(plain_max * 5, 4)
        state = put_in(state.game_state.stats.derived_stats.max_hp, raised_max)
        state = put_status(state, :sc_deluge)

        {:noreply, revived} = kill(state)

        %{game_state: %{stats: stats} = player} = revived
        assert {player.action_state, {player.x, player.y}} == {:idle, {150, 150}}
        assert stats.derived_stats.max_hp == plain_max
        assert stats.current_state.hp == div(raised_max * percent, 100)
        assert stats.current_state.sp == 5
        assert PlayerState.living?(player)
        assert Invincibility.active?({:player, player.character_id})
      end
    end

    test "ends every status a death ends and raises Kyrie Eleison 10 for 2 seconds" do
      state = kaizel_session(7) |> apply_status(:sc_blessing, val1: 10)
      state = apply_status(state, :sc_incmhprate, val1: 20)
      %{character_id: id} = state.game_state

      before = System.monotonic_time(:millisecond)
      {:noreply, revived} = kill(state)
      later = System.monotonic_time(:millisecond)

      held = :player |> StatusStorage.get_unit_statuses(id) |> Enum.map(& &1.type)
      assert Enum.sort(held) == [:sc_incmhprate, :sc_kyrie]

      # 10 + 2 * 10 = 30% of the max HP left, for 5 + 10 / 2 = 10 hits.
      kyrie = StatusStorage.get_status(:player, id, :sc_kyrie)
      max_hp = revived.game_state.stats.derived_stats.max_hp
      assert kyrie.val1 == 10
      assert %{shield_hp: shield, hits_remaining: 10} = kyrie.state
      assert shield == div(max_hp * 30, 100)
      assert kyrie.expires_at in (before + 2_000)..(later + 2_000)
    end

    test "with full recovery equipment is back at full HP and SP" do
      state = kaizel_session(1)
      state = put_in(state.game_state.stats.modifiers.equipment, %{restart_full_recover: 1})

      {:noreply, revived} = kill(state)

      %{current_state: current, derived_stats: derived} = revived.game_state.stats
      assert {current.hp, current.sp} == {derived.max_hp, derived.max_sp}
    end

    test "in Frenzy is not refused its HP, and the Frenzy's end then leaves 100" do
      state = kaizel_session(7)
      %{character_id: id} = state.game_state
      :ok = StatusStorage.apply_status(:player, id, :sc_berserk, state: %{penalty_armed: true})

      {:noreply, revived} = kill(state)

      %{current_state: current, derived_stats: derived} = revived.game_state.stats
      assert current.hp == div(derived.max_hp * 70, 100)
      refute StatusStorage.has_status?(:player, id, :sc_berserk)
      assert_received {:"$gen_cast", {:unit, {:set_vitals, [hp: {:at_most, 100}]}}}
    end

    test "pays each cost of the death once" do
      test_pid = self()
      map = "kaizel_pvp"
      :ok = MapFlags.set_runtime(map, :pvp, true)
      killer = System.unique_integer([:positive])
      DirectoryHelpers.receive_as(killer)

      stub(HungerHandler, :owner_died, fn state ->
        send(test_pid, :pet_told)
        state
      end)

      stub(HomunculusCommandHandler, :owner_died, fn state ->
        send(test_pid, :homunculus_told)
        state
      end)

      state = kaizel_session(7, %{map_name: map, pvp_point: 0, pvp_lost: 0})
      {:noreply, revived} = HealthHandler.apply_damage(10_000_000, {:player, killer}, state)

      # The base penalty is 1% of the experience to the next level.
      {:ok, next} = JobManagement.get_base_exp(:knight, @level)
      progression = revived.game_state.stats.progression
      assert progression.base_exp == needed(:knight) - div(next, 100)
      assert %{pvp_point: -5, pvp_lost: 1} = revived.game_state
      assert DieCounter.count(revived.game_state) == 4
      assert SpiritSpheres.count(revived.game_state.spirit_spheres) == 0

      for told <- [:pet_told, :homunculus_told, {:combat, {:pvp_kill_credit, killer}}] do
        assert_received ^told
        refute_received ^told
      end
    end

    test "shows a resurrection and its skill effect, and is no corpse and no death to the world" do
      :ok = Lifecycle.subscribe()
      state = kaizel_session(7)
      %{character_id: id} = state.game_state

      kill(state)

      assert_received {:"$gen_cast", {:send_packet, %Resurrect{gid: ^id}}}
      assert_received {:send, _channel, {_tag, %Resurrect{gid: ^id}}}

      assert_received {:"$gen_cast",
                       {:send_packet,
                        %SkillEffect{
                          skill_id: 54,
                          level: 1,
                          src_id: ^id,
                          target_id: ^id,
                          result: 1
                        }}}

      refute_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^id}}}
      refute_received {:unit_lifecycle, %Event{unit_id: ^id, reason: :death}}
    end

    test "keeps the walk, the attack order and a cast the damage could not interrupt" do
      {timer, state} = casting(kaizel_session(7))
      state = put_in(state.game_state.combat_target_id, 77)

      {:noreply, revived} = HealthHandler.apply_forced_heal(-10_000, 0, state)

      assert %{action_state: :casting, casting: %{skill_id: 14}, combat_target_id: 77} =
               revived.game_state

      assert is_integer(Process.read_timer(timer))
    end

    test "is a hit the player lived through, whose effects start after its statuses ended" do
      state = kaizel_session(7) |> apply_status(:sc_blessing, val1: 10)
      %{character_id: id} = state.game_state

      # The attacker writes its effect before the session settles the hit.
      dealt_at = StatusStorage.next_generation(:player, id)
      :ok = Interpreter.apply_status(:player, id, :sc_quagmire, val1: 5, duration: 5_000)

      metadata = %{notify_on_survive: {self(), __MODULE__, :rider}, dealt_at: dealt_at}
      {:noreply, _revived} = HealthHandler.apply_damage(500_000, {:mob, 7}, metadata, state)

      refute StatusStorage.has_status?(:player, id, :sc_blessing)
      refute StatusStorage.has_status?(:player, id, :sc_kaizel)
      assert StatusStorage.has_status?(:player, id, :sc_quagmire)
      assert_received {:skill, {:deferred, __MODULE__, :rider}}
    end

    test "leaves a status that replaced an older one while the older ones were ending" do
      state = apply_status(kaizel_session(7), :sc_quagmire, val1: 1)
      %{character_id: id} = state.game_state
      held = StatusStorage.get_unit_statuses(:player, id)
      dealt_at = StatusStorage.next_generation(:player, id)
      :ok = Interpreter.apply_status(:player, id, :sc_quagmire, val1: 5, duration: 5_000)
      stub(StatusStorage, :get_unit_statuses, fn :player, ^id -> held end)

      {:ok, _events} =
        Interpreter.remove_on_death_with_events(:player, id, started_before: dealt_at)

      assert %{val1: 5} = StatusStorage.get_status(:player, id, :sc_quagmire)
      refute StatusStorage.has_status?(:player, id, :sc_kaizel)
    end

    test "is used up even when it was given after the killing hit was dealt" do
      id = System.unique_integer([:positive]) + 2_000_000
      dealt_at = StatusStorage.next_generation(:player, id)
      state = kaizel_session(7, %{character_id: id})

      {:noreply, revived} =
        HealthHandler.apply_damage(500_000, {:mob, 7}, %{dealt_at: dealt_at}, state)

      assert PlayerState.living?(revived.game_state)
      refute StatusStorage.has_status?(:player, revived.game_state.character_id, :sc_kaizel)
    end

    test "a delayed hit queued behind the killing one is dropped; one dealt at once still lands" do
      {:noreply, revived} = kill(kaizel_session(7))
      %{character_id: id, stats: %{current_state: %{hp: hp}}} = revived.game_state
      assert Invincibility.active?({:player, id})

      landing = %{landing?: true}
      assert {:noreply, ^revived} = HealthHandler.apply_damage(hp, {:mob, 8}, landing, revived)
      assert {:noreply, ^revived} = HealthHandler.apply_coma({:mob, 8}, landing, revived)

      {:noreply, hit} = HealthHandler.apply_damage(hp - 1, {:mob, 8}, revived)
      assert hit.game_state.stats.current_state.hp == 1
      assert DieCounter.count(hit.game_state) == 4
    end

    test "is never seen alive without its invincibility" do
      state = kaizel_session(7)
      %{character_id: id} = state.game_state
      test_pid = self()

      stub(UnitRegistry, :update_unit_state, fn :player, ^id, player ->
        send(test_pid, {:published, player.stats.current_state.hp, player.invincible_timer})
        call_original(UnitRegistry, :update_unit_state, [:player, id, player])
      end)

      kill(state)
      for {hp, timer} <- published(), hp > 0, do: assert(timer)
    end

    test "works once: the next death is a death" do
      {:noreply, revived} = kill(kaizel_session(7))
      {:noreply, dead} = kill(revived)

      assert dead.game_state.action_state == :dead
      assert DieCounter.count(dead.game_state) == 5
    end

    test "on a GvG map is an ordinary death that ends Kaizel too" do
      for flag <- [:gvg, :gvg_castle] do
        map = "kaizel_#{flag}"
        :ok = MapFlags.set_runtime(map, flag, true)
        state = kaizel_session(7, %{map_name: map})
        %{character_id: id} = state.game_state

        {:noreply, dead} = kill(state)

        assert dead.game_state.action_state == :dead
        refute StatusStorage.has_status?(:player, id, :sc_kaizel)
        refute StatusStorage.has_status?(:player, id, :sc_kyrie)
        assert_received {:"$gen_cast", {:send_packet, %UnitDespawn{gid: ^id}}}
      end
    end

    test "a Super Novice's angel answers first and leaves Kaizel held" do
      state = apply_status(session(), :sc_kaizel, val1: 7)
      {:noreply, saved} = kill(state)

      assert StatusStorage.has_status?(:player, saved.game_state.character_id, :sc_kaizel)
      assert DieCounter.count(saved.game_state) == 3
    end
  end

  defp published do
    receive do
      {:published, hp, timer} -> [{hp, timer} | published()]
    after
      0 -> []
    end
  end

  defp kill(state), do: HealthHandler.apply_damage(10_000_000, {:mob, 7}, state)

  # A hurt knight at 99% experience under Kaizel, set up as `session/2`.
  defp kaizel_session(level, attrs \\ %{}) do
    attrs |> session(progression(:knight)) |> apply_status(:sc_kaizel, val1: level)
  end

  # A held status whose start has not reached the session's stats.
  defp put_status(state, status) do
    id = state.game_state.character_id
    :ok = Interpreter.apply_status(:player, id, status, val1: 5, duration: 60_000)
    state
  end

  defp apply_status(state, status, params) do
    {:reply, :ok, state} =
      StatusManager.handle_apply_status(status, [duration: 1_800_000] ++ params, state)

    state
  end

  # 99% of the experience to the next level, rounded up.
  defp needed(job, level \\ @level) do
    {:ok, next} = JobManagement.get_base_exp(job, level)
    div(next * 99 + 99, 100)
  end

  defp progression(job) do
    {:ok, job_id} = AvailableJobs.job_name_to_id(job)

    %{
      job_id: job_id,
      base_level: @level,
      job_level: 10,
      base_exp: needed(job),
      job_exp: 5,
      skill_point: 0,
      status_point: 0
    }
  end

  # A hurt Super Novice with three deaths and two spheres, watched by an
  # observer whose session is the test process.
  defp session(attrs \\ %{}, progression \\ nil) do
    observer = build(:player_state)

    :ok =
      UnitRegistry.register_unit(:player, observer.character_id, PlayerState, observer, self())

    expires_at = System.monotonic_time(:millisecond) + 60_000
    {spheres, _sphere} = SpiritSpheres.summon(SpiritSpheres.new(), expires_at, 5)
    {spheres, _sphere} = SpiritSpheres.summon(spheres, expires_at, 5)

    player =
      build(
        :player_state,
        Map.merge(
          %{
            vars: %{DieCounter.var() => 3},
            zeny: 1_000,
            spirit_spheres: spheres,
            visible_players: MapSet.new([observer.character_id]),
            stats: %{progression: progression || progression(:super_novice)}
          },
          attrs
        )
      )

    %{character_id: id, map_name: map, x: x, y: y} = player
    stats = Calculator.calculate_stats(player.stats, id)

    player = %{
      player
      | stats: put_in(stats.current_state, %{stats.current_state | hp: 40, sp: 5})
    }

    :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    :ok = SpatialIndex.add_player(id, x, y, map)

    build(:session_state, game_state: player)
  end

  defp at_zero_hp(state), do: put_in(state.game_state.stats.current_state.hp, 0)

  defp casting(state) do
    now = System.monotonic_time(:millisecond)
    timer = Process.send_after(self(), :cast_complete, 60_000)

    context = %{
      skill_id: 14,
      skill_level: 10,
      target: :self,
      element: :water,
      started_at: now,
      fixed_until: now,
      total_until: now + 60_000,
      timer_ref: timer,
      token: make_ref(),
      interruptible: true
    }

    {:ok, player} = PlayerState.transition_to(state.game_state, :casting, context)
    {timer, %{state | game_state: player}}
  end
end
