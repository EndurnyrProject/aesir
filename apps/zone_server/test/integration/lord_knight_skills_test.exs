defmodule Aesir.ZoneServer.Integration.LordKnightSkillsTest do
  @moduledoc """
  Live-session acceptance coverage for the Lord Knight kit in Renewal and
  pre-renewal. Network transport alone is faked; skills, combat, statuses and
  equipment use their real session routes.
  """
  use Aesir.ZoneServer.IntegrationCase

  import Aesir.ZoneServer.DelayedHitTestHelper, only: [disable_delay: 1]

  setup :disable_delay

  @moduletag :capture_log

  alias Aesir.Commons.Models.Account
  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ActionRequest
  alias Aesir.Net.CastCancel
  alias Aesir.Net.ChatLine
  alias Aesir.Net.ChatSend
  alias Aesir.Net.EquipItem
  alias Aesir.Net.EquipResult
  alias Aesir.Net.ItemUseResult
  alias Aesir.Net.SkillCast
  alias Aesir.Net.SkillCastFailed
  alias Aesir.Net.SkillDamage
  alias Aesir.Net.UnequipItem
  alias Aesir.Net.UseItem
  alias Aesir.Repo
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.HitCalculations
  alias Aesir.ZoneServer.Mmo.StatusEffect.Dispel
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Jointbeat
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.Resistance
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit.Inventory.Persistence, as: InventoryPersistence
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @map "prontera"

  test "Berserk triples maximum HP, fully heals and empties SP through a skill packet" do
    knight = knight()
    before = get_player_state(knight.pid).stats.derived_stats.max_hp

    cast(knight, 359, 1)

    assert eventually(fn ->
             StatusStorage.has_status?(:player, knight.character.id, :sc_berserk) and
               get_player_state(knight.pid).stats.current_state.sp == 0
           end)

    stats = get_player_state(knight.pid).stats
    assert_in_delta stats.derived_stats.max_hp, 3 * before, 1
    assert stats.current_state.hp == stats.derived_stats.max_hp
  end

  test "Berserk rejects item use, area chat, equipment changes and another skill cast" do
    knight =
      knight(
        items: [%{nameid: 501, amount: 2, identify: 1}, %{nameid: 1101, amount: 1, identify: 1}]
      )

    _observer = knight()
    cast(knight, 359, 1)

    assert eventually(fn ->
             StatusStorage.has_status?(:player, knight.character.id, :sc_berserk)
           end)

    assert eventually(fn -> get_player_state(knight.pid).stats.current_state.sp == 0 end)
    assert not Interpreter.can_use_skill?(:player, knight.character.id)
    assert not Interpreter.can_use_item?(:player, knight.character.id)
    assert not Interpreter.can_chat?(:player, knight.character.id)
    assert Interpreter.equip_change_blocked?(:player, knight.character.id)

    inventory = get_player_state(knight.pid).inventory
    {potion_index, _} = Enum.find(inventory, fn {_index, item} -> item.nameid == 501 end)
    {sword_index, _} = Enum.find(inventory, fn {_index, item} -> item.nameid == 1101 end)
    flush_packets()

    simulate_incoming_message(knight.pid, %UseItem{index: PlayerState.client_index(potion_index)})
    assert_receive {:packet_sent, %ItemUseResult{ok: false}, _}, 1_000
    assert get_player_state(knight.pid).inventory[potion_index].amount == 2

    simulate_incoming_message(knight.pid, %EquipItem{
      index: PlayerState.client_index(sword_index),
      position: 2
    })

    assert_receive {:packet_sent, %EquipResult{result: result}, _}, 1_000
    assert result != 0
    assert get_player_state(knight.pid).inventory[sword_index].equip == 0

    simulate_incoming_message(knight.pid, %ChatSend{channel: :CHAT_LOCAL, text: "berserk chat"})
    refute_receive {:packet_sent, %ChatLine{}, _}, 200

    sp = get_player_state(knight.pid).stats.current_state.sp
    cast(knight, 355, 1)
    # Berserk refuses another skill request silently.
    _sync = get_player_state(knight.pid)
    refute_received {:packet_sent, %CastCancel{}, _}
    assert get_player_state(knight.pid).stats.current_state.sp == sp
  end

  test "Berserk ends at 100 HP after direct damage without an expiry penalty" do
    knight = berserk_knight()
    hp = get_player_state(knight.pid).stats.current_state.hp
    PlayerSession.apply_damage(knight.pid, hp - 100)

    assert eventually(fn ->
             state = get_player_state(knight.pid)

             state.stats.current_state.hp == 100 and
               not StatusStorage.has_status?(:player, knight.character.id, :sc_berserk)
           end)
  end

  test "natural Berserk expiry leaves 100 HP; Dispel preserves HP" do
    expired = berserk_knight()

    StatusStorage.update_status(:player, expired.character.id, :sc_berserk, fn entry ->
      %{entry | expires_at: System.monotonic_time(:millisecond) - 1}
    end)

    StatusTickManager.force_tick()

    assert eventually(fn ->
             not StatusStorage.has_status?(:player, expired.character.id, :sc_berserk) and
               get_player_state(expired.pid).stats.current_state.hp == 100
           end)

    dispelled = berserk_knight()
    assert :ok = Dispel.dispel({:player, dispelled.character.id})

    assert eventually(fn ->
             not StatusStorage.has_status?(:player, dispelled.character.id, :sc_berserk) and
               get_player_state(dispelled.pid).stats.current_state.hp > 100
           end)
  end

  test "Parrying stops a live mob weapon attack that connected and unequipping ends it" do
    force_hits()
    knight = knight(items: [%{nameid: 1151, amount: 1, identify: 1}])
    index = equip!(knight, 1151, 34)
    mob = target_mob()

    cast(knight, 356, 10)

    assert eventually(fn ->
             StatusStorage.has_status?(:player, knight.character.id, :sc_parrying)
           end)

    # Every swing connects (hits are forced) and deals at least 1 unless the
    # parry roll (50 percent at level 10) stops it in the damage stage. The
    # damage cast and the state read come from this process, so they are
    # ordered.
    outcomes =
      Enum.map(1..40, fn _ ->
        hp_before = get_player_state(knight.pid).stats.current_state.hp

        assert :ok =
                 Combat.execute_mob_attack(get_mob_state(mob.pid), {:player, knight.character.id})

        if get_player_state(knight.pid).stats.current_state.hp == hp_before,
          do: :parried,
          else: :hit
      end)

    assert :parried in outcomes
    assert :hit in outcomes

    simulate_incoming_message(knight.pid, %UnequipItem{index: PlayerState.client_index(index)})
    assert eventually(fn -> get_player_state(knight.pid).inventory[index].equip == 0 end)
    refute StatusStorage.has_status?(:player, knight.character.id, :sc_parrying)
  end

  @tag game_mode: :renewal, integration_pre_re: false
  test "Renewal Spiral Pierce displays five hits and roots a live mob" do
    assert_spiral_pierce()
  end

  @tag game_mode: :pre_renewal, integration_re: false
  test "pre-renewal Spiral Pierce displays five hits and uses fixed weapon damage" do
    # Javelin 700 * 8 / 100 = 56, raised 250% = 196, + (STR 9x / 10)^2 = 81 on a
    # medium target: 277 per hit, five hits.
    assert assert_spiral_pierce() == 1_385
  end

  describe "Joint Beat" do
    # The break's own chance is a real roll (at most 55%), so it is pinned at the
    # RNG boundary inside the owning sessions.
    setup :set_mimic_from_context

    test "Joint Beat amplifies the next live spear strike after a forced neck break" do
      force_hits()
      Mimic.stub(Resistance, :roll_rate, fn _rate -> true end)
      knight = knight(items: [%{nameid: 1401, amount: 1, identify: 1}])
      equip!(knight, 1401, 2)
      mob = target_mob(vit: 1)
      id = knight.character.id
      flush_packets()

      cast(knight, 399, 10, mob.unit_id)

      assert_receive {:packet_sent, %SkillDamage{src_id: ^id, skill_id: 399, damage: first}, _},
                     1_000

      assert eventually(fn -> StatusStorage.has_status?(:mob, mob.unit_id, :sc_jointbeat) end)

      first_break = StatusStorage.get_status(:mob, mob.unit_id, :sc_jointbeat).val2
      baseline = if first_break == Jointbeat.flag(:neck), do: first / 2, else: first
      assert :ok = Interpreter.remove_status(:mob, mob.unit_id, :sc_jointbeat)

      assert :ok =
               Interpreter.apply_status(:mob, mob.unit_id, :sc_jointbeat,
                 val1: 10,
                 val2: Jointbeat.flag(:neck),
                 duration: 30_000,
                 caster_id: id,
                 source_type: :player
               )

      assert StatusStorage.has_status?(:mob, mob.unit_id, :sc_bleeding)

      assert_eventually(fn ->
        PlayerState.act_ready?(get_player_state(knight.pid), System.monotonic_time(:millisecond))
      end)

      flush_packets()
      cast(knight, 399, 10, mob.unit_id)

      assert_receive {:packet_sent, %SkillDamage{src_id: ^id, skill_id: 399, damage: second}, _},
                     1_000

      assert second > 1.5 * baseline
    end
  end

  test "Head Crush bleeds normal mobs but skips undead and refuses bosses" do
    force_hits()
    knight = knight()
    normal = target_mob(vit: 1)
    undead = target_mob(vit: 1, race: :undead, element: {:undead, 1})
    boss = target_mob(vit: 1, modes: [:detector, :status_immune, :knockback_immune])
    id = knight.character.id
    flush_packets()

    assert Enum.any?(1..15, fn _ ->
             wait_for_act_delay(knight.pid)
             cast(knight, 398, 5, normal.unit_id)
             assert_receive {:packet_sent, %SkillDamage{src_id: ^id, skill_id: 398}, _}, 1_000
             applied? = StatusStorage.has_status?(:mob, normal.unit_id, :sc_bleeding)
             applied?
           end)

    wait_for_act_delay(knight.pid)
    cast(knight, 398, 5, undead.unit_id)
    assert_receive {:packet_sent, %SkillDamage{src_id: ^id, skill_id: 398}, _}, 1_000
    refute StatusStorage.has_status?(:mob, undead.unit_id, :sc_bleeding)

    wait_for_act_delay(knight.pid)
    cast(knight, 398, 5, boss.unit_id)
    assert_receive {:packet_sent, %SkillCastFailed{skill_id: 398}, _}, 1_000
    assert get_mob_state(boss.pid).hp == 100_000
  end

  @tag natural_regen: true
  test "Tension Relax sits, triples the natural HP cadence and ends on standing" do
    relaxed = knight(hp: 1_000, learned_skills: Map.put(learned_skills(), "1", 9))
    baseline = knight(hp: 1_000, learned_skills: Map.put(learned_skills(), "1", 9))
    simulate_incoming_message(baseline.pid, %ActionRequest{action: 2})
    assert eventually(fn -> get_player_state(baseline.pid).action_state == :sitting end)

    cast(relaxed, 358, 1)

    assert eventually(fn ->
             get_player_state(relaxed.pid).action_state == :sitting and
               StatusStorage.has_status?(:player, relaxed.character.id, :sc_tensionrelax)
           end)

    relaxed_hp = get_player_state(relaxed.pid).stats.current_state.hp
    baseline_hp = get_player_state(baseline.pid).stats.current_state.hp

    for _ <- 1..24 do
      send(relaxed.pid, :natural_heal_tick)
      send(baseline.pid, :natural_heal_tick)
    end

    assert eventually(fn ->
             get_player_state(baseline.pid).stats.current_state.hp > baseline_hp
           end)

    stats = get_player_state(baseline.pid).stats
    normal_gain = stats.current_state.hp - baseline_hp
    relaxed_gain = get_player_state(relaxed.pid).stats.current_state.hp - relaxed_hp

    # Sitting heals every 2_750 ms (6 ticks), Tension Relax every 750 ms (2 ticks);
    # one background tick may land in the window.
    amount =
      div(Stats.get_effective_stat(stats, :vit), 5) + max(1, div(stats.derived_stats.max_hp, 200))

    assert div(normal_gain, amount) in 4..5
    assert div(relaxed_gain, amount) in 12..13

    simulate_incoming_message(relaxed.pid, %ActionRequest{action: 3})
    assert eventually(fn -> get_player_state(relaxed.pid).action_state == :idle end)
    StatusTickManager.force_tick()

    assert eventually(fn ->
             not StatusStorage.has_status?(:player, relaxed.character.id, :sc_tensionrelax)
           end)
  end

  defp assert_spiral_pierce do
    force_hits()

    knight = knight(items: [%{nameid: 1401, amount: 1, identify: 1}])
    equip!(knight, 1401, 2)
    mob = target_mob(vit: 1)
    flush_packets()
    cast(knight, 397, 5, mob.unit_id)

    id = knight.character.id

    assert_receive {:packet_sent,
                    %SkillDamage{src_id: ^id, skill_id: 397, div: 5, damage: damage}, _},
                   2_000

    assert damage > 0
    assert eventually(fn -> get_mob_state(mob.pid).hp < 100_000 end)

    assert eventually(fn -> StatusStorage.has_status?(:mob, mob.unit_id, :sc_ankle) end)

    %{expires_at: expiry, started_at: started} =
      StatusStorage.get_status(:mob, mob.unit_id, :sc_ankle)

    assert expiry - started == 1_000
    damage
  end

  defp force_hits do
    Mimic.stub(HitCalculations, :calculate_hit_result, fn _attacker, _target -> :hit end)
  end

  defp target_mob(opts \\ []) do
    mob =
      start_mob_session(
        Keyword.merge(
          [map_name: @map, position: {151, 150}, hp: 100_000, max_hp: 100_000],
          opts
        )
      )

    on_exit(fn -> if Process.alive?(mob.pid), do: end_mob_session(mob) end)
    mob
  end

  defp equip!(knight, item_id, position) do
    {index, _} =
      Enum.find(get_player_state(knight.pid).inventory, fn {_i, item} ->
        item.nameid == item_id
      end)

    simulate_incoming_message(knight.pid, %EquipItem{
      index: PlayerState.client_index(index),
      position: position
    })

    assert eventually(fn -> get_player_state(knight.pid).inventory[index].equip == position end)
    index
  end

  defp learned_skills do
    %{
      "355" => 5,
      "356" => 10,
      "357" => 5,
      "358" => 1,
      "359" => 1,
      "397" => 5,
      "398" => 5,
      "399" => 10
    }
  end

  defp berserk_knight do
    knight = knight()
    cast(knight, 359, 1)

    assert eventually(fn ->
             StatusStorage.has_status?(:player, knight.character.id, :sc_berserk) and
               get_player_state(knight.pid).stats.current_state.sp == 0
           end)

    knight
  end

  defp knight(opts \\ []) do
    uniq = System.unique_integer([:positive])

    {:ok, account} =
      %Account{}
      |> Account.changeset(%{
        username: "lordknight#{uniq}",
        userid: "lordknight#{uniq}",
        user_pass: "password",
        email: "lordknight#{uniq}@aesir.test"
      })
      |> Repo.insert()

    attrs = %{
      account_id: account.id,
      char_num: 0,
      name: "LordKnight#{uniq}",
      class: 4008,
      base_level: 99,
      job_level: 50,
      str: 80,
      agi: 40,
      vit: 40,
      int: 20,
      dex: 99,
      luk: 10,
      hp: 5_000,
      max_hp: 5_000,
      sp: 1_000,
      max_sp: 1_000,
      skill_point: 0,
      learned_skills: learned_skills(),
      last_map: @map,
      last_x: 150,
      last_y: 150,
      save_map: @map,
      save_x: 150,
      save_y: 150
    }

    {:ok, character} =
      %Character{}
      |> Character.changeset(Map.merge(attrs, Map.new(Keyword.delete(opts, :items))))
      |> Repo.insert()

    for item <- Keyword.get(opts, :items, []) do
      {:ok, _} = InventoryPersistence.insert_item(character.id, item)
    end

    session = start_player_session(character: character, position: {150, 150})
    on_exit(fn -> if Process.alive?(session.pid), do: end_player_session(session) end)
    session
  end

  defp wait_for_act_delay(pid) do
    assert_eventually(fn ->
      PlayerState.act_ready?(get_player_state(pid), System.monotonic_time(:millisecond))
    end)
  end

  defp cast(knight, skill_id, level, target_id \\ nil) do
    simulate_incoming_message(knight.pid, %SkillCast{
      skill_id: skill_id,
      level: level,
      target_id: target_id || knight.character.id
    })
  end
end
