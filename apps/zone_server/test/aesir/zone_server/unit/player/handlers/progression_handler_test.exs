defmodule Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandlerTest do
  use ExUnit.Case, async: false
  import Bitwise
  import Mimic

  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.Net.SkillList
  alias Aesir.Net.SpriteChange
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonMission
  alias Aesir.ZoneServer.Mmo.StatPoint
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Party.Manager
  alias Aesir.ZoneServer.Party.Member
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.LookType
  alias Aesir.ZoneServer.Unit.Player.Handlers.EquipmentHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.FalconHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.MountHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.ProgressionHandler
  alias Aesir.ZoneServer.Unit.Player.Handlers.VendingHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.Calculator
  alias Aesir.ZoneServer.Unit.UnitRegistry

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    StatusStorage.remove_status(:player, 1000, :sc_riding)
    StatusStorage.remove_status(:player, 1000, :sc_falcon)

    on_exit(fn ->
      StatusStorage.remove_status(:player, 1000, :sc_riding)
      StatusStorage.remove_status(:player, 1000, :sc_falcon)
    end)

    :ok
  end

  {:ok, knight_id} = AvailableJobs.job_name_to_id(:knight)
  @knight_id knight_id
  {:ok, novice_id} = AvailableJobs.job_name_to_id(:novice)
  @novice_id novice_id
  {:ok, novice_high_id} = AvailableJobs.job_name_to_id(:novice_high)
  @novice_high_id novice_high_id
  {:ok, swordman_id} = AvailableJobs.job_name_to_id(:swordman)
  @swordman_id swordman_id
  {:ok, swordman_high_id} = AvailableJobs.job_name_to_id(:swordman_high)
  @swordman_high_id swordman_high_id
  {:ok, lord_knight_id} = AvailableJobs.job_name_to_id(:lord_knight)
  @lord_knight_id lord_knight_id
  {:ok, baby_swordman_id} = AvailableJobs.job_name_to_id(:baby_swordman)
  @baby_swordman_id baby_swordman_id
  {:ok, merchant_id} = AvailableJobs.job_name_to_id(:merchant)
  @merchant_id merchant_id
  {:ok, dragon_knight_id} = AvailableJobs.job_name_to_id(:dragon_knight)
  @dragon_knight_id dragon_knight_id
  {:ok, dragon_knight2_id} = AvailableJobs.job_name_to_id(:dragon_knight2)
  @dragon_knight2_id dragon_knight2_id
  {:ok, rune_knight_id} = AvailableJobs.job_name_to_id(:rune_knight)
  @rune_knight_id rune_knight_id
  {:ok, bard_id} = AvailableJobs.job_name_to_id(:bard)
  @bard_id bard_id
  {:ok, dancer_id} = AvailableJobs.job_name_to_id(:dancer)
  @dancer_id dancer_id
  @unknown_job_id 99_999
  @quest_skill_id 99_022
  @quest_definition Definition.build!(
                      [
                        id: @quest_skill_id,
                        name: :fixture_archer_quest,
                        display_name: "Fixture Archer Quest",
                        max_level: 1,
                        quest_skill: true,
                        quest_owner_job: :archer
                      ],
                      __MODULE__
                    )

  setup do
    stub(UnitRegistry, :update_unit_state, fn :player, 1000, _ -> :ok end)

    stub(UnitRegistry, :get_unit_info, fn :player, 1000 ->
      {:ok,
       %{
         unit_id: 1000,
         unit_type: :player,
         race: :human,
         element: :neutral,
         element_level: 1,
         boss_flag: false,
         size: :medium,
         stats: %{level: 50, base_level: 50, str: 10, agi: 1, vit: 1, int: 1, dex: 1, luk: 1}
       }}
    end)

    stub(CharacterPersistence, :update_character, fn 1000, attrs, async: async ->
      assert async == not Map.has_key?(attrs, :class)
      {:ok, %{}}
    end)

    stub(Broadcast, :to_player, fn _char_id, _packet -> :ok end)
    stub(Broadcast, :to_visible_players, fn _game_state, _packet, _opts -> :ok end)

    :ok
  end

  defp state do
    base = PlayerState.new(character())
    %SessionState{connection_pid: self(), game_state: base}
  end

  defp state_with(progression_overrides) do
    base = PlayerState.new(character())
    progression = struct(base.stats.progression, progression_overrides)
    game_state = %{base | stats: %{base.stats | progression: progression}}
    %SessionState{connection_pid: self(), game_state: game_state}
  end

  defp state_with_gs(progression_overrides, gs_overrides) do
    base = PlayerState.new(character())
    progression = struct(base.stats.progression, progression_overrides)
    game_state = struct(%{base | stats: %{base.stats | progression: progression}}, gs_overrides)
    %SessionState{connection_pid: self(), game_state: game_state}
  end

  # Settles the recalculation basis so only the reset can bump the generation.
  defp primed(%{game_state: game_state} = state) do
    stats = Calculator.calculate_stats(game_state.stats, game_state.character_id)
    %{state | game_state: %{game_state | stats: stats}}
  end

  # The player's own sprite changes delivered so far, in order, as {type, val, val2}.
  defp sprite_changes do
    receive do
      {:send, _channel, {:sprite_change, %SpriteChange{gid: 1000} = change}} ->
        [{change.type, change.val, change.val2} | sprite_changes()]
    after
      0 -> []
    end
  end

  defp catalog_id(name) do
    {:ok, definition} = Catalog.by_name(name)
    definition.id
  end

  defp stub_quest_definition do
    stub(Catalog, :by_id, fn
      @quest_skill_id -> {:ok, @quest_definition}
      skill_id -> call_original(Catalog, :by_id, [skill_id])
    end)
  end

  defp character do
    %Aesir.Commons.Models.Character{
      id: 1000,
      account_id: 2000,
      name: "Swordy",
      last_map: "prontera",
      last_x: 150,
      last_y: 150,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 10,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 50,
      job_level: 50,
      class: 1
    }
  end

  describe "handle_add_base_level/2 trait-point grant" do
    @tag game_mode: :renewal
    test "leveling 200 -> 201 grants +3 trait points" do
      state = state_with(job_id: @dragon_knight_id, base_level: 200)

      {:noreply, new_state} = ProgressionHandler.handle_add_base_level(1, state)

      assert new_state.game_state.stats.progression.trait_point == 3
    end

    @tag game_mode: :renewal
    test "leveling 204 -> 205 grants +7 trait points" do
      state = state_with(job_id: @dragon_knight_id, base_level: 204)

      {:noreply, new_state} = ProgressionHandler.handle_add_base_level(1, state)

      assert new_state.game_state.stats.progression.trait_point == 7
    end

    test "leveling below 201 grants 0 trait points" do
      state = state_with(job_id: @swordman_id, base_level: 50)

      {:noreply, new_state} = ProgressionHandler.handle_add_base_level(1, state)

      assert new_state.game_state.stats.progression.trait_point == 0
    end

    test "a Swordman stops at level 99 and gains no trait points" do
      state = state_with(job_id: @swordman_id, base_level: 90)

      {:noreply, new_state} = ProgressionHandler.handle_add_base_level(20, state)

      assert new_state.game_state.stats.progression.base_level == 99
      assert new_state.game_state.stats.progression.trait_point == 0
    end

    @tag game_mode: :renewal
    test "trait_point is persisted" do
      test_pid = self()

      stub(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      state = state_with(job_id: @dragon_knight_id, base_level: 200)

      ProgressionHandler.handle_add_base_level(1, state)

      assert_received {:persisted, %{trait_point: 3}}
    end

    @tag game_mode: :renewal
    test "trait_point is synced as a ParamChange" do
      state = state_with(job_id: @dragon_knight_id, base_level: 200)

      ProgressionHandler.handle_add_base_level(1, state)

      trait_point = StatusParams.trait_point()

      assert_received {:send, _channel,
                       {:param_change, %ParamChange{var_id: ^trait_point, value: 3}}}
    end
  end

  describe "apply_job_change/2 with a valid job id" do
    test "updates progression.job_id, recomputes stats, and returns {:ok, new_state}" do
      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@knight_id, state())

      assert new_state.game_state.stats.progression.job_id == @knight_id
    end

    test "broadcasts the base-look SpriteChange to the player" do
      ProgressionHandler.apply_job_change(@knight_id, state())

      assert_received {:send, _channel,
                       {:sprite_change, %SpriteChange{gid: 1000, val: @knight_id}}}
    end

    test "preserves the outgoing job level across promotion and login" do
      test_pid = self()

      expect(CharacterPersistence, :update_character, fn 1000, attrs, async: false ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      state = state_with(job_id: @swordman_id, job_level: 40)
      assert {:ok, promoted} = ProgressionHandler.apply_job_change(@knight_id, state)
      assert promoted.game_state.stats.progression.job_change_levels == %{"second" => 40}
      assert_received {:persisted, %{job_level: 1, job_change_levels: %{"second" => 40}} = attrs}
      reloaded = PlayerState.new(struct(character(), attrs))
      assert reloaded.stats.progression.job_change_levels == %{"second" => 40}
    end

    test "sends a refreshed SkillList built from the new progression" do
      ProgressionHandler.apply_job_change(@knight_id, state())

      assert_received {:send, :bulk, {:skill_list, %SkillList{}}}
    end

    test "redraws the whole look: base, hair, palette and body, then every equipment slot" do
      stub(EquipmentHandler, :recheck_requirements, fn _context, state -> {:ok, state} end)

      equipment =
        Stats.equipment_from_inventory([
          %InventoryItem{nameid: 1101, amount: 1, equip: 2, identify: 1},
          %InventoryItem{nameid: 2101, amount: 1, equip: 32, identify: 1},
          %InventoryItem{nameid: 2224, amount: 1, equip: 768, identify: 1},
          %InventoryItem{nameid: 2218, amount: 1, equip: 1, identify: 1},
          %InventoryItem{nameid: 2401, amount: 1, equip: 64, identify: 1}
        ])

      %{game_state: gs} = state = state_with_gs([job_id: @swordman_id], hair: 5, clothes_color: 3)
      state = %{state | game_state: %{gs | stats: %{gs.stats | equipment: equipment}}}

      {:ok, _new_state} = ProgressionHandler.apply_job_change(@knight_id, state)

      assert sprite_changes() == [
               {LookType.base(), @knight_id, 0},
               {LookType.hair(), 5, 0},
               {LookType.clothes_color(), 3, 0},
               {LookType.body2(), @knight_id, 0},
               {LookType.weapon(), 2, 1},
               {LookType.shoes(), 2401, 0},
               {LookType.head_bottom(), 8, 0},
               {LookType.head_top(), 1, 0},
               {LookType.head_mid(), 0, 0},
               {LookType.robe(), 0, 0}
             ]
    end

    test "publishes the numeric job and final healed vitals to the party" do
      state = state_with_gs([job_id: @swordman_id], party_id: 7)

      expect(Manager, :sync_member, fn 7, 1000, member ->
        assert %Member{
                 char_id: 1000,
                 name: "Swordy",
                 job_id: @knight_id,
                 base_level: 50,
                 hp: hp,
                 max_hp: max_hp,
                 sp: sp,
                 max_sp: max_sp,
                 ap: ap,
                 max_ap: max_ap,
                 online: true,
                 map_name: "prontera"
               } = member

        assert hp == max_hp
        assert sp == max_sp
        assert ap == max_ap
        {:ok, %{}}
      end)

      assert {:ok, _new_state} = ProgressionHandler.apply_job_change(@knight_id, state)
    end

    test "publishes a job-only party transition" do
      state = state_with_gs([job_id: @swordman_id], party_id: 7)
      stats = state.game_state.stats

      current = %{
        stats.current_state
        | hp: stats.derived_stats.max_hp,
          sp: stats.derived_stats.max_sp,
          ap: stats.derived_stats.max_ap
      }

      state = put_in(state.game_state.stats.current_state, current)
      stub(Calculator, :calculate_stats, fn unchanged, 1000 -> unchanged end)

      expect(Manager, :sync_member, fn 7, 1000, %Member{job_id: @knight_id} ->
        {:ok, %{}}
      end)

      assert {:ok, _new_state} = ProgressionHandler.apply_job_change(@knight_id, state)
    end
  end

  describe "apply_job_change/2 transcendent status points" do
    test "entering a transcendent class from a normal one adds 52" do
      state = state_with(job_id: @knight_id, status_point: 10)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@novice_high_id, state)
      assert new_state.game_state.stats.progression.status_point == 62

      state = state_with(job_id: @knight_id, status_point: 10)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@lord_knight_id, state)
      assert new_state.game_state.stats.progression.status_point == 62
    end

    test "leaving a transcendent class takes back 52, or resets the stats when fewer are left" do
      state = state_with(job_id: @swordman_high_id, status_point: 60)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      assert new_state.game_state.stats.progression.status_point == 8

      state = state_with(job_id: @swordman_high_id, status_point: 10)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      assert new_state.game_state.stats.progression.status_point == StatPoint.points_at(50)

      assert %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1} =
               new_state.game_state.stats.base_stats
    end

    test "moving between transcendent classes keeps the pool, skill points, and quest skills" do
      trick_dead = catalog_id(:nv_trickdead)

      state =
        state_with(
          job_id: @novice_high_id,
          job_level: 10,
          job_exp: 500,
          status_point: 37,
          skill_point: 4,
          learned_skills: %{trick_dead => 1}
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_high_id, state)
      progression = new_state.game_state.stats.progression

      assert progression.status_point == 37
      assert progression.skill_point == 4
      assert progression.learned_skills[trick_dead] == 1
      assert progression.job_level == 1
      assert progression.job_exp == 0
    end
  end

  describe "apply_job_change/2 with an unknown job id" do
    test "returns {:error, :unknown_job} without mutating state" do
      original = state()
      reject(&EquipmentHandler.recheck_requirements/2)

      assert {:error, :unknown_job} =
               ProgressionHandler.apply_job_change(@unknown_job_id, original)
    end

    test "does not broadcast, persist, or send a skill list" do
      reject(&Broadcast.to_player/2)
      reject(&CharacterPersistence.update_character/3)

      ProgressionHandler.apply_job_change(@unknown_job_id, state())

      refute_received {:send, :bulk, {:skill_list, _}}
    end
  end

  describe "apply_job_change/2 sex-paired jobs" do
    test "a female character requesting bard becomes a dancer" do
      state = state_with_gs([job_id: @novice_id], sex: "F")

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@bard_id, state)
      assert new_state.game_state.stats.progression.job_id == @dancer_id
    end

    test "allows a male character requesting bard" do
      state = state_with_gs([job_id: @novice_id], sex: "M")

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@bard_id, state)
      assert new_state.game_state.stats.progression.job_id == @bard_id
    end

    test "a male character requesting dancer becomes a bard" do
      state = state_with_gs([job_id: @novice_id], sex: "M")

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@dancer_id, state)
      assert new_state.game_state.stats.progression.job_id == @bard_id
    end

    test "allows a female character requesting dancer" do
      state = state_with_gs([job_id: @novice_id], sex: "F")

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@dancer_id, state)
      assert new_state.game_state.stats.progression.job_id == @dancer_id
    end

    test "a female Archer High sent to clown becomes a gypsy" do
      {:ok, archer_high_id} = AvailableJobs.job_name_to_id(:archer_high)
      {:ok, clown_id} = AvailableJobs.job_name_to_id(:clown)
      {:ok, gypsy_id} = AvailableJobs.job_name_to_id(:gypsy)
      state = state_with_gs([job_id: archer_high_id], sex: "F")

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(clown_id, state)
      assert new_state.game_state.stats.progression.job_id == gypsy_id
    end

    test "sex_adjusted_job/2 swaps every sex-paired family and leaves other jobs alone" do
      pairs = [
        bard: :dancer,
        clown: :gypsy,
        baby_bard: :baby_dancer,
        minstrel: :wanderer,
        minstrel_t: :wanderer_t,
        baby_minstrel: :baby_wanderer,
        kagerou: :oboro,
        baby_kagerou: :baby_oboro,
        shinkiro: :shiranui,
        troubadour: :trouvere
      ]

      for {male, female} <- pairs do
        {:ok, male_id} = AvailableJobs.job_name_to_id(male)
        {:ok, female_id} = AvailableJobs.job_name_to_id(female)

        assert ProgressionHandler.sex_adjusted_job(female_id, "M") == male_id
        assert ProgressionHandler.sex_adjusted_job(male_id, "F") == female_id
        assert ProgressionHandler.sex_adjusted_job(male_id, "M") == male_id
      end

      for job <- [:knight, :knight2, :lord_knight, :archer_high] do
        {:ok, job_id} = AvailableJobs.job_name_to_id(job)

        assert ProgressionHandler.sex_adjusted_job(job_id, "F") == job_id
      end
    end

    test "requesting the twin of the current job is a no-op" do
      state = state_with_gs([job_id: @dancer_id], sex: "F")
      reject(&CharacterPersistence.update_character/3)

      assert {:ok, ^state} = ProgressionHandler.apply_job_change(@bard_id, state)
    end
  end

  describe "apply_job_change/2 rAthena cleanup" do
    test "prunes out-of-tree skills without refunding, keeps in-tree skills" do
      sm_bash = catalog_id(:sm_bash)
      tf_steal = catalog_id(:tf_steal)

      state =
        state_with(
          job_id: @novice_id,
          learned_skills: %{sm_bash => 3, tf_steal => 5},
          skill_point: 2,
          job_level: 40,
          job_exp: 500
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      progression = new_state.game_state.stats.progression

      assert progression.learned_skills == %{sm_bash => 3}
      assert progression.skill_point == 2
    end

    test "retains permanent quest skills while pruning normal out-of-tree skills" do
      stub_quest_definition()
      sm_bash = catalog_id(:sm_bash)

      state =
        state_with(
          job_id: @swordman_id,
          learned_skills: %{sm_bash => 3, @quest_skill_id => 1},
          skill_point: 2
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@merchant_id, state)
      progression = new_state.game_state.stats.progression

      assert progression.learned_skills == %{@quest_skill_id => 1}
      assert progression.skill_point == 2
    end

    test "resets job level to 1 and job exp to 0" do
      state = state_with(job_id: @novice_id, job_level: 40, job_exp: 500)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      progression = new_state.game_state.stats.progression

      assert progression.job_level == 1
      assert progression.job_exp == 0
    end

    test "a change to the current job is a no-op returning state unchanged" do
      state =
        state_with(
          job_id: @novice_id,
          job_level: 40,
          learned_skills: %{catalog_id(:nv_basic) => 9}
        )

      reject(&EquipmentHandler.recheck_requirements/2)
      assert {:ok, ^state} = ProgressionHandler.apply_job_change(@novice_id, state)
      refute_received {:send, :bulk, {:skill_list, _}}
    end
  end

  describe "apply_job_change/2 cart cleanup" do
    test "keeps the mounted cart when the new job retains Push Cart" do
      {:ok, blacksmith_id} = AvailableJobs.job_name_to_id(:blacksmith)
      skills = %{catalog_id(:mc_pushcart) => 5}
      state = state_with_gs([job_id: @merchant_id, learned_skills: skills], cart_type: 1)

      assert {:ok, changed} = ProgressionHandler.apply_job_change(blacksmith_id, state)
      assert changed.game_state.cart_type == 1
      assert changed.game_state.stats.progression.learned_skills == skills
    end

    test "unmounts a loaded cart when the new job drops Push Cart" do
      cart = %{0 => %InventoryItem{id: 9, nameid: 501, amount: 3}}

      state =
        state_with_gs(
          [job_id: @merchant_id, learned_skills: %{catalog_id(:mc_pushcart) => 5}],
          cart_type: 1,
          cart: cart
        )

      assert {:ok, changed} = ProgressionHandler.apply_job_change(@swordman_id, state)
      assert changed.game_state.stats.progression.job_id == @swordman_id
      assert changed.game_state.cart_type == 0
      assert changed.game_state.cart == cart
    end

    test "proceeds when no cart is mounted even though MC_PUSHCART is dropped" do
      state =
        state_with_gs(
          [job_id: @novice_id, learned_skills: %{catalog_id(:mc_pushcart) => 5}],
          cart_type: 0
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      assert new_state.game_state.stats.progression.learned_skills == %{}
    end
  end

  describe "apply_job_change/2 equipment preflight" do
    test "checks the target job against the current level and continues with the returned state" do
      state = state_with(job_id: @novice_id, base_level: 50)

      expect(EquipmentHandler, :recheck_requirements, fn context, checked_state ->
        assert context == %{job_id: @swordman_id, base_level: 50, sex: "M"}
        assert checked_state.game_state.stats.progression.job_id == @novice_id
        {:ok, Map.put(checked_state, :preflight_marker, true)}
      end)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      assert new_state.preflight_marker
      assert new_state.game_state.stats.progression.job_id == @swordman_id
    end

    for {category, target_job_id} <- [
          normal: @swordman_id,
          upper: @swordman_high_id,
          baby: @baby_swordman_id,
          third_upper: @rune_knight_id
        ] do
      test "passes the #{category} target identity rather than the old job", %{} do
        target_job_id = unquote(target_job_id)
        state = state_with(job_id: @novice_id, base_level: 99)

        expect(EquipmentHandler, :recheck_requirements, fn context, checked_state ->
          assert context.job_id == target_job_id
          assert context.job_id != checked_state.game_state.stats.progression.job_id
          {:error, :cleanup_failed}
        end)

        assert {:error, :cleanup_failed} =
                 ProgressionHandler.apply_job_change(target_job_id, state)
      end
    end

    test "propagates cleanup errors before vending or progression side effects" do
      state = state_with_gs([job_id: @novice_id], vending_shop: %{shop_id: "job-change-fixture"})
      reject(&VendingHandler.close_shop/2)
      reject(&CharacterPersistence.update_character/3)
      reject(&Broadcast.to_player/2)

      expect(EquipmentHandler, :recheck_requirements, fn _context, ^state ->
        {:error, :cleanup_failed}
      end)

      assert {:error, :cleanup_failed} =
               ProgressionHandler.apply_job_change(@swordman_id, state)

      refute_received {:send, _channel, _packet}
    end
  end

  describe "apply_job_change/2 riding dismount" do
    test "force-dismounts a mounted Peco-Peco when the new job's tree drops KN_RIDING" do
      riding_bit = Option.id(:riding)
      kn_riding = catalog_id(:kn_riding)
      kn_cavalier = catalog_id(:kn_cavaliermastery)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_riding, val1: 3)

      state =
        state_with_gs(
          [job_id: @knight_id, learned_skills: %{kn_riding => 1, kn_cavalier => 3}],
          option: riding_bit
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@merchant_id, state)

      refute MountHandler.riding?(new_state)
      assert new_state.game_state.option == 0
      refute StatusStorage.has_status?(:player, 1000, :sc_riding)
    end

    test "keeps the mount when the new job's tree still grants KN_RIDING" do
      riding_bit = Option.id(:riding)
      kn_riding = catalog_id(:kn_riding)
      kn_cavalier = catalog_id(:kn_cavaliermastery)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_riding, val1: 3)

      state =
        state_with_gs(
          [job_id: @swordman_id, learned_skills: %{kn_riding => 1, kn_cavalier => 3}],
          option: riding_bit
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@knight_id, state)

      assert MountHandler.riding?(new_state)
      assert new_state.game_state.option == riding_bit
      assert StatusStorage.has_status?(:player, 1000, :sc_riding)
    end

    test "is a no-op when the player is not mounted" do
      kn_riding = catalog_id(:kn_riding)
      state = state_with(job_id: @swordman_id, learned_skills: %{kn_riding => 1})

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@knight_id, state)

      refute MountHandler.riding?(new_state)
      refute StatusStorage.has_status?(:player, 1000, :sc_riding)
    end
  end

  describe "reset_skills/1" do
    test "refunds learned levels into skill points and clears them" do
      sm_bash = catalog_id(:sm_bash)

      state = state_with(job_id: @swordman_id, learned_skills: %{sm_bash => 4}, skill_point: 1)

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)
      progression = new_state.game_state.stats.progression

      assert progression.learned_skills == %{}
      assert progression.skill_point == 5
    end

    test "a reset that refunds points is a full recalculation, one that refunds nothing is not" do
      stub_quest_definition()

      refund =
        primed(state_with(job_id: @swordman_id, learned_skills: %{catalog_id(:sm_bash) => 4}))

      nothing = primed(state_with(job_id: @swordman_id, learned_skills: %{@quest_skill_id => 1}))

      assert {:ok, refunded} = ProgressionHandler.reset_skills(refund)
      assert {:ok, unchanged} = ProgressionHandler.reset_skills(nothing)

      assert refunded.game_state.stats.generation == refund.game_state.stats.generation + 1
      assert unchanged.game_state.stats.generation == nothing.game_state.stats.generation
    end

    test "retains permanent quest skills without refunding them" do
      stub_quest_definition()

      state =
        state_with(
          job_id: @swordman_id,
          learned_skills: %{@quest_skill_id => 1},
          skill_point: 3
        )

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)
      progression = new_state.game_state.stats.progression

      assert progression.learned_skills == %{@quest_skill_id => 1}
      assert progression.skill_point == 3
    end

    test "re-sends the skill list" do
      state = state_with(job_id: @swordman_id, learned_skills: %{catalog_id(:sm_bash) => 2})

      ProgressionHandler.reset_skills(state)

      assert_received {:send, :bulk, {:skill_list, %SkillList{}}}
    end

    test "syncs recalculated stats to the client (not just the skill list)" do
      state = state_with(job_id: @swordman_id, learned_skills: %{catalog_id(:sm_bash) => 2})

      ProgressionHandler.reset_skills(state)

      aspd = StatusParams.aspd()
      assert_received {:send, _channel, {:param_change, %ParamChange{var_id: ^aspd}}}
    end

    test "publishes maxima changed by the refunded passive against the pre-reset snapshot" do
      state =
        state_with_gs(
          [job_id: @swordman_id, learned_skills: %{catalog_id(:sm_bash) => 2}],
          party_id: 7
        )

      stats = state.game_state.stats
      derived = %{stats.derived_stats | max_hp: 500}
      current = %{stats.current_state | hp: 500}

      state =
        put_in(state.game_state.stats, %{stats | derived_stats: derived, current_state: current})

      stub(Calculator, :calculate_stats, fn recalculated, 1000 ->
        %{recalculated | derived_stats: %{recalculated.derived_stats | max_hp: 250}}
      end)

      expect(Manager, :sync_member, fn 7, 1000, member ->
        assert %Member{hp: 250, max_hp: 250} = member
        {:ok, %{}}
      end)

      assert {:ok, _new_state} = ProgressionHandler.reset_skills(state)
    end

    test "refunds Push Cart and removes the mounted cart" do
      :ok = StatusStorage.apply_status(:player, 1000, :sc_push_cart, val1: 5, val2: 1)
      on_exit(fn -> StatusStorage.remove_status(:player, 1000, :sc_push_cart) end)

      state =
        state_with_gs(
          [
            job_id: @merchant_id,
            skill_point: 2,
            learned_skills: %{catalog_id(:mc_pushcart) => 5}
          ],
          cart_type: 1
        )

      assert {:ok, reset} = ProgressionHandler.reset_skills(state)
      assert reset.game_state.stats.progression.skill_point == 7
      assert reset.game_state.cart_type == 0
      refute StatusStorage.has_status?(:player, 1000, :sc_push_cart)
    end
  end

  describe "reset_skills/1 riding dismount" do
    test "force-dismounts a mounted Peco-Peco (KN_RIDING is never exempt from the refund)" do
      riding_bit = Option.id(:riding)
      kn_riding = catalog_id(:kn_riding)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_riding, val1: 2)

      state =
        state_with_gs(
          [job_id: @swordman_id, learned_skills: %{kn_riding => 1}],
          option: riding_bit
        )

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)

      refute MountHandler.riding?(new_state)
      assert new_state.game_state.option == 0
      refute StatusStorage.has_status?(:player, 1000, :sc_riding)
    end

    test "is a no-op when the player is not mounted" do
      kn_riding = catalog_id(:kn_riding)
      state = state_with(job_id: @swordman_id, learned_skills: %{kn_riding => 1})

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)

      refute MountHandler.riding?(new_state)
      refute StatusStorage.has_status?(:player, 1000, :sc_riding)
    end
  end

  describe "reset_skills/1 falcon dismissal" do
    test "force-dismisses the Falcon when the refund drops HT_FALCON" do
      falcon_bit = Option.id(:falcon)
      ht_falcon = catalog_id(:ht_falcon)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_falcon)

      state =
        state_with_gs(
          [job_id: @swordman_id, learned_skills: %{ht_falcon => 1}],
          option: falcon_bit
        )

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)

      refute FalconHandler.falcon?(new_state)
      assert new_state.game_state.option == 0
      refute StatusStorage.has_status?(:player, 1000, :sc_falcon)
    end

    test "is a no-op when no Falcon is equipped" do
      ht_falcon = catalog_id(:ht_falcon)
      state = state_with(job_id: @swordman_id, learned_skills: %{ht_falcon => 1})

      assert {:ok, new_state} = ProgressionHandler.reset_skills(state)

      refute FalconHandler.falcon?(new_state)
      assert new_state.game_state.option == 0
      refute StatusStorage.has_status?(:player, 1000, :sc_falcon)
    end
  end

  describe "apply_job_change/2 falcon dismissal" do
    test "force-dismisses the Falcon when the new job's tree drops HT_FALCON" do
      falcon_bit = Option.id(:falcon)
      riding_bit = Option.id(:riding)
      ht_falcon = catalog_id(:ht_falcon)

      :ok = StatusStorage.apply_status(:player, 1000, :sc_falcon)

      state =
        state_with_gs(
          [job_id: @swordman_id, learned_skills: %{ht_falcon => 1}],
          option: riding_bit ||| falcon_bit
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@merchant_id, state)

      refute FalconHandler.falcon?(new_state)
      assert new_state.game_state.option == riding_bit
      refute StatusStorage.has_status?(:player, 1000, :sc_falcon)
    end
  end

  describe "apply_job_change/2 4th-job gating" do
    @describetag game_mode: :renewal

    test "rejects a wrong-parent char with requirements_not_met, mutating nothing" do
      reject(&CharacterPersistence.update_character/3)
      reject(&Broadcast.to_player/2)
      reject(&EquipmentHandler.recheck_requirements/2)

      state = state_with(job_id: @swordman_id, base_level: 200, job_level: 70)

      assert {:error, :requirements_not_met} =
               ProgressionHandler.apply_job_change(@dragon_knight_id, state)

      refute_received {:send, :bulk, {:skill_list, _}}
    end

    test "rejects when base level is below 200" do
      state = state_with(job_id: @rune_knight_id, base_level: 199, job_level: 70)

      assert {:error, :requirements_not_met} =
               ProgressionHandler.apply_job_change(@dragon_knight_id, state)
    end

    test "rejects when job level is below the parent's max job level" do
      state = state_with(job_id: @rune_knight_id, base_level: 200, job_level: 69)

      assert {:error, :requirements_not_met} =
               ProgressionHandler.apply_job_change(@dragon_knight_id, state)
    end

    test "checks an eligible fourth-job target before applying it" do
      state = state_with(job_id: @rune_knight_id, base_level: 200, job_level: 70)

      expect(EquipmentHandler, :recheck_requirements, fn context, checked_state ->
        assert context == %{job_id: @dragon_knight_id, base_level: 200, sex: "M"}
        assert checked_state.game_state.stats.progression.job_id == @rune_knight_id
        {:ok, checked_state}
      end)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@dragon_knight_id, state)
      assert new_state.game_state.stats.progression.job_id == @dragon_knight_id
    end
  end

  describe "apply_job_change/2 trait-point grant and zeroing" do
    @describetag game_mode: :renewal

    test "entering a trait job from a non-trait job grants +7 trait points" do
      state = state_with(job_id: @rune_knight_id, base_level: 200, job_level: 70, trait_point: 0)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@dragon_knight_id, state)
      assert new_state.game_state.stats.progression.trait_point == 7
    end

    test "changing into an alt-variant trait id is rejected and grants nothing" do
      reject(&CharacterPersistence.update_character/3)

      state = state_with(job_id: @novice_id, base_level: 200, job_level: 50, trait_point: 0)

      assert {:error, :requirements_not_met} =
               ProgressionHandler.apply_job_change(@dragon_knight2_id, state)
    end

    test "on a successful 4th-job change, ap == max_ap and max_ap > 0" do
      state = state_with(job_id: @rune_knight_id, base_level: 200, job_level: 70)

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@dragon_knight_id, state)
      max_ap = new_state.game_state.stats.derived_stats.max_ap

      assert max_ap > 0
      assert new_state.game_state.stats.current_state.ap == max_ap
    end

    test "leaving a trait job for a non-trait job zeroes the six trait stats and trait_point" do
      test_pid = self()

      stub(CharacterPersistence, :update_character, fn 1000, attrs, async: false ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      base = PlayerState.new(character())

      progression =
        struct(base.stats.progression,
          job_id: @dragon_knight_id,
          base_level: 200,
          trait_point: 20
        )

      base_stats =
        struct(base.stats.base_stats, pow: 15, sta: 12, wis: 8, spl: 6, con: 4, crt: 3)

      stats = %{base.stats | progression: progression, base_stats: base_stats}
      state = %SessionState{connection_pid: self(), game_state: %{base | stats: stats}}

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      result = new_state.game_state.stats

      assert result.progression.trait_point == 0
      assert result.base_stats.pow == 0
      assert result.base_stats.sta == 0
      assert result.base_stats.wis == 0
      assert result.base_stats.spl == 0
      assert result.base_stats.con == 0
      assert result.base_stats.crt == 0

      assert_received {:persisted,
                       %{
                         trait_point: 0,
                         pow: 0,
                         sta: 0,
                         wis: 0,
                         spl: 0,
                         con: 0,
                         crt: 0
                       }}
    end
  end

  describe "reset_stats/1" do
    @tag game_mode: :renewal
    test "on a level-210 dragon_knight resets classic to 1, trait to 0, restores pools with +52 and +7" do
      state = state_with(job_id: @dragon_knight_id, base_level: 210)

      assert {:ok, new_state} = ProgressionHandler.reset_stats(state)
      stats = new_state.game_state.stats

      assert stats.base_stats.str == 1
      assert stats.base_stats.agi == 1
      assert stats.base_stats.vit == 1
      assert stats.base_stats.int == 1
      assert stats.base_stats.dex == 1
      assert stats.base_stats.luk == 1

      assert stats.base_stats.pow == 0
      assert stats.base_stats.sta == 0
      assert stats.base_stats.wis == 0
      assert stats.base_stats.spl == 0
      assert stats.base_stats.con == 0
      assert stats.base_stats.crt == 0

      assert stats.progression.status_point == StatPoint.points_at(210) + 52
      assert stats.progression.trait_point == StatPoint.trait_points_at(210) + 7
    end

    test "on a non-trait job restores classic points and no +7 trait bonus" do
      state = state_with(job_id: @swordman_id, base_level: 90)

      assert {:ok, new_state} = ProgressionHandler.reset_stats(state)
      stats = new_state.game_state.stats

      assert stats.base_stats.str == 1
      assert stats.progression.status_point == StatPoint.points_at(90)
      assert stats.progression.trait_point == StatPoint.trait_points_at(90)
    end

    test "persists all twelve stat columns and both pools" do
      test_pid = self()

      stub(CharacterPersistence, :update_character, fn 1000, attrs, async: true ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      state = state_with(job_id: @swordman_id, base_level: 90)

      ProgressionHandler.reset_stats(state)

      assert_received {:persisted,
                       %{
                         str: 1,
                         agi: 1,
                         vit: 1,
                         int: 1,
                         dex: 1,
                         luk: 1,
                         pow: 0,
                         sta: 0,
                         wis: 0,
                         spl: 0,
                         con: 0,
                         crt: 0,
                         status_point: _,
                         trait_point: _
                       }}
    end

    test "syncs the recalculated classic stats to the client" do
      state = state_with(job_id: @swordman_id, base_level: 90)

      ProgressionHandler.reset_stats(state)

      str = StatusParams.str()
      assert_received {:send, _channel, {:param_change, %ParamChange{var_id: ^str, value: 1}}}
    end
  end

  describe "reset_stats/1 transcendent bonus" do
    test "a transcendent job gets the table points plus 52" do
      state = state_with(job_id: @novice_high_id, base_level: 60)

      assert {:ok, new_state} = ProgressionHandler.reset_stats(state)
      assert new_state.game_state.stats.progression.status_point == StatPoint.points_at(60) + 52
    end

    test "a normal job gets the table points only" do
      state = state_with(job_id: @novice_id, base_level: 60)

      assert {:ok, new_state} = ProgressionHandler.reset_stats(state)
      assert new_state.game_state.stats.progression.status_point == StatPoint.points_at(60)
    end
  end

  describe "reset_level/2" do
    test "type 1 performs a rebirth reset and grants Novice High utility skills" do
      bash = catalog_id(:sm_bash)
      first_aid = catalog_id(:nv_firstaid)
      trick_dead = catalog_id(:nv_trickdead)

      state =
        state_with(
          job_id: @novice_high_id,
          base_level: 99,
          job_level: 50,
          base_exp: 12_345,
          job_exp: 678,
          learned_skills: %{bash => 4},
          skill_point: 3,
          status_point: 7,
          trait_point: 9
        )

      stats =
        %{
          state.game_state.stats
          | base_stats:
              struct(state.game_state.stats.base_stats,
                str: 40,
                agi: 30,
                vit: 20,
                int: 10,
                dex: 9,
                luk: 8,
                pow: 7,
                sta: 6,
                wis: 5,
                spl: 4,
                con: 3,
                crt: 2
              )
        }

      state = %{state | game_state: %{state.game_state | stats: stats}}

      assert {:ok, new_state} = ProgressionHandler.reset_level(1, state)
      result = new_state.game_state.stats
      progression = result.progression

      assert progression.base_level == 1
      assert progression.job_level == 1
      assert progression.base_exp == 0
      assert progression.job_exp == 0
      assert progression.skill_point == 0
      assert progression.status_point == 100
      assert progression.trait_point == 0
      assert progression.learned_skills == %{first_aid => 1, trick_dead => 1}

      for stat <- [:str, :agi, :vit, :int, :dex, :luk],
          do: assert(Map.fetch!(result.base_stats, stat) == 1)

      for stat <- [:pow, :sta, :wis, :spl, :con, :crt],
          do: assert(Map.fetch!(result.base_stats, stat) == 0)
    end

    test "type 2 resets levels and skills while preserving allocated stats" do
      bash = catalog_id(:sm_bash)

      state =
        state_with(
          job_id: @swordman_id,
          base_level: 80,
          job_level: 40,
          base_exp: 123,
          job_exp: 456,
          learned_skills: %{bash => 4},
          skill_point: 2
        )

      assert {:ok, new_state} = ProgressionHandler.reset_level(2, state)
      result = new_state.game_state.stats

      assert result.progression.base_level == 1
      assert result.progression.job_level == 1
      assert result.progression.base_exp == 0
      assert result.progression.job_exp == 0
      assert result.progression.skill_point == 0
      assert result.progression.learned_skills == %{}
      assert result.base_stats.str == state.game_state.stats.base_stats.str
    end

    test "type 3 resets only base level and base experience" do
      bash = catalog_id(:sm_bash)

      state =
        state_with(
          job_id: @swordman_id,
          base_level: 80,
          job_level: 40,
          base_exp: 123,
          job_exp: 456,
          learned_skills: %{bash => 4},
          skill_point: 2
        )

      assert {:ok, new_state} = ProgressionHandler.reset_level(3, state)
      progression = new_state.game_state.stats.progression

      assert progression.base_level == 1
      assert progression.base_exp == 0
      assert progression.job_level == 40
      assert progression.job_exp == 456
      assert progression.skill_point == 2
      assert progression.learned_skills == %{bash => 4}
    end

    test "type 4 resets job level and refunds learned skills" do
      bash = catalog_id(:sm_bash)

      state =
        state_with(
          job_id: @swordman_id,
          base_level: 80,
          job_level: 40,
          base_exp: 123,
          job_exp: 456,
          learned_skills: %{bash => 4},
          skill_point: 2
        )

      assert {:ok, new_state} = ProgressionHandler.reset_level(4, state)
      progression = new_state.game_state.stats.progression

      assert progression.base_level == 80
      assert progression.base_exp == 123
      assert progression.job_level == 1
      assert progression.job_exp == 0
      assert progression.skill_point == 6
      assert progression.learned_skills == %{}
    end

    for {type, target_level} <- [{1, 1}, {2, 1}, {3, 1}, {4, 80}] do
      test "type #{type} checks target base level #{target_level} before reset side effects" do
        type = unquote(type)
        target_level = unquote(target_level)
        state = state_with(job_id: @swordman_id, base_level: 80)

        expect(EquipmentHandler, :recheck_requirements, fn context, checked_state ->
          assert context == %{job_id: @swordman_id, base_level: target_level, sex: "M"}
          assert checked_state.game_state.stats.progression.base_level == 80
          {:error, :cleanup_failed}
        end)

        reject(&CharacterPersistence.update_character/3)
        assert {:error, :cleanup_failed} = ProgressionHandler.reset_level(type, state)
        refute_received {:send, _channel, _packet}
      end
    end

    test "only unmounts the cart for types that reset skills" do
      skills = %{catalog_id(:mc_pushcart) => 5}
      state = state_with_gs([job_id: @merchant_id, learned_skills: skills], cart_type: 1)

      for type <- [1, 2, 4] do
        assert {:ok, reset} = ProgressionHandler.reset_level(type, state)
        assert reset.game_state.cart_type == 0
      end

      assert {:ok, base_only} = ProgressionHandler.reset_level(3, state)
      assert base_only.game_state.cart_type == 1

      reject(&EquipmentHandler.recheck_requirements/2)
      assert {:error, :invalid_reset_type} = ProgressionHandler.reset_level(0, state)
    end
  end

  describe "handle_change_job/2" do
    test "returns {:noreply, new_state} on a valid job id" do
      assert {:noreply, new_state} = ProgressionHandler.handle_change_job(@knight_id, state())

      assert new_state.game_state.stats.progression.job_id == @knight_id
    end

    test "returns {:noreply, state} unchanged on an unknown job id" do
      original = state()

      assert {:noreply, ^original} =
               ProgressionHandler.handle_change_job(@unknown_job_id, original)
    end
  end

  describe "job change stat resets" do
    @describetag game_mode: :renewal

    test "a base level above the new cap drops to it through a stat reset" do
      state =
        state_with(
          job_id: @dragon_knight_id,
          base_level: 210,
          base_exp: 500,
          status_point: 1_000,
          trait_point: 30
        )

      assert {:ok, new_state} = ProgressionHandler.apply_job_change(@swordman_id, state)
      progression = new_state.game_state.stats.progression

      assert {progression.base_level, progression.base_exp} == {99, 0}
      assert progression.status_point == StatPoint.points_at(99)
      assert progression.trait_point == 0
      assert new_state.game_state.stats.base_stats.str == 1
    end

    test "leaving a trait job empties 7 or more trait points, or resets the stats" do
      kept = ProgressionHandler.apply_job_change(rune_knight_t(), trait_holder(20))
      assert {:ok, %{game_state: %{stats: kept}}} = kept
      assert kept.progression.trait_point == 0
      assert kept.progression.status_point == 1_000
      assert %{str: 10, pow: 15} = kept.base_stats

      reset = ProgressionHandler.apply_job_change(rune_knight_t(), trait_holder(5))
      assert {:ok, %{game_state: %{stats: reset}}} = reset
      assert reset.progression.trait_point == StatPoint.trait_points_at(200)
      assert reset.progression.status_point == StatPoint.points_at(200) + 52
      assert %{str: 1, pow: 0} = reset.base_stats
    end
  end

  describe "TaeKwon Mission" do
    setup do
      test_pid = self()

      stub(CharacterPersistence, :update_character, fn 1000, attrs, _opts ->
        send(test_pid, {:persisted, attrs})
        {:ok, %{}}
      end)

      %{mission: %TaekwonMission{mob_id: 1002, count: 4}}
    end

    test "a job change ends it only through a stat reset", %{mission: mission} do
      reset =
        state_with_gs([job_id: @swordman_high_id, status_point: 10], taekwon_mission: mission)

      assert {:ok, reset} = ProgressionHandler.apply_job_change(@swordman_id, reset)
      assert reset.game_state.taekwon_mission == %TaekwonMission{}
      assert_received {:persisted, %{class: @swordman_id, taekwon_mission_mob_id: 0}}

      kept =
        state_with_gs([job_id: @swordman_high_id, status_point: 60], taekwon_mission: mission)

      assert {:ok, kept} = ProgressionHandler.apply_job_change(@swordman_id, kept)
      assert kept.game_state.taekwon_mission == mission
      assert_received {:persisted, %{class: @swordman_id} = attrs}
      refute Map.has_key?(attrs, :taekwon_mission_mob_id)
    end

    test "a stat reset ends it and a skill reset keeps it", %{mission: mission} do
      state = state_with_gs([job_id: @swordman_id, base_level: 50], taekwon_mission: mission)

      assert {:ok, skills} = ProgressionHandler.reset_skills(state)
      assert skills.game_state.taekwon_mission == mission
      assert_received {:persisted, attrs}
      refute Map.has_key?(attrs, :taekwon_mission_mob_id)

      assert {:ok, stats} = ProgressionHandler.reset_stats(state)
      assert stats.game_state.taekwon_mission == %TaekwonMission{}
      assert_received {:persisted, %{taekwon_mission_mob_id: 0} = attrs}
      refute Map.has_key?(attrs, :taekwon_mission_count)

      empty = state_with_gs([job_id: @swordman_id], taekwon_mission: %TaekwonMission{count: 4})
      assert {:ok, still} = ProgressionHandler.reset_stats(empty)
      assert still.game_state.taekwon_mission == %TaekwonMission{count: 4}
      assert_received {:persisted, attrs}
      refute Map.has_key?(attrs, :taekwon_mission_mob_id)
    end
  end

  describe "soul link" do
    test "a job change ends it, after the equipment is rechecked with it held" do
      :ok = StatusStorage.apply_status(:player, 1000, :sc_spirit, val1: 5, val2: 452)
      on_exit(fn -> StatusStorage.remove_status(:player, 1000, :sc_spirit) end)

      expect(EquipmentHandler, :recheck_requirements, fn _context, state ->
        assert StatusStorage.has_status?(:player, 1000, :sc_spirit)
        {:ok, state}
      end)

      state = state_with(job_id: @knight_id)
      assert {:ok, _changed} = ProgressionHandler.apply_job_change(@swordman_id, state)
      refute StatusStorage.has_status?(:player, 1000, :sc_spirit)
    end

    test "a job change ends one started before the new job was published" do
      on_exit(fn -> StatusStorage.remove_status(:player, 1000, :sc_spirit) end)

      stub(CharacterPersistence, :update_character, fn _id, _fields, _opts ->
        :ok = StatusStorage.apply_status(:player, 1000, :sc_spirit, val1: 5, val2: 452)
        {:ok, %Aesir.Commons.Models.Character{}}
      end)

      state = state_with(job_id: @knight_id)
      assert {:ok, _changed} = ProgressionHandler.apply_job_change(@swordman_id, state)
      refute StatusStorage.has_status?(:player, 1000, :sc_spirit)
    end
  end

  defp rune_knight_t do
    {:ok, id} = AvailableJobs.job_name_to_id(:rune_knight_t)
    id
  end

  defp trait_holder(trait_point) do
    %{game_state: game_state} =
      state =
      state_with(
        job_id: @dragon_knight_id,
        base_level: 200,
        status_point: 1_000,
        trait_point: trait_point
      )

    base_stats = %{game_state.stats.base_stats | pow: 15}
    put_in(state.game_state.stats.base_stats, base_stats)
  end
end
