defmodule Aesir.ZoneServer.Mmo.Combat.DevotionRerouteTest do
  use ExUnit.Case, async: true
  use Mimic

  import Aesir.TestEtsSetup
  import Aesir.ZoneServer.Factory

  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.DamageApplication
  alias Aesir.ZoneServer.Mmo.Combat.HandedAttack
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @devotee_id 1
  @crusader_id 2
  @attacker_id 3
  @range 10

  setup :set_mimic_from_context
  setup :verify_on_exit!
  setup :setup_ets_tables

  # A raw process answering the session apply_damage cast, forwarding the
  # delivered damage to the test process. A real cast target proves the redirect
  # is asynchronous.
  defp spawn_session(label) do
    test_pid = self()
    spawn_link(fn -> session_loop(test_pid, label) end)
  end

  defp session_loop(test_pid, label) do
    receive do
      {:"$gen_cast", {:unit, {:apply_damage, damage, attacker_id, _metadata}}} ->
        send(test_pid, {label, damage, attacker_id})
        session_loop(test_pid, label)

      _other ->
        session_loop(test_pid, label)
    end
  end

  defp arm_devotion(link_id) do
    :ok =
      StatusStorage.apply_status(:player, @devotee_id, :sc_devotion,
        caster_id: @crusader_id,
        state: %{peer: {:player, @crusader_id}, link_id: link_id, range: @range}
      )

    :ok =
      StatusStorage.apply_status(:player, @crusader_id, :sc_devoted_by,
        caster_id: @crusader_id,
        state: %{
          links: %{@devotee_id => %{peer: {:player, @devotee_id}, link_id: link_id}}
        }
      )
  end

  defp stub_unit_info do
    stub(UnitRegistry, :get_unit_info, fn :player, _id ->
      {:ok, %{unit_id: 0, unit_type: :player, stats: %{max_hp: 100, hp: 100}}}
    end)
  end

  defp stub_alive_crusader(crusader_pid) do
    crusader_state = build(:player_state, character_id: @crusader_id)

    stub(UnitRegistry, :get_unit, fn :player, id ->
      if id == @crusader_id do
        {:ok, {PlayerState, crusader_state, crusader_pid}}
      else
        {:error, :not_found}
      end
    end)

    stub(TargetResolver, :resolve, fn :player, @crusader_id ->
      {:ok, crusader_pid, crusader_state, :player}
    end)
  end

  defp stub_dead_crusader do
    stub(UnitRegistry, :get_unit, fn :player, _id -> {:error, :not_found} end)
  end

  defp stub_positions(crusader_pos) do
    stub(SpatialIndex, :get_unit_position, fn :player, id ->
      case id do
        @devotee_id -> {:ok, {100, 100, "prontera"}}
        @crusader_id -> {:ok, crusader_pos}
      end
    end)
  end

  defp in_range_pos, do: {105, 105, "prontera"}
  defp out_of_range_pos, do: {200, 200, "prontera"}
  defp other_map_pos, do: {105, 105, "geffen"}

  defp melee_hit, do: %{dmg_type: :physical, is_short: true, element: :neutral}

  defp swing(primary, secondary) do
    %HandedAttack{
      primary: %{damage: primary, is_critical: false},
      secondary: %{damage: secondary, is_critical: false},
      raw_total: primary + secondary,
      display_divisions: 1,
      outcome: :hit,
      primary_element: :neutral
    }
  end

  test "an instant zero-damage skill still forwards to the Crusader" do
    crusader = spawn_session(:crusader)
    arm_devotion(make_ref())
    stub_alive_crusader(crusader)
    stub_positions(in_range_pos())

    {0, hit_info} =
      DamageApplication.prepare_unit_damage(
        :player,
        @devotee_id,
        0,
        %{skill_id: 5, dmg_type: :physical, proc: %{immediate?: true}, coma?: true},
        @attacker_id
      )

    assert hit_info.devotion_rerouted?
    refute hit_info.coma?
    assert_receive {:crusader, 0, {:player, @attacker_id}}
  end

  test "only positive hits with attack motion stand the protected player at redirection" do
    arm_devotion(make_ref())
    stub_positions(in_range_pos())

    for id <- [@devotee_id, @crusader_id] do
      player = build(:player_state, character_id: id, action_state: :sitting)
      :ok = UnitRegistry.register_unit(:player, id, PlayerState, player, self())
    end

    for {amount, instant?} <- [{10, true}, {0, false}] do
      info = %{skill_id: 5, dmg_type: :physical, proc: %{immediate?: instant?}}

      assert {0, %{devotion_rerouted?: true}} =
               DamageApplication.forward_devotion(
                 :player,
                 @devotee_id,
                 amount,
                 info,
                 @attacker_id,
                 nil
               )

      refute_received {:"$gen_cast", {:action, :stand_on_damage}}
    end

    info = %{skill_id: 5, dmg_type: :physical, proc: %{immediate?: false}}

    assert {0, %{devotion_rerouted?: true}} =
             DamageApplication.forward_devotion(:player, @devotee_id, 10, info, @attacker_id, nil)

    assert_received {:"$gen_cast", {:action, :stand_on_damage}}
  end

  describe "the settlement step of a hit" do
    test "sees the whole hit once when Devotion takes it" do
      arm_devotion(make_ref())
      stub_alive_crusader(spawn_session(:crusader))
      stub_positions(in_range_pos())

      DamageApplication.apply_weapon_swing(
        :player,
        spawn_session(:devotee),
        @devotee_id,
        swing(100, 50),
        Map.put(melee_hit(), :on_settled, &send(self(), {:settled, &1})),
        @attacker_id
      )

      assert_received {:settled, 150}
      refute_received {:settled, _}
    end

    test "sees what the target's statuses left" do
      stub_unit_info()

      :ok =
        StatusStorage.apply_status(:player, @devotee_id, :sc_kyrie,
          state: %{shield_hp: 1_000, hits_remaining: 5}
        )

      hit = Map.put(melee_hit(), :on_settled, &send(self(), {:settled, &1}))
      DamageApplication.prepare_unit_damage(:player, @devotee_id, 100, hit, @attacker_id)

      assert_received {:settled, 0}
    end
  end

  describe "devotion damage reroute" do
    test "redirects one dual-component aggregate and zeroes the devotee components" do
      devotee = spawn_session(:devotee)
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      {settled, delivery} =
        DamageApplication.apply_weapon_swing(
          :player,
          devotee,
          @devotee_id,
          swing(100, 50),
          melee_hit(),
          @attacker_id
        )

      assert delivery == :ok
      assert settled.raw_total == 150
      assert settled.primary.damage == 0
      assert settled.secondary.damage == 0
      assert_receive {:crusader, 150, {:player, @attacker_id}}
      refute_receive {:crusader, _, _}
      refute_receive {:devotee, _, _}
    end

    # The delayed damage step turns the devotee's ATK_DEF into ATK_BLOCK, so the
    # additional-effect stage returns early and the
    # normal attack's Enchant Poison never rolls on the devotee.
    test "a forwarded normal swing is a block, so its connected stage never runs on the devotee" do
      devotee = spawn_session(:devotee)
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      proc = %{
        attacker: build(:mob_combatant, unit_id: @attacker_id),
        target: build(:player_combatant, unit_id: @devotee_id),
        target_hp: 1_000,
        attack_flag: BattleFlags.build(:weapon, :short, false)
      }

      {settled, :ok} =
        DamageApplication.apply_weapon_swing(
          :player,
          devotee,
          @devotee_id,
          swing(100, 0),
          Map.put(melee_hit(), :proc, proc),
          @attacker_id
        )

      assert %{hit_class: :block, attack_effects?: true} = settled.stages
      assert_receive {:crusader, 100, {:player, @attacker_id}}
    end

    test "tears down one stale link and delivers one aggregate to the devotee" do
      devotee = spawn_session(:devotee)
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_unit_info()
      stub_alive_crusader(crusader)
      stub_positions(out_of_range_pos())

      {settled, delivery} =
        DamageApplication.apply_weapon_swing(
          :player,
          devotee,
          @devotee_id,
          swing(100, 50),
          melee_hit(),
          @attacker_id
        )

      assert delivery == :ok
      assert settled.raw_total == 150
      assert settled.primary.damage == 100
      assert settled.secondary.damage == 50
      assert StatusStorage.get_status(:player, @devotee_id, :sc_devotion) == nil
      assert StatusStorage.get_status(:player, @crusader_id, :sc_devoted_by) == nil
      assert_receive {:devotee, 150, {:player, @attacker_id}}
      refute_receive {:devotee, _, _}
      refute_receive {:crusader, _, _}
    end

    test "redirects the full computed damage to the crusader; devotee takes zero" do
      devotee = spawn_session(:devotee)
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      {final, hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @attacker_id
        )

      assert final == 0
      assert hit_info.pre_delivery_prepared? == true

      assert_receive {:crusader, 100, {:player, @attacker_id}}

      DamageApplication.apply_unit_damage(
        :player,
        devotee,
        @devotee_id,
        final,
        hit_info,
        @attacker_id
      )

      assert_receive {:devotee, 0, {:player, @attacker_id}}
      refute_receive {:crusader, _, _}
    end

    test "redirect that would kill the crusader still leaves the devotee unharmed" do
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          200,
          melee_hit(),
          @attacker_id
        )

      assert final == 0
      assert_receive {:crusader, 200, {:player, @attacker_id}}
    end

    test "does not reroute self-damage (attacker equals target)" do
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_unit_info()
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @devotee_id
        )

      assert final == 100
      refute_receive {:crusader, _, _}
    end

    test "does not reroute an already reflected packet" do
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_unit_info()
      stub_alive_crusader(crusader)
      stub_positions(in_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          Map.put(melee_hit(), :reflected, true),
          @attacker_id
        )

      assert final == 100
      refute_receive {:crusader, _, _}
    end

    test "applies to the devotee normally when there is no devotion link" do
      _crusader = spawn_session(:crusader)
      stub_positions(in_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @attacker_id
        )

      assert final == 100
      refute_receive {:crusader, _, _}
    end

    test "removes both link sides and hits the devotee when the crusader is out of range" do
      crusader = spawn_session(:crusader)
      link_id = make_ref()
      arm_devotion(link_id)
      stub_unit_info()
      stub_alive_crusader(crusader)
      stub_positions(out_of_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @attacker_id
        )

      assert final == 100
      assert StatusStorage.get_status(:player, @devotee_id, :sc_devotion) == nil
      assert StatusStorage.get_status(:player, @crusader_id, :sc_devoted_by) == nil
      refute_receive {:crusader, _, _}
    end

    test "removes both link sides when the crusader is dead" do
      arm_devotion(make_ref())
      stub_unit_info()
      stub_dead_crusader()
      stub_positions(in_range_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @attacker_id
        )

      assert final == 100
      assert StatusStorage.get_status(:player, @devotee_id, :sc_devotion) == nil
      assert StatusStorage.get_status(:player, @crusader_id, :sc_devoted_by) == nil
    end

    test "removes both link sides when the crusader is on another map" do
      crusader = spawn_session(:crusader)
      arm_devotion(make_ref())
      stub_unit_info()
      stub_alive_crusader(crusader)
      stub_positions(other_map_pos())

      {final, _hit_info} =
        DamageApplication.prepare_unit_damage(
          :player,
          @devotee_id,
          100,
          melee_hit(),
          @attacker_id
        )

      assert final == 100
      assert StatusStorage.get_status(:player, @devotee_id, :sc_devotion) == nil
      assert StatusStorage.get_status(:player, @crusader_id, :sc_devoted_by) == nil
      refute_receive {:crusader, _, _}
    end
  end
end
