defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrectionTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.ZoneServer.Factory

  alias Aesir.Commons.Models.Character
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @caster_id 1_000
  @ally_id 2_000

  setup :set_mimic_from_context
  setup :verify_on_exit!

  defp living_mob do
    %MobState{
      instance_id: 2_000,
      mob_id: 1,
      mob_data: Aesir.TestMob.definition(),
      spawn_ref: nil,
      x: 150,
      y: 150,
      map_name: "prontera",
      hp: 100,
      sp: 0,
      spawned_at: 0
    }
    |> Aesir.TestMob.publish(max_hp: 100, max_sp: 0)
  end

  @tag game_mode: :renewal
  test "exposes the exact Renewal definition" do
    assert {:ok, definition} = Catalog.by_id(54)

    assert definition.max_level == 4
    assert definition.target_type == :target_resurrection
    assert definition.damage_type == :no_damage
    assert definition.damage_kind == :magic
    assert definition.element == :holy
    assert definition.range == 9
    assert definition.cast_time == [4_800, 3_200, 1_600, 0]
    assert definition.fixed_cast_time == [1_200, 800, 400, 0]
    assert definition.after_cast_delay == [0, 1_000, 2_000, 3_000]
    assert definition.sp_cost == List.duplicate(60, 4)
    assert definition.item_cost == [%{id: 717, amount: 1}]
  end

  @tag game_mode: :pre_renewal
  test "exposes the classic cast ladder and no fixed cast in pre-renewal" do
    assert {:ok, definition} = Catalog.by_id(54)

    assert definition.cast_time == [6_000, 4_000, 2_000, 0]
    assert definition.fixed_cast_time == []
    assert definition.after_cast_delay == [0, 1_000, 2_000, 3_000]
    assert definition.sp_cost == List.duplicate(60, 4)
    assert definition.item_cost == [%{id: 717, amount: 1}]
  end

  test "levels 1 through 4 revive a player corpse at 10, 30, 50, and 80 percent HP" do
    assert {:ok, definition} = Catalog.by_id(54)
    target_pid = self()
    corpse = corpse(%{})

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, target_pid, corpse, :player} end)

    for {percent, level} <- Enum.with_index([10, 30, 50, 80], 1) do
      expect(PlayerSession, :resurrect, fn ^target_pid, 1_000, ^percent -> :ok end)

      caster = player(@caster_id, "Caster")

      assert {:ok, ^caster} =
               AllResurrection.cast(caster, {:unit, 2_000}, level, definition)
    end
  end

  test "a living non-undead target is refused silently once in range" do
    living = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living, :mob} end)
    stub(MobState, :to_combatant, fn ^living -> %{race: :formless, element: {:neutral, 1}} end)

    assert {:error, :target_restricted} =
             AllResurrection.after_range_check(
               player(@caster_id, "Caster"),
               {:unit, 2_000},
               1,
               %{}
             )
  end

  test "a siege-ground corpse refusal is reported after the requirement is paid" do
    corpse = corpse(%{character_id: 2_000, map_name: "aldeg_cas01"})

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(Rules, :ground?, fn "aldeg_cas01" -> true end)
    reject(&PlayerSession.resurrect/3)

    caster = player(@caster_id, "Caster")

    assert {:failed, ^caster, :invalid_target} =
             AllResurrection.cast(caster, {:unit, 2_000}, 1, AllResurrection.definition())
  end

  test "Resurrection map set: a corpse on a WoE:TE or battleground map is refused" do
    corpse = corpse(%{character_id: 2_000, map_name: "prontera"})

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    reject(&PlayerSession.resurrect/3)
    caster = player(@caster_id, "Caster")

    for flag <- [:gvg_te, :gvg_te_castle, :battleground] do
      stub(MapFlags, :get, fn "prontera", checked -> checked == flag end)

      assert {:failed, ^caster, :invalid_target} =
               AllResurrection.cast(caster, {:unit, 2_000}, 1, AllResurrection.definition())
    end
  end

  test "on a versus map a corpse with negative versus points stays dead, without an effect" do
    corpse = corpse(%{character_id: 2_000, map_name: "prontera", pvp_point: -5})

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), corpse, :player} end)
    stub(MapFlags, :get, fn "prontera", flag -> flag == :pvp end)
    reject(&PlayerSession.resurrect/3)
    reject(&Broadcast.to_in_range/5)
    caster = player(@caster_id, "Caster")

    assert {:ok, ^caster} =
             AllResurrection.cast(caster, {:unit, 2_000}, 1, AllResurrection.definition())
  end

  test "a target revived during the cast ends the use without an effect or a failure" do
    revived = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), revived, :mob} end)
    stub(MobState, :to_combatant, fn ^revived -> %{race: :formless, element: {:neutral, 1}} end)
    reject(&PlayerSession.resurrect/3)

    caster = player(@caster_id, "Caster")

    assert {:ok, ^caster} =
             AllResurrection.cast(caster, {:unit, 2_000}, 1, AllResurrection.definition())
  end

  test "an allied undead target is refused with a failure that spares the gemstone" do
    caster = player(@caster_id, "Caster")
    ally = player(@ally_id, "Ally")

    caster_combatant = PlayerState.to_combatant(caster)
    ally_combatant = %{PlayerState.to_combatant(ally) | element: {:undead, 1}}

    stub(TargetResolver, :resolve, fn @ally_id -> {:ok, self(), ally, :player} end)

    stub(PlayerState, :to_combatant, fn
      ^caster -> caster_combatant
      ^ally -> ally_combatant
    end)

    reject(&Combat.execute_magic_attack/3)

    assert {:failed, ^caster, :invalid_target, :spare_items} =
             AllResurrection.cast(caster, {:unit, @ally_id}, 1, AllResurrection.definition())
  end

  defp player(id, name) do
    PlayerState.new(%Character{
      id: id,
      account_id: id,
      name: name,
      class: 4,
      sex: "M",
      last_map: "prontera",
      last_x: 100,
      last_y: 100,
      base_level: 50,
      hp: 100,
      sp: 100
    })
  end

  @tag game_mode: :renewal
  test "a living undead target follows Resurrection's canonical Holy magic branch" do
    assert {:ok, definition} = Catalog.by_id(54)

    living_undead = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living_undead, :mob} end)

    undead_combatant = %{
      MobState.to_combatant(living_undead)
      | race: :formless,
        element: {:undead, 1},
        status_immune: false
    }

    stub(MobState, :to_combatant, fn ^living_undead -> undead_combatant end)

    stub(MobState, :get_stats, fn ^living_undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 0, int: 0, base_level: 0} end)
    :rand.seed(:exsss, {100, 200, 300})

    expect(Combat, :execute_magic_attack, fn %{character_id: 1_000}, 2_000, opts ->
      assert opts[:skill_id] == 54
      assert opts[:skill_level] == 4
      assert opts[:skill_ratio] == 4
      assert opts[:element] == :holy
      assert opts[:skip_range]
      {:ok, {:mob, 2_000}}
    end)

    caster = player(@caster_id, "Caster")

    assert :ok = AllResurrection.validate(caster, {:unit, 2_000}, 4, definition)
    assert {:ok, ^caster} = AllResurrection.cast(caster, {:unit, 2_000}, 4, definition)
  end

  @tag game_mode: :pre_renewal
  test "a living undead target takes the classic flat holy hit in pre-renewal" do
    assert {:ok, definition} = Catalog.by_id(54)

    living_undead = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living_undead, :mob} end)

    undead_combatant = %{
      MobState.to_combatant(living_undead)
      | race: :formless,
        element: {:undead, 1},
        status_immune: false
    }

    stub(MobState, :to_combatant, fn ^living_undead -> undead_combatant end)

    stub(MobState, :get_stats, fn ^living_undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 0, int: 0, base_level: 0} end)
    :rand.seed(:exsss, {100, 200, 300})

    expect(Combat, :execute_magic_attack, fn %{character_id: 1_000}, 2_000, opts ->
      assert opts[:skill_ratio] == 0
      # 0 base level + 0 INT + 4 * 10, with no MATK contribution.
      assert opts[:bonus_matk] == 40
      assert opts[:element] == :holy
      {:ok, {:mob, 2_000}}
    end)

    caster = player(@caster_id, "Caster")

    assert :ok = AllResurrection.validate(caster, {:unit, 2_000}, 4, definition)
    assert {:ok, ^caster} = AllResurrection.cast(caster, {:unit, 2_000}, 4, definition)
  end

  test "the undead instant-kill score uses the Renewal formula and 70 percent cap" do
    caster = %{luk: 50, int: 80, base_level: 99}
    target = %{hp: 1, max_hp: 1_000}

    assert AllResurrection.instant_kill_score(:renewal, caster, target, 4) == 569

    assert AllResurrection.instant_kill_score(
             :renewal,
             %{luk: 400, int: 400, base_level: 300},
             target,
             4
           ) == 700
  end

  test "the undead instant-kill score uses the classic formula in pre-renewal" do
    caster = %{luk: 50, int: 80, base_level: 99}
    target = %{hp: 1, max_hp: 1_000}

    # 20*4 + 50 + 80 + 99 + 200 - 200*1/1000 = 80 + 229 + 200 - 0 = 509
    assert AllResurrection.instant_kill_score(:pre_renewal, caster, target, 4) == 509

    assert AllResurrection.instant_kill_score(
             :pre_renewal,
             %{luk: 400, int: 400, base_level: 300},
             target,
             4
           ) == 700
  end

  test "rejects a living undead-race target whose defense element is not undead" do
    living = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living, :mob} end)
    stub(MobState, :to_combatant, fn ^living -> %{race: :undead, element: {:ghost, 1}} end)

    assert {:error, :target_restricted} =
             AllResurrection.after_range_check(
               player(@caster_id, "Caster"),
               {:unit, 2_000},
               1,
               %{}
             )
  end

  test "a successful undead roll feeds the target's current HP through existing magic combat" do
    assert {:ok, definition} = Catalog.by_id(54)
    living_undead = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), living_undead, :mob} end)

    undead_combatant = %{
      MobState.to_combatant(living_undead)
      | race: :undead,
        element: {:undead, 1},
        status_immune: false
    }

    stub(MobState, :to_combatant, fn ^living_undead -> undead_combatant end)

    stub(MobState, :get_stats, fn ^living_undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 400, int: 400, base_level: 300} end)
    :rand.seed(:exsss, {1, 2, 3})

    expect(Combat, :execute_magic_attack, fn %{character_id: 1_000}, 2_000, opts ->
      assert opts[:skill_id] == 54
      assert opts[:skill_level] == 1
      assert opts[:skill_ratio] == 0
      assert opts[:bonus_matk] == 100
      assert opts[:element] == :holy
      assert opts[:skip_range]
      refute opts[:ignore_mdef]
      {:ok, {:mob, 2_000}}
    end)

    caster = player(@caster_id, "Caster")
    assert {:ok, ^caster} = AllResurrection.cast(caster, {:unit, 2_000}, 1, definition)
  end

  @tag game_mode: :renewal
  test "a status-immune boss undead always uses the ordinary MATK fallback" do
    assert {:ok, definition} = Catalog.by_id(54)
    boss_undead = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), boss_undead, :mob} end)

    undead_combatant = %{
      MobState.to_combatant(boss_undead)
      | race: :undead,
        element: {:undead, 1},
        class: :boss,
        status_immune: true
    }

    stub(MobState, :to_combatant, fn ^boss_undead -> undead_combatant end)

    stub(MobState, :get_stats, fn ^boss_undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 400, int: 400, base_level: 300} end)
    :rand.seed(:exsss, {1, 2, 3})

    expect(Combat, :execute_magic_attack, fn %{character_id: 1_000}, 2_000, opts ->
      assert opts[:skill_ratio] == 4
      refute opts[:bonus_matk]
      {:ok, {:mob, 2_000}}
    end)

    caster = player(@caster_id, "Caster")
    assert {:ok, ^caster} = AllResurrection.cast(caster, {:unit, 2_000}, 4, definition)
  end

  @tag game_mode: :pre_renewal
  test "a boss undead takes the classic flat fallback in pre-renewal" do
    assert {:ok, definition} = Catalog.by_id(54)
    boss_undead = living_mob()

    stub(TargetResolver, :resolve, fn 2_000 -> {:ok, self(), boss_undead, :mob} end)

    undead_combatant = %{
      MobState.to_combatant(boss_undead)
      | race: :undead,
        element: {:undead, 1},
        class: :boss,
        status_immune: true
    }

    stub(MobState, :to_combatant, fn ^boss_undead -> undead_combatant end)

    stub(MobState, :get_stats, fn ^boss_undead -> %{hp: 100, max_hp: 100} end)
    stub(PlayerState, :get_stats, fn _caster -> %{luk: 400, int: 400, base_level: 300} end)
    :rand.seed(:exsss, {1, 2, 3})

    expect(Combat, :execute_magic_attack, fn %{character_id: 1_000}, 2_000, opts ->
      assert opts[:skill_ratio] == 0
      # 300 base level + 400 INT + 4 * 10 = 740, ignoring the caster's MATK.
      assert opts[:bonus_matk] == 740
      {:ok, {:mob, 2_000}}
    end)

    caster = player(@caster_id, "Caster")
    assert {:ok, ^caster} = AllResurrection.cast(caster, {:unit, 2_000}, 4, definition)
  end

  # A dead player with real stats at 0 HP, so its element can be read.
  defp corpse(attrs) do
    corpse = build(:player_state, Map.put(attrs, :action_state, :dead))
    put_in(corpse.stats.current_state.hp, 0)
  end
end
