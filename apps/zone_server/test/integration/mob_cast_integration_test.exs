defmodule Aesir.ZoneServer.Integration.MobCastIntegrationTest do
  @moduledoc """
  End-to-end coverage that imported and explicitly controlled mob-cast rows resolve into
  real effects through the converged dispatch path: `MobSkill.Executor` ->
  `Skill.Catalog` -> the same `Skill.Active` modules a player cast runs.

  Every scenario drives a row against a real `Executor.execute/2` call,
  a real `PlayerSession`/`MobSession`, and asserts the observable outcome
  (damage packets, HP, status storage, spatial position) rather than
  stubbing the mechanic under test - a catalog or convergence regression that
  silently degrades a row back to a stub, or reintroduces archetype-era
  behavior, fails here.
  """

  use Aesir.ZoneServer.IntegrationCase

  @moduletag :capture_log

  alias Aesir.Commons.GameMode
  alias Aesir.Commons.StatusParams
  alias Aesir.Net.ParamChange
  alias Aesir.Net.SkillDamage
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Combat.MagicDamageCalculator
  alias Aesir.ZoneServer.Mmo.MobSkill.Db
  alias Aesir.ZoneServer.Mmo.MobSkill.Executor
  alias Aesir.ZoneServer.Mmo.Skill.Castability
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skills.Hunter.Trap
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Mob.Stats
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @map "prontera"

  # Shared Wounded Morocc supplies level 10 Fire Bolt; Moonlight Flower's
  # level 5 Dispel is certain, and Beelzebub supplies level 5 Land Protector.
  @mob_id 1_917
  @dispel_mob_id 1_150
  @land_protector_mob_id 1_874

  # Tengu: carries `NPC_STUNATTACK` rows, weapon-class hit + status rider.
  @stun_mob_id 1_405

  # Baphomet carries a self-targeted Earthquake row in both corpora.
  @earthquake_mob_id 1_039

  # Wind Ghost carries a level 5 Shockwave row targeting around2.
  @shockwave_mob_id 1_450

  # Evil Nymph: carries an `AL_HEAL` row targeting `friend`.
  @heal_mob_id 1_416

  # Doppelganger's level 1 summon row names one Nightmare slave.
  @summon_mob_id 1_046
  @summon_slave_id 1_427

  # Wind Ghost: carries `WZ_JUPITEL` rows, which are castable by mobs.
  @jupitel_mob_id 1_450

  # Dark Lord and Baphomet carry levels above the player definitions' maxima.
  @meteor_mob_id 1_272
  @vermilion_mob_id 1_039

  # Marionette carries level 5 Freezing Trap around-self rows.
  @freezing_trap_mob_id 1_459

  # These mobs carry the status rows exercised by the caster-generic sweep.
  @provoke_mob_id 1_057
  @endure_mob_id 1_060
  @sight_mob_id 1_129
  @hiding_mob_id 1_056
  @auto_counter_mob_id 2_017
  @lex_mob_id 1_637
  @frost_nova_mob_id 1_639

  setup :set_mimic_private
  setup :verify_on_exit!

  @tag game_mode: :renewal, integration_pre_re: false
  test "newer hosts retain their imported utility, ground and Bard rows" do
    for {mob_id, skill, opts} <- [
          {3_235, "SA_DISPELL", [level: 5]},
          {3_235, "SA_LANDPROTECTOR", [level: 5]},
          {3_235, "MG_FIREBOLT", [level: 10]},
          {2_475, "NPC_EARTHQUAKE", []},
          {2_952, "HT_SHOCKWAVE", [level: 5]},
          {2_110, "WZ_METEOR", [level: 11]},
          {2_100, "WZ_VERMILION", [level: 21]},
          {2_431, "HT_FREEZINGTRAP", [level: 5]},
          {2_226, "BA_MUSICALSTRIKE", [level: 5]},
          {2_437, "BA_FROSTJOKER", [level: 3, target: :self]}
        ] do
      row!(mob_id, skill, opts)
    end

    assert %{condition: %{val1: 2_143}} = row!(2_142, "NPC_SUMMONSLAVE")
  end

  defp row!(mob_id, skill_name, opts \\ []) do
    level = Keyword.get(opts, :level)
    target = Keyword.get(opts, :target)

    row =
      Enum.find(Db.rows_for(mob_id), fn row ->
        row.skill == skill_name and
          (is_nil(level) or row.level == level) and
          (is_nil(target) or row.target == target)
      end)

    assert row != nil,
           "mob #{mob_id} must still ship a #{skill_name} row (this test's fixture)"

    row
  end

  defp await_map_coordinator(map_name) do
    if eventually(fn -> Registry.lookup(Aesir.ZoneServer.MapRegistry, map_name) != [] end, 1_000),
      do: :ok,
      else: {:error, :map_coordinator_not_ready}
  end

  defp caster_targeting(char_id, mob_id \\ @mob_id) do
    mob = spawn_test_mob(@map, {150, 150}, mob_id: mob_id)
    %{get_mob_state(mob.pid) | target_ref: {:player, char_id}}
  end

  defp complete_mob_cast(mob, row, target_id) do
    :sys.replace_state(mob.pid, fn state ->
      state
      |> MobState.set_target(target_id)
      |> MobState.set_casting(%{row: row, complete_at: 0, timer_ref: nil})
    end)

    send(mob.pid, {:casting, :complete})
  end

  describe "caster-generic status rows" do
    test "a mob casts Provoke against a player" do
      # vit/luk 0: Provoke's one-shot resistance roll happens in the mob
      # session process, so zeroed resist stats (100% infliction short-circuits
      # the roll) are the only way to keep it deterministic.
      player =
        start_player_session(
          id: 9_821,
          name: "Provoked",
          position: {151, 150},
          map_name: @map,
          vit: 0,
          luk: 0
        )

      char_id = player.character.id
      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @provoke_mob_id)
      row = row!(@provoke_mob_id, "SM_PROVOKE", level: 10, target: :target)

      complete_mob_cast(mob, row, char_id)

      assert_eventually(fn -> StatusStorage.has_status?(:player, char_id, :sc_provoke) end, 2_000)
    end

    test "mobs self-cast Endure, Sight, Hiding, and Auto Counter while targeting a player" do
      player =
        start_player_session(id: 9_822, name: "Targeted", position: {151, 150}, map_name: @map)

      char_id = player.character.id

      for {mob_id, skill, status} <- [
            {@endure_mob_id, "SM_ENDURE", :sc_endure},
            {@sight_mob_id, "MG_SIGHT", :sc_sight},
            {@hiding_mob_id, "TF_HIDING", :sc_hiding},
            {@auto_counter_mob_id, "KN_AUTOCOUNTER", :sc_auto_counter}
          ] do
        # Keep the Hiding caster outside the other mob's active Sight radius.
        position = if status == :sc_hiding, do: {154, 150}, else: {150, 150}
        mob = spawn_test_mob(@map, position, mob_id: mob_id)
        row = row!(mob_id, skill, target: :self)
        caster_id = get_mob_state(mob.pid).instance_id
        on_exit(fn -> StatusStorage.clear_unit_statuses(:mob, caster_id) end)

        complete_mob_cast(mob, row, char_id)

        assert_eventually(fn -> StatusStorage.has_status?(:mob, caster_id, status) end, 1_000)
      end
    end

    test "a mob casts Lex Aeterna and delayed Lex Divina against a player" do
      # This exercises cast delivery, not the infliction roll.
      stub(Resistance, :roll_rate, fn _rate -> true end)

      player =
        start_player_session(
          id: 9_823,
          name: "Lexed",
          position: {151, 150},
          map_name: @map,
          vit: 0,
          luk: 0
        )

      char_id = player.character.id
      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      for {skill, status, timeout} <- [
            {"PR_LEXAETERNA", :sc_aeterna, 1_000},
            {"PR_LEXDIVINA", :sc_silence, 2_000}
          ] do
        mob = spawn_test_mob(@map, {150, 150}, mob_id: @lex_mob_id)
        row = row!(@lex_mob_id, skill, target: :target)
        allow(Resistance, self(), mob.pid)

        complete_mob_cast(mob, row, char_id)

        assert_eventually(fn -> StatusStorage.has_status?(:player, char_id, status) end, timeout)
      end
    end

    test "a mob casts Frost Nova and freezes a nearby player" do
      player =
        start_player_session(
          id: 9_824,
          name: "Frosted",
          position: {151, 150},
          map_name: @map,
          vit: 0,
          luk: 0
        )

      char_id = player.character.id
      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @frost_nova_mob_id)
      row = row!(@frost_nova_mob_id, "WZ_FROSTNOVA", target: :self)

      stub(Resistance, :roll_success, fn success_rate -> success_rate > 0 end)
      stub(Resistance, :roll_rate, fn success_rate -> success_rate > 0 end)
      Mimic.allow(Resistance, self(), mob.pid)

      complete_mob_cast(mob, row, char_id)

      assert_eventually(fn -> StatusStorage.has_status?(:player, char_id, :sc_freeze) end, 1_000)
    end
  end

  describe "SA_DISPELL rows" do
    test "a mob dispel strips the player's buffs and debuffs, sparing no_dispel statuses" do
      # Poison and Bleeding are arranged state; pin their infliction rolls.
      player =
        start_player_session(id: 9_801, name: "Dispelled", base_level: 50, vit: 0, luk: 0)

      char_id = player.character.id

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      # Spawning the caster takes long enough under load for a Poison or
      # Bleeding tick to land, and their damage removes SC_HIDING (`on_damage`)
      # before the dispel ever runs. Have the caster ready first, then apply the
      # statuses and dispel back to back.
      caster = caster_targeting(char_id, @dispel_mob_id)

      :ok =
        StatusInterpreter.apply_status(:player, char_id, :sc_blessing,
          val1: 10,
          duration: 1_800_000
        )

      :ok =
        StatusInterpreter.apply_status(:player, char_id, :sc_poison,
          duration: 1_800_000,
          resistance_roll: fn _ -> true end
        )

      :ok =
        StatusInterpreter.apply_status(:player, char_id, :sc_bleeding,
          duration: 1_800_000,
          resistance_roll: fn _ -> true end
        )

      :ok = StatusInterpreter.apply_status(:player, char_id, :sc_hiding, duration: 1_800_000)

      assert :ok = Executor.execute(caster, row!(@dispel_mob_id, "SA_DISPELL", level: 5))

      refute StatusStorage.has_status?(:player, char_id, :sc_blessing)

      # Debuffs go too. rAthena's Dispell (src/map/skills/mage/dispell.cpp:36-72)
      # iterates the whole status_db and ends everything not flagged SCF_NODISPELL:
      # there is no buff/debuff distinction. Poison and Bleeding are NOT flagged
      # NoDispell in db/re/status.yml, so a mob dispel cures them - it is not a
      # bug to "fix" back into a buff-only strip.
      refute StatusStorage.has_status?(:player, char_id, :sc_poison)
      refute StatusStorage.has_status?(:player, char_id, :sc_bleeding)

      # SC_HIDING is NoDispell in db/re/status.yml.
      assert StatusStorage.has_status?(:player, char_id, :sc_hiding)
    end

    test "a mob dispel never consults the PvP gate" do
      player = start_player_session(id: 9_802, name: "PveOnly", base_level: 50)
      char_id = player.character.id

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      :ok =
        StatusInterpreter.apply_status(:player, char_id, :sc_blessing,
          val1: 10,
          duration: 1_800_000
        )

      # Mob -> player is PvE: the attacker is not a player, so the cast has no
      # business in Targeting.validate_enemy's PvP branch and must not reach it.
      # The gate exemption is structural - keep it that way.
      reject(&Targeting.validate_enemy/2)

      assert :ok =
               Executor.execute(
                 caster_targeting(char_id, @dispel_mob_id),
                 row!(@dispel_mob_id, "SA_DISPELL", level: 5)
               )

      refute StatusStorage.has_status?(:player, char_id, :sc_blessing)
    end
  end

  describe "wizard ground rows above player max level" do
    test "Meteor Storm and Lord of Vermilion cast without raising and preserve row level" do
      target = spawn_test_mob(@map, {162, 174}, mob_id: @stun_mob_id)

      for {mob_id, skill_name, skill_atom, level} <- [
            {@meteor_mob_id, "WZ_METEOR", :wz_meteor, 11},
            {@vermilion_mob_id, "WZ_VERMILION", :wz_vermilion, 21}
          ] do
        mob = spawn_test_mob(@map, {161, 174}, mob_id: mob_id)
        caster = %{get_mob_state(mob.pid) | target_ref: {:mob, target.unit_id}}

        assert :ok = Executor.execute(caster, row!(mob_id, skill_name, level: level))

        assert %Group{level: ^level} =
                 group =
                 Enum.find(
                   Storage.all(),
                   &(&1.skill_name == skill_atom and &1.caster_id == caster.instance_id)
                 )

        on_exit(fn -> Storage.delete(group.group_id) end)
      end
    end
  end

  describe "HT_SHOCKWAVE rows" do
    test "a mob shockwave trap drains player SP without HP damage" do
      player =
        start_player_session(
          id: 9_807,
          name: "Shockwaved",
          map_name: @map,
          position: {150, 150},
          hp: 1_000,
          max_hp: 1_000,
          sp: 1_000,
          max_sp: 1_000
        )

      char_id = player.character.id
      before = get_player_state(player.pid)
      hp = before.stats.current_state.hp
      sp = before.stats.current_state.sp
      max_sp = before.stats.derived_stats.max_sp
      expected_sp = sp - div(max_sp * 80, 100)
      sp_param = StatusParams.sp()

      flush_packets()
      stub(Cell, :random_traversable_near, fn _map, center, _range, _accept? -> center end)

      assert :ok =
               Executor.execute(
                 caster_targeting(char_id, @shockwave_mob_id),
                 row!(@shockwave_mob_id, "HT_SHOCKWAVE", level: 5)
               )

      assert %Group{skill_name: :ht_shockwave} =
               group = Enum.find(Storage.all(), &(&1.skill_name == :ht_shockwave))

      on_exit(fn -> Storage.delete(group.group_id) end)

      assert_receive {:packet_sent, %ParamChange{var_id: ^sp_param, value: ^expected_sp}, _},
                     1_000

      state = get_player_state(player.pid)
      assert state.stats.current_state.sp == expected_sp
      assert state.stats.current_state.hp == hp
    end
  end

  describe "SA_LANDPROTECTOR rows" do
    test "a mob land protector row places a real LP field cast by the mob" do
      player = start_player_session(id: 9_803, name: "Protected", base_level: 50)
      char_id = player.character.id

      assert :ok =
               Executor.execute(
                 caster_targeting(char_id, @land_protector_mob_id),
                 row!(@land_protector_mob_id, "SA_LANDPROTECTOR", level: 5)
               )

      assert %Group{} = group = Enum.find(Storage.all(), &(&1.skill_name == :sa_landprotector))
      assert group.caster_type == :mob
      assert group.level == 5
      assert Group.land_protector?(group)
      assert group.cells != []

      on_exit(fn -> Storage.delete(group.group_id) end)
    end
  end

  describe "MG_FIREBOLT formula parity + MDEF" do
    test "mob-cast magic damage matches the player formula and drops against higher MDEF" do
      player =
        start_player_session(
          id: 9_810,
          name: "Bolted",
          class: 7,
          base_level: 99,
          vit: 99,
          hp: 20_000,
          max_hp: 20_000
        )

      char_id = player.character.id

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      caster = caster_targeting(char_id)
      caster = put_in(caster.mob_data.matk, 500)
      caster = put_in(caster.mob_data.stats.int, 100)

      # The caster's combat view reads its published snapshot, so the mutated
      # form values must be calculated into it before either is used.
      caster_base = Stats.prepare_base(caster, [])
      caster = %{caster | base: caster_base, calculated: caster_base}

      row = row!(@mob_id, "MG_FIREBOLT", level: 10)

      attacker = MobState.to_combatant(caster)
      target = PlayerState.to_combatant(get_player_state(player.pid))
      {lowest, highest} = bolt_band(attacker, target, row)

      flush_packets()
      assert :ok = Executor.execute(caster, row)

      assert_packet_sent_with(SkillDamage, fn packet ->
        assert packet.skill_id == row.skill_id
        assert packet.target_id == char_id
        assert packet.damage in lowest..highest
      end)

      assert :ok =
               StatusInterpreter.apply_status(:player, char_id, :sc_endure,
                 val1: 80,
                 duration: 1_800_000
               )

      stats = PlayerSession.recalculate_stats(player.pid)
      assert stats.combat_stats.mdef == 80

      endured = PlayerState.to_combatant(get_player_state(player.pid))
      {endured_lowest, endured_highest} = bolt_band(attacker, endured, row)
      assert endured_highest < highest

      flush_packets()
      assert :ok = Executor.execute(caster, row)

      assert_packet_sent_with(SkillDamage, fn packet ->
        assert packet.damage in endured_lowest..endured_highest
      end)
    end
  end

  # A monster's MATK is a band and a bolt rolls it once for all its hits: the
  # total at the band's minimum and at its maximum.
  defp bolt_band(attacker, target, row) do
    %{matk_min: matk_min, matk_max: matk_max} = attacker.combat_stats

    [matk_min, matk_max]
    |> Enum.map(fn matk ->
      stats = %{attacker.combat_stats | matk_min: matk, matk_max: matk}

      {:ok, %{damage: per_hit}} =
        MagicDamageCalculator.calculate_magic_damage(%{attacker | combat_stats: stats}, target,
          element: :fire,
          skill_ratio: 100,
          skill_id: row.skill_id
        )

      per_hit * row.level
    end)
    |> List.to_tuple()
  end

  describe "NPC_STUNATTACK on-connect status" do
    test "a forced-high flee target takes no damage and gets no sc_stun" do
      player = start_player_session(id: 9_811, name: "Evasive", base_level: 1, agi: 500, luk: 0)
      char_id = player.character.id

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @stun_mob_id)
      caster = %{get_mob_state(mob.pid) | target_ref: {:player, char_id}}

      flush_packets()
      assert :ok = Executor.execute(caster, row!(@stun_mob_id, "NPC_STUNATTACK"))

      assert %SkillDamage{damage: 0, missed: true} = assert_packet_sent(SkillDamage)
      refute StatusStorage.has_status?(:player, char_id, :sc_stun)
    end

    test "a normal-flee target takes damage and sc_stun applies on connect" do
      stub(Resistance, :roll_success, fn success_rate -> success_rate > 0 end)
      stub(Resistance, :roll_rate, fn success_rate -> success_rate > 0 end)

      player =
        start_player_session(id: 9_812, name: "Rooted", base_level: 1, agi: 1, luk: 0, vit: 0)

      char_id = player.character.id

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, char_id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @stun_mob_id, dex: 300)
      Mimic.allow(Resistance, self(), mob.pid)
      row = row!(@stun_mob_id, "NPC_STUNATTACK")
      test_pid = self()

      flush_packets()

      # The cast runs in the monster's own session, which its survival notice reaches.
      :sys.replace_state(mob.pid, fn caster ->
        send(test_pid, {:cast, Executor.execute(%{caster | target_ref: {:player, char_id}}, row)})
        caster
      end)

      assert_received {:cast, :ok}
      assert_packet_sent(SkillDamage)
      assert eventually(fn -> StatusStorage.has_status?(:player, char_id, :sc_stun) end)
    end
  end

  describe "NPC_EARTHQUAKE ground cast" do
    test "damages a player within its reach but spares a mob within it", %{
      skill_unit_manager: manager
    } do
      caster_mob = spawn_test_mob(@map, {160, 160}, mob_id: @earthquake_mob_id)
      caster = get_mob_state(caster_mob.pid)

      victim =
        start_player_session(id: 9_813, name: "Shaken", position: {161, 160}, map_name: @map)

      bystander_mob =
        spawn_test_mob(@map, {160, 161}, mob_id: @earthquake_mob_id, hp: 500, max_hp: 500)

      assert :ok = Executor.execute(caster, row!(@earthquake_mob_id, "NPC_EARTHQUAKE"))

      assert %Group{} = group = Enum.find(Storage.all(), &(&1.skill_name == :npc_earthquake))
      on_exit(fn -> Storage.delete(group.group_id) end)

      assert :ok = Manager.tick(manager, System.monotonic_time(:millisecond))

      assert get_player_state(victim.pid).stats.current_state.hp < 100
      assert get_mob_state(bystander_mob.pid).hp == 500
    end
  end

  describe "AL_HEAL friend row" do
    @tag integration_pre_re: false
    test "heals a damaged friendly mob through the shared heal path" do
      caster_mob = spawn_test_mob(@map, {180, 180}, mob_id: @heal_mob_id)
      friend_mob = spawn_test_mob(@map, {181, 180}, mob_id: @heal_mob_id, hp: 50, max_hp: 200)

      caster = get_mob_state(caster_mob.pid)
      row = row!(@heal_mob_id, "AL_HEAL", target: :friend)

      assert :ok = Executor.execute(caster, row)

      assert get_mob_state(friend_mob.pid).hp > 50
    end
  end

  describe "NPC_SUMMONSLAVE" do
    test "a mob-cast summon row threads master_id to the spawned slave" do
      # NPC_SUMMONSLAVE resolves through the real, permanently-running
      # "prontera" Map.Coordinator (boot's MapManager starts it
      # asynchronously), so a test running early relative to that boot must
      # wait for its registration instead of racing it.
      assert :ok = await_map_coordinator(@map)

      mob = spawn_test_mob(@map, {190, 190}, mob_id: @summon_mob_id)
      caster = get_mob_state(mob.pid)

      assert {:ok, %{can_summon: true}} =
               Executor.execute(caster, row!(@summon_mob_id, "NPC_SUMMONSLAVE"))

      slave =
        :mob
        |> UnitRegistry.list_units_by_type()
        |> Enum.find_value(fn id ->
          case UnitRegistry.get_unit(:mob, id) do
            {:ok, {_module, %MobState{master_id: master_id} = state, _pid}}
            when master_id == caster.instance_id ->
              state

            _ ->
              nil
          end
        end)

      assert %MobState{} = slave
      assert slave.mob_id == @summon_slave_id
    end
  end

  describe "HT_SKIDTRAP around2 effect" do
    test "Executor mob cast pushes a real PlayerSession on its origin cell west, stopped in renewal" do
      player =
        start_player_session(id: 9_815, name: "Skidded", position: {150, 150}, map_name: @map)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: 1_214)
      row = row!(1_214, "HT_SKIDTRAP", level: 5, target: :around2)
      mob_state = get_mob_state(mob.pid)
      stub(Cell, :random_traversable_near, fn _map, center, _range, _accept? -> center end)

      assert :ok = Executor.execute(mob_state, row)

      assert [%Group{center: {150, 150}, origin: {150, 150}} = group] =
               Storage.get_groups_by_skill_and_caster(:ht_skidtrap, :mob, mob.unit_id)

      assert eventually(fn ->
               %{game_state: %{x: x, y: y}} = PlayerSession.get_state(player.pid)
               {x, y} == {140, 150}
             end)

      assert StatusStorage.has_status?(:player, player.character.id, :sc_stop) ==
               (GameMode.mode() == :renewal)

      assert %Group{visibility: visibility, state: %{trap: %{phase: :used}}} =
               Storage.get(group.group_id)

      assert visibility == Trap.visibility(:ht_skidtrap)
    end
  end

  describe "HT_FREEZINGTRAP ground lifecycle" do
    # Pre-renewal Freeze resistance adds (target level - caster level) * 10, so the
    # hit targets stay below Marionette's level with luk 0 to make the freeze certain.
    test "MobSession places it under its target and the next pass sets off Water splash and Freeze" do
      activator =
        start_player_session(
          id: 9_815,
          name: "Activator",
          class: 7,
          base_level: 1,
          position: {150, 150},
          map_name: @map,
          hp: 2_000,
          max_hp: 2_000,
          vit: 0,
          luk: 0
        )

      connected =
        start_player_session(
          id: 9_816,
          name: "Connected",
          class: 7,
          base_level: 1,
          position: {150, 151},
          map_name: @map,
          hp: 2_000,
          max_hp: 2_000,
          vit: 0,
          luk: 0
        )

      outside =
        start_player_session(
          id: 9_817,
          name: "Outside",
          class: 7,
          base_level: 99,
          position: {152, 150},
          map_name: @map,
          hp: 2_000,
          max_hp: 2_000,
          vit: 0,
          luk: 0
        )

      ids = Enum.map([activator, connected, outside], & &1.character.id)
      on_exit(fn -> Enum.each(ids, &StatusStorage.clear_unit_statuses(:player, &1)) end)

      mob = spawn_test_mob(@map, {155, 150}, mob_id: @freezing_trap_mob_id, dex: 300)
      row = %{row!(@freezing_trap_mob_id, "HT_FREEZINGTRAP", level: 5) | target: :around5}
      stub(Cell, :random_traversable_near, fn _map, center, _range, _accept? -> center end)
      Mimic.allow(Cell, self(), mob.pid)

      :sys.replace_state(mob.pid, fn state ->
        state
        |> MobState.set_target(activator.character.id)
        |> MobState.set_casting(%{row: row, complete_at: 0, timer_ref: nil})
      end)

      send(mob.pid, {:casting, :complete})

      assert eventually(fn ->
               Enum.any?(Storage.all(), &(&1.skill_name == :ht_freezingtrap))
             end)

      group = Enum.find(Storage.all(), &(&1.skill_name == :ht_freezingtrap))
      assert group.center == {150, 150}
      assert group.caster_type == :mob

      assert eventually(fn -> Storage.get(group.group_id) == nil end)
      assert get_player_state(activator.pid).stats.current_state.hp < 2_000
      assert get_player_state(connected.pid).stats.current_state.hp < 2_000
      assert get_player_state(outside.pid).stats.current_state.hp == 2_000

      assert StatusStorage.has_status?(:player, activator.character.id, :sc_freeze)
      assert StatusStorage.has_status?(:player, connected.character.id, :sc_freeze)
      refute StatusStorage.has_status?(:player, outside.character.id, :sc_freeze)
    end
  end

  describe "controlled Bard rows through shared execution" do
    test "BA_MUSICALSTRIKE resolves through Executor as one real damage event" do
      stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)

      victim =
        start_player_session(
          id: 9_818,
          name: "Strummed",
          position: {150, 150},
          map_name: @map,
          hp: 5_000,
          max_hp: 5_000
        )

      caster = caster_targeting(victim.character.id)
      flush_packets()

      assert :ok = Executor.execute(caster, bard_row(316))

      victim_id = victim.character.id
      assert_receive {:packet_sent, %SkillDamage{skill_id: 316, target_id: ^victim_id}, _}, 1_000
      assert get_player_state(victim.pid).stats.current_state.hp < 5_000
    end

    test "BA_FROSTJOKER schedules on a real MobSession and freezes after three seconds" do
      victim =
        start_player_session(
          id: 9_819,
          name: "Frozen",
          position: {151, 150},
          map_name: @map,
          hp: 100_000,
          max_hp: 100_000,
          vit: 0,
          luk: 0
        )

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, victim.character.id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @mob_id)
      row = bard_row(318)

      stub(Resistance, :roll_success, fn _success_rate -> true end)
      stub(Resistance, :roll_rate, fn _success_rate -> true end)
      Mimic.allow(Resistance, self(), mob.pid)

      :sys.replace_state(mob.pid, fn state ->
        MobState.set_casting(state, %{row: row, complete_at: 0, timer_ref: nil})
      end)

      send(mob.pid, {:casting, :complete})

      assert_eventually(fn -> get_mob_state(mob.pid).casting == nil end, 1_000)
      refute StatusStorage.has_status?(:player, victim.character.id, :sc_freeze)

      assert_eventually(
        fn -> StatusStorage.has_status?(:player, victim.character.id, :sc_freeze) end,
        4_000
      )
    end

    test "BA_FROSTJOKER real MobSession timer is cancelled by caster death" do
      victim =
        start_player_session(
          id: 9_820,
          name: "Unfrozen",
          position: {151, 150},
          map_name: @map,
          vit: 0,
          luk: 0
        )

      on_exit(fn -> StatusStorage.clear_unit_statuses(:player, victim.character.id) end)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @mob_id, hp: 1, max_hp: 1)
      row = bard_row(318)

      stub(Resistance, :roll_success, fn _success_rate -> true end)
      stub(Resistance, :roll_rate, fn _success_rate -> true end)
      Mimic.allow(Resistance, self(), mob.pid)

      :sys.replace_state(mob.pid, fn state ->
        MobState.set_casting(state, %{row: row, complete_at: 0, timer_ref: nil})
      end)

      send(mob.pid, {:casting, :complete})

      assert_eventually(fn -> get_mob_state(mob.pid).casting == nil end, 1_000)
      refute StatusStorage.has_status?(:player, victim.character.id, :sc_freeze)

      MobSession.apply_damage(mob.pid, 1)

      assert_eventually(fn -> get_mob_state(mob.pid).deferred_epoch == 1 end, 1_000)

      refute_eventually(
        fn -> StatusStorage.has_status?(:player, victim.character.id, :sc_freeze) end,
        3_200
      )
    end
  end

  defp bard_row(skill_id) do
    {skill, level, target} =
      case skill_id do
        316 -> {"BA_MUSICALSTRIKE", 5, :target}
        318 -> {"BA_FROSTJOKER", 3, :self}
      end

    %{
      skill: skill,
      skill_id: skill_id,
      state: :attack,
      level: level,
      target: target,
      cast_time: 0,
      delay: 5_000,
      rate: 10_000,
      cancelable: true,
      emotion: nil,
      condition: %{type: :always, value: 0, val1: nil, val2: nil, val3: nil, val4: nil, val5: nil}
    }
  end

  describe "WZ_JUPITEL deferred effect" do
    test "a mob-cast row's deferred hit lands via MobSession's deferred handler" do
      assert Castability.check_by_id(84, :mob) == :ok,
             "WZ_JUPITEL (84) must be castable by mobs for this scenario to use the real path"

      victim =
        start_player_session(id: 9_814, name: "Struck", position: {153, 150}, map_name: @map)

      char_id = victim.character.id

      {:ok, orig_position} = SpatialIndex.get_unit_position(:player, char_id)

      mob = spawn_test_mob(@map, {150, 150}, mob_id: @jupitel_mob_id)
      row = row!(@jupitel_mob_id, "WZ_JUPITEL")

      # Drives the row through the real cast/complete/defer cycle on the mob's
      # own process so `Skill.defer/3`'s `Process.send_after(self(), ...)`
      # arms on the mob's pid, exactly like production `{:ai, :tick}` casting -
      # the same MobSession that later receives and dispatches the deferred
      # `{:skill, {:deferred, WzJupitel, _}}` message.
      :sys.replace_state(mob.pid, fn state ->
        state
        |> MobState.set_target(char_id)
        |> MobState.set_casting(%{row: row, complete_at: 0, timer_ref: nil})
      end)

      send(mob.pid, {:casting, :complete})

      assert_eventually(
        fn ->
          match?(
            {:ok, position} when position != orig_position,
            SpatialIndex.get_unit_position(:player, char_id)
          )
        end,
        500
      )

      {:ok, new_position} = SpatialIndex.get_unit_position(:player, char_id)
      assert new_position != orig_position
    end
  end
end
