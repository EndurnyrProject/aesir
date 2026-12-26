defmodule Aesir.ZoneServer.Mmo.Skill.ComboWindowEndTest do
  @moduledoc """
  An open combo window ends inside every skill attack its owner makes, wherever
  that attack runs: a delayed effect of a skill, a swing a skill replaces, or a
  status or shot that attacks for its owner from another process.
  """
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]
  import Aesir.ZoneServer.Factory

  alias Aesir.TestMob
  alias Aesir.ZoneServer.EtsTable
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.DamageCalculator
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.Skill.Caster.Player, as: PlayerCaster
  alias Aesir.ZoneServer.Mmo.Skill.Origin
  alias Aesir.ZoneServer.Mmo.Skill.Passives
  alias Aesir.ZoneServer.Mmo.Skill.TaekwonCombo
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skills.Archer.AcShower
  alias Aesir.ZoneServer.Mmo.Skills.Monk.Combo
  alias Aesir.ZoneServer.Mmo.Skills.Wizard.WzWaterball
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Ruwach
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Sightblaster
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Splasher
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobSession
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.Stats.CombatStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # The stand-ins for a delayed effect that attacks and one that does not.
  defmodule Impact do
    @moduledoc false
    def deferred(_payload, _caster), do: Origin.mark_skill_attack()
  end

  defmodule Rider do
    @moduledoc false
    def deferred(_payload, _caster), do: :ok
  end

  setup :set_mimic_from_context
  setup :disable_delay
  setup :setup_ets_tables

  setup do
    :ets.insert(EtsTable.table_for(:map_cache), {"prontera", MapData.new("prontera", 400, 400)})
    stub(HitCalculations, :calculate_hit_result, fn _, _ -> :hit end)
    stub(Broadcast, :to_in_range, fn _, _, _, _, _ -> :ok end)

    for calculation <- [:calculate_damage, :calculate_damage_ignoring_attacker_cards] do
      stub(DamageCalculator, calculation, fn _attacker, _target, _opts ->
        {:ok, %{damage: 100, is_critical: false}}
      end)
    end

    :ok
  end

  describe "a delayed effect run by its caster's session" do
    test "ends a player's window when it attacks and leaves it when it does not" do
      player = player()
      session = build(:session_state, game_state: player)

      assert {:noreply, kept} = PlayerSession.handle_info(deferred(Rider), session)
      assert kept.game_state == player

      assert {:noreply, ended} = PlayerSession.handle_info(deferred(Impact), session)
      assert ended.game_state == PlayerState.cancel_combo(player)
      assert %{combo: %{stage: :idle}, taekwon_combo: nil} = ended.game_state

      assert {:ok, {PlayerState, published, _pid}} =
               UnitRegistry.get_unit(:player, player.character_id)

      assert published.combo.stage == :idle
    end

    test "ends a monster's window when it attacks and leaves it when it does not" do
      mob = mob() |> TaekwonCombo.open_from_tumble({:player, 1}, now())

      assert {:noreply, ^mob} = MobSession.handle_info(deferred(Rider), mob)

      assert {:noreply, %MobState{taekwon_combo: nil}} =
               MobSession.handle_info(deferred(Impact), mob)
    end
  end

  test "a remote attack ends only the player's windows that were open when it ran" do
    player = player()
    id = player.character_id
    combo_generation = player.combo.generation
    kick_generation = player.taekwon_combo.generation
    session = build(:session_state, game_state: player)
    newer_combo = Combo.open(player.combo, :quadruple, now() + 60_000)
    after_trifecta = %{player | combo: newer_combo}

    :ok =
      Origin.report_skill_attack({:player, id}, fn ->
        :ok = Origin.mark_skill_attack()
        UnitRegistry.update_unit_state(:player, id, after_trifecta)
      end)

    assert_received {:skill, {:attacked, {^combo_generation, ^kick_generation}}} = message

    assert {:noreply, %{game_state: %{combo: ^newer_combo, taekwon_combo: nil}}} =
             PlayerSession.handle_info(message, %{session | game_state: after_trifecta})

    after_tumble = TaekwonCombo.open_from_tumble(player, {:mob, 2}, now())
    newer_kick = after_tumble.taekwon_combo

    assert {:noreply, %{game_state: %{combo: %{stage: :idle}, taekwon_combo: ^newer_kick}}} =
             PlayerSession.handle_info(message, %{session | game_state: after_tumble})

    assert {:noreply, %{game_state: %{combo: %{stage: :idle}, taekwon_combo: nil}}} =
             PlayerSession.handle_info(message, session)
  end

  test "a remote attack ends a monster's matching kick window but not a later one" do
    mob = mob() |> TaekwonCombo.open_from_tumble({:player, 1}, now())
    id = mob.instance_id
    :ok = UnitRegistry.update_unit_state(:mob, id, mob)

    :ok = Origin.report_skill_attack({:mob, id}, &Origin.mark_skill_attack/0)
    kick_generation = mob.taekwon_combo.generation
    assert_received {:skill, {:attacked, {nil, ^kick_generation}}} = message

    after_tumble = TaekwonCombo.open_from_tumble(mob, {:player, 2}, now())
    assert {:noreply, ^after_tumble} = MobSession.handle_info(message, after_tumble)
    assert {:noreply, %MobState{taekwon_combo: nil}} = MobSession.handle_info(message, mob)
  end

  test "a remote attack does not notify an owner absent when it started" do
    player = build(:player_state, character_id: System.unique_integer([:positive]))
    id = player.character_id

    :ok =
      Origin.report_skill_attack({:player, id}, fn ->
        :ok = Origin.mark_skill_attack()
        UnitRegistry.register_unit(:player, id, PlayerState, player, self())
      end)

    refute_received {:skill, {:attacked, _generations}}
  end

  describe "a swing replaced by a skill" do
    test "ends the attacker's windows" do
      player = player()
      target = mob()

      stub(StatusInterpreter, :attack_replacement, fn :player, _id ->
        {:skill_attack, [skill_id: 368, skill_level: 1, skill_ratio: 100, skip_crit: true]}
      end)

      assert {:ok, %{combo: %{stage: :idle}, taekwon_combo: nil}} =
               Combat.execute_attack(player.stats, player, target.instance_id, & &1)
    end

    test "ends them before a Raging Trifecta Blow earns its own" do
      player = player()
      target = mob()

      stub(Passives, :attack_replacement, fn _player ->
        {:skill_attack, [skill_id: 263, skill_level: 5, skill_ratio: 200, skip_crit: true],
         :quadruple}
      end)

      assert {{:ok, {:combo, :quadruple, _delay}}, %{combo: %{stage: :idle}, taekwon_combo: nil}} =
               Combat.execute_attack(player.stats, player, target.instance_id, & &1)
    end

    test "leaves them when the target refuses the skill" do
      player = player()
      target = mob(modes: [:skill_immune])

      stub(StatusInterpreter, :attack_replacement, fn :player, _id ->
        {:skill_attack, [skill_id: 368, skill_level: 1, skill_ratio: 100, skip_crit: true]}
      end)

      assert {:ok, ^player} =
               Combat.execute_attack(player.stats, player, target.instance_id, & &1)
    end
  end

  test "a skill aimed at the ground that strikes by itself ends a kick window" do
    player = player()

    assert %{combo: %{stage: :idle}, taekwon_combo: nil} =
             PlayerCaster.on_skill_attack(player, player, AcShower.definition())
  end

  describe "an attack made for its owner from another process tells the owner's session" do
    test "Auto Counter's strike" do
      %{character_id: id} = player()
      mob = mob()
      :ok = StatusStorage.apply_status(:player, id, :sc_auto_counter, val1: 5)

      assert {:intercept, :auto_counter} =
               StatusInterpreter.before_weapon_hit(:player, id, %{
                 attacker: {:mob, mob.instance_id},
                 attacker_position: {11, 10},
                 attacker_short?: true,
                 distance: 0,
                 show_miss: fn -> :ok end
               })

      assert_received {:skill, {:attacked, _generations}}
    end

    test "Poison React's Envenom" do
      %{character_id: id} = player()
      mob = mob()
      :ok = StatusInterpreter.apply_status(:player, id, :sc_poisonreact, val1: 6)

      StatusStorage.update_status(:player, id, :sc_poisonreact, &put_in(&1.state.chance, 100))

      hit = %{damage: 10, attacker: {:mob, mob.instance_id}, basic_attack?: true}
      :ok = StatusInterpreter.after_damage_taken(:player, id, Map.put(hit, :dmg_type, :physical))

      assert_received {:skill, {:attacked, _generations}}
    end

    test "Sight Blaster's strike" do
      %{character_id: id} = player()
      _mob = mob()
      :ok = StatusStorage.apply_status(:player, id, :sc_sightblaster, val1: 1)
      entry = StatusStorage.get_status(:player, id, :sc_sightblaster)

      assert :remove = Sightblaster.on_tick({:player, id}, entry, %{})
      assert_received {:skill, {:attacked, _generations}}
    end

    test "Venom Splasher's explosion" do
      %{character_id: id} = player()
      %{instance_id: mob_id} = mob()

      :ok =
        StatusStorage.apply_status(:mob, mob_id, :sc_splasher,
          val1: 1,
          val4: 500,
          caster_id: id,
          source_type: :player
        )

      entry = StatusStorage.get_status(:mob, mob_id, :sc_splasher)

      assert :remove = Splasher.on_tick({:mob, mob_id}, entry, %{})
      assert_received {:skill, {:attacked, _generations}}
    end

    test "Ruwach's hit, but not a pulse that reveals nobody" do
      %{character_id: id} = player()
      %{instance_id: mob_id} = mob()
      entry = build(:status_entry, type: :sc_ruwach, val1: 1)

      assert {:ok, _entry} = Ruwach.on_tick({:player, id}, entry, %{target_id: id})
      refute_received {:skill, {:attacked, _generations}}

      :ok = StatusStorage.apply_status(:mob, mob_id, :sc_hiding, val1: 1)
      assert {:ok, _entry} = Ruwach.on_tick({:player, id}, entry, %{target_id: id})
      assert_received {:skill, {:attacked, _generations}}
    end

    test "a Water Ball" do
      %{character_id: id} = player()
      %{instance_id: mob_id} = mob()

      group = %Group{
        group_id: 1,
        skill_id: 86,
        skill_name: :wz_waterball,
        level: 5,
        caster_id: id,
        caster_type: :player,
        target_id: mob_id,
        target_type: :mob,
        map_name: "prontera",
        center: {10, 10},
        interval: 150,
        state: %{water_ball_sequence: true}
      }

      assert {:ok, %Group{state: %{water_ball_fired: true}}} = WzWaterball.on_interval(group, 0)
      assert_received {:skill, {:attacked, _generations}}
    end
  end

  defp deferred(module), do: {:skill, {:deferred, module, %{}}}

  # Holds a Beast Strafing window and a Tumbling block's kick window.
  defp player do
    player =
      build(:player_state,
        character_id: System.unique_integer([:positive]),
        map_name: "prontera",
        x: 10,
        y: 10,
        combo: Combo.open(Combo.new(), :beast_strafing, now() + 60_000),
        stats: %{
          combat_stats: %CombatStats{hit: 1, matk: 100, matk_min: 100, matk_max: 100},
          derived_stats: %{aspd: 170},
          progression: %{base_level: 99, job_level: 50}
        }
      )
      |> TaekwonCombo.open_from_tumble({:mob, 1}, now())

    :ok = UnitRegistry.register_unit(:player, player.character_id, PlayerState, player, self())
    :ok = SpatialIndex.add_unit(:player, player.character_id, 10, 10, "prontera")
    player
  end

  defp mob(opts \\ []) do
    mob =
      build(:mob_state,
        instance_id: System.unique_integer([:positive]),
        mob_data: TestMob.definition([hp: 10_000] ++ opts),
        x: 11,
        y: 10
      )
      |> TestMob.publish()

    :ok = UnitRegistry.register_unit(:mob, mob.instance_id, MobState, mob, self())
    :ok = SpatialIndex.add_unit(:mob, mob.instance_id, 11, 10, "prontera")
    mob
  end

  defp now, do: System.monotonic_time(:millisecond)
end
