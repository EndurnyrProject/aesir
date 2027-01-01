defmodule Aesir.ZoneServer.Script.DslTest do
  use ExUnit.Case, async: true

  import Aesir.ZoneServer.Factory
  import Mimic
  use Mimic

  import ExUnit.CaptureLog

  alias Aesir.Commons.Models.Character
  alias Aesir.Commons.Models.InventoryItem
  alias Aesir.Net.NpcInteract
  alias Aesir.Net.ParamChange
  alias Aesir.Net.Viewpoint
  alias Aesir.ZoneServer.CharacterPersistence
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.ScriptCells
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.MobManagement
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Interpreter, as: SkillInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ClearBuffs
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.Member, as: PartyMember
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Emote
  alias Aesir.ZoneServer.Unit.Inventory
  alias Aesir.ZoneServer.Unit.Inventory.Weight
  alias Aesir.ZoneServer.Unit.Mob.MobSupervisor
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.Handlers.WarpHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.SpecialEffect
  alias Aesir.ZoneServer.Unit.Stats.CurrentState
  alias Aesir.ZoneServer.Unit.Stats.DerivedStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @sp_hp 5
  @sp_sp 7
  @poring_id 1002

  # An NPC module shape `Ctx.detached/2` accepts (it reads `npc_id/0`).
  defmodule DetachedNpc do
    @moduledoc false

    def npc_id, do: 1
  end

  setup :set_mimic_from_context
  setup :verify_on_exit!

  setup do
    stub(CharacterPersistence, :update_stats, fn _, _, _ -> {:ok, %Character{}} end)
    stub(StatusInterpreter, :apply_status_with_events, fn _, _, _, _ -> {:ok, []} end)
    stub(StatusInterpreter, :remove_status_with_events, fn _, _, _, _ -> {:ok, []} end)
    stub(ModifierCalculator, :get_all_modifiers, fn :player, _ -> %{} end)

    :ok
  end

  describe "heal/2, item_heal/2 and percent_heal/2" do
    test "an item script applies each heal to its own state at once, syncs and persists it" do
      ctx =
        build_ctx(hp: 100, sp: 10)
        |> Dsl.heal(hp: 45..65, sp: -5)
        |> Dsl.item_heal(hp: 10, sp: 20..20)

      hp = Dsl.hp(ctx)
      assert hp in 155..175
      assert Dsl.sp(ctx) == 25
      assert ctx.session_effects == []
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_hp, value: ^hp}}}
      assert_received {:send, _channel, {_tag, %ParamChange{var_id: @sp_sp, value: 25}}}
    end

    test "an item script stages the HP damage of a heal for its session to settle" do
      ctx = Dsl.percent_heal(build_ctx(hp: 100, sp: 10), hp: -100)

      assert Dsl.hp(ctx) == 0
      assert ctx.session_effects == [{:script_damage, {100, 0}}]
    end

    test "an NPC script applies each heal through its player's session" do
      healed = put_in(build_game_state().stats.current_state.hp, 300)
      ctx = %{build_ctx() | source: {:npc, __MODULE__}, session_pid: self()}

      expect(PlayerSession, :script_apply, 3, fn
        pid, {:heal, 10, 0} when pid == self() -> {:ok, healed}
        _pid, {:item_heal, nil, 0, 20} -> {:ok, healed}
        _pid, {:percent_heal, -10, -10} -> {:ok, healed}
      end)

      result =
        ctx
        |> Dsl.heal(hp: 10)
        |> Dsl.item_heal(sp: 20)
        |> Dsl.percent_heal(hp: -10, sp: -10)

      assert result.status == :ok
      assert result.game_state == healed
      assert result.session_effects == []
    end

    test "a thrown potion's script stages its rolled amounts and heals no one" do
      original = %{build_ctx(hp: 100, sp: 10) | source: {:potion_pitch, 501}}

      ctx =
        original
        |> Dsl.item_heal(hp: 45..45, sp: 3)
        |> Dsl.percent_heal(hp: 7, sp: 2)

      assert ctx.game_state == original.game_state

      assert ctx.session_effects == [
               {:potion_pitch, :flat, 45, 3},
               {:potion_pitch, :percent, 7, 2}
             ]

      refute_received {:send, _channel, _packet}

      # Plain `heal` is not redirected to the target: it heals the thrower.
      healed = Dsl.heal(ctx, hp: 10)

      assert healed.game_state.stats.current_state.hp ==
               ctx.game_state.stats.current_state.hp + 10

      assert healed.session_effects == ctx.session_effects
    end
  end

  describe "sc_start/4" do
    test "applies the status and returns ctx unchanged" do
      test_pid = self()

      expect(StatusInterpreter, :apply_status_with_events, fn :player, 1, :sc_blessing, params ->
        send(test_pid, {:applied, params})
        {:ok, [{:sc_blessing, :apply}]}
      end)

      ctx = build_ctx()
      result = Dsl.sc_start(ctx, :sc_blessing, 60_000, 10)

      assert result == ctx
      assert_received {:applied, params}
      assert params[:val1] == 10
      assert params[:duration] == 60_000
    end

    test "a numeric status id starts the reference's status of that id" do
      expect(StatusInterpreter, :apply_status_with_events, fn :player, 1, :sc_stone, _params ->
        {:ok, []}
      end)

      ctx = build_ctx()
      assert Dsl.sc_start(ctx, 0, 60_000, 1) == ctx
    end

    test "a numeric id out of the reference's range or naming no status starts nothing" do
      reject(&StatusInterpreter.apply_status_with_events/4)
      ctx = build_ctx()

      for id <- [-1, 12, 1044] do
        assert Dsl.sc_start(ctx, id, 60_000, 1) == ctx
      end
    end

    test "a numeric id of a status no script resolves raises like its unresolved constant" do
      assert_raise Aesir.ZoneServer.Script.NotImplementedError, ~r/SC_GUILDAURA/, fn ->
        Dsl.sc_start(build_ctx(), 117, 60_000, 1)
      end
    end

    test "a 0 duration with a positive val1 lasts the lookup skill's duration at that level" do
      test_pid = self()

      stub(StatusInterpreter, :apply_status_with_events, fn :player, 1, :sc_blessing, params ->
        send(test_pid, {:started, params[:val1], params[:duration]})
        {:ok, []}
      end)

      ctx = build_ctx()

      for {duration, val1} <- [{0, 10}, {0, 11}, {0, 0}, {5_000, 10}],
          do: Dsl.sc_start(ctx, :sc_blessing, duration, val1)

      assert_received {:started, 10, 240_000}
      assert_received {:started, 11, 260_000}
      assert_received {:started, 0, 0}
      assert_received {:started, 10, 5_000}
    end
  end

  describe "a status Aesir splits into variants" do
    test "sc_start starts the variant the reference's val4 selects" do
      expect(StatusInterpreter, :apply_status_with_events, fn :player,
                                                              1,
                                                              :sc_gospel_slow,
                                                              params ->
        assert params[:val1] == 1
        {:ok, []}
      end)

      ctx = build_ctx()
      assert Dsl.sc_start(ctx, :sc_gospel, 20_000, [1, 0, 0, 0x020000]) == ctx
    end

    test "sc_end ends whichever variant is held" do
      test_pid = self()

      stub(StatusInterpreter, :remove_status_with_events, fn :player, 1, status, [] ->
        send(test_pid, {:ended, status})
        {:ok, []}
      end)

      ctx = build_ctx()
      assert Dsl.sc_end(ctx, :sc_gospel) == ctx

      for status <- [:sc_gospel, :sc_gospel_neutral, :sc_gospel_slow],
          do: assert_received({:ended, ^status})
    end
  end

  describe "sc_end/2 with a numeric status id" do
    test "ends the reference's status of that id" do
      expect(StatusInterpreter, :remove_status_with_events, fn :player, 1, :sc_blessing, [] ->
        {:ok, []}
      end)

      ctx = build_ctx()
      assert Dsl.sc_end(ctx, 30) == ctx
    end

    test "an id naming no status ends nothing" do
      reject(&StatusInterpreter.remove_status_with_events/4)
      reject(&ClearBuffs.clear/2)

      ctx = build_ctx()
      assert Dsl.sc_end(ctx, 12) == ctx
    end

    test "an id out of the reference's range clears every clearable status" do
      expect(ClearBuffs, :clear, 2, fn {:player, 1}, [:buffs, :debuffs] -> :ok end)

      ctx = build_ctx()
      assert Dsl.sc_end(ctx, -1) == ctx
      assert Dsl.sc_end(ctx, 1044) == ctx
    end
  end

  describe "sc_end/2 of a status that survives buff clearing and forced ends" do
    @tag :capture_log
    test "keeps the status and fails the command while the player holds it" do
      reject(&StatusInterpreter.remove_status_with_events/4)
      stub(StatusStorage, :has_status?, fn :player, 1, :sc_push_cart -> true end)

      assert %{failures: [{:sc_end, {:cannot_be_cleared, :sc_push_cart}}]} =
               Dsl.sc_end(build_ctx(), :sc_push_cart)
    end

    test "succeeds without ending anything when the player does not hold it" do
      reject(&StatusInterpreter.remove_status_with_events/4)
      stub(StatusStorage, :has_status?, fn :player, 1, :sc_atthaste_cash -> false end)

      ctx = build_ctx()
      assert Dsl.sc_end(ctx, :sc_atthaste_cash) == ctx
    end
  end

  describe "specialeffect2/2" do
    test "plays the area effect on the player and returns ctx unchanged" do
      test_pid = self()

      expect(SpecialEffect, :play, fn {:player, 1}, :heal2, :area ->
        send(test_pid, :played)
        :ok
      end)

      ctx = build_ctx()

      assert Dsl.specialeffect2(ctx, :heal2) == ctx
      assert_received :played
    end

    test "is a no-op on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}
      assert Dsl.specialeffect2(ctx, :heal2) == ctx
    end

    test "passes a raw numeric effect id straight through" do
      test_pid = self()

      expect(SpecialEffect, :play, fn {:player, 1}, 42, :area ->
        send(test_pid, :played)
        :ok
      end)

      assert Dsl.specialeffect2(build_ctx(), 42) == build_ctx()
      assert_received :played
    end
  end

  describe "specialeffect/2" do
    test "plays the area effect anchored on the running NPC and returns ctx unchanged" do
      test_pid = self()

      expect(SpecialEffect, :play, fn {:npc, 42}, :hit1, :area ->
        send(test_pid, :played)
        :ok
      end)

      ctx = %{build_ctx() | npc_gid: 42}

      assert Dsl.specialeffect(ctx, :hit1) == ctx
      assert_received :played
    end

    test "is a no-op when npc_gid is nil" do
      ctx = build_ctx()
      assert ctx.npc_gid == nil
      assert Dsl.specialeffect(ctx, :hit1) == ctx
    end

    test "short-circuits on an already-halted ctx" do
      ctx = %{%{build_ctx() | npc_gid: 42} | status: {:error, :boom}}
      assert Dsl.specialeffect(ctx, :hit1) == ctx
    end

    test "SELF sends only to the invoking player" do
      test_pid = self()

      expect(SpecialEffect, :play, fn {:npc, 42}, :hit1, {:player, 1} ->
        send(test_pid, :played)
        :ok
      end)

      ctx = %{build_ctx() | npc_gid: 42}

      assert Dsl.specialeffect(ctx, :hit1, :self) == ctx
      assert_received :played
    end

    test "a named NPC re-anchors the effect" do
      test_pid = self()

      stub(NpcRegistry, :by_name, fn
        "Wall#kh" -> [{__MODULE__, %{map: "kh_school", x: 1, y: 2, unique_name: "Wall#kh"}}]
        _other -> []
      end)

      stub(NpcRegistry, :entity_id, fn %{unique_name: name} -> :erlang.phash2(name) end)

      expect(SpecialEffect, :play, fn {:npc, gid}, :readyportal2, :area ->
        send(test_pid, {:played, gid})
        :ok
      end)

      ctx = %{build_ctx() | npc_gid: 42}

      assert Dsl.specialeffect(ctx, :readyportal2, :area, "Wall#kh") == ctx
      assert_received {:played, gid}
      assert gid == :erlang.phash2("Wall#kh")
    end

    @tag :capture_log
    test "an unknown NPC name fails the command and goes on" do
      stub(NpcRegistry, :by_name, fn _name -> [] end)
      reject(&SpecialEffect.play/3)

      ctx = %{build_ctx() | npc_gid: 42}

      assert %Ctx{status: :ok, failures: [{:specialeffect, {:unknown_npc, "Nobody"}}]} =
               Dsl.specialeffect(ctx, :hit1, :area, "Nobody")
    end
  end

  describe "viewpoint/6" do
    test "sends a Viewpoint marker to the invoking player, anchored on the NPC" do
      test_pid = self()

      expect(Broadcast, :to_player, fn 1, %Viewpoint{} = packet ->
        send(test_pid, {:viewpoint, packet})
        :ok
      end)

      ctx = %{build_ctx() | npc_gid: 42}

      assert Dsl.viewpoint(ctx, 1, 85, 131, 2, 65_280) == ctx

      assert_received {:viewpoint,
                       %Viewpoint{npc_id: 42, type: 1, x: 85, y: 131, id: 2, color: 65_280}}
    end

    test "defaults npc_id to 0 when the script has no npc_gid" do
      test_pid = self()

      expect(Broadcast, :to_player, fn 1, packet ->
        send(test_pid, {:viewpoint, packet})
        :ok
      end)

      assert %Ctx{} = Dsl.viewpoint(build_ctx(), 1, 10, 20, 1, 0)
      assert_received {:viewpoint, %Viewpoint{npc_id: 0}}
    end

    test "is a no-op on a detached ctx (no player to send to)" do
      reject(&Broadcast.to_player/2)
      ctx = %{build_ctx() | char_id: nil}
      assert Dsl.viewpoint(ctx, 1, 10, 20, 1, 0) == ctx
    end

    test "short-circuits on an already-halted ctx" do
      reject(&Broadcast.to_player/2)
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.viewpoint(ctx, 1, 10, 20, 1, 0) == ctx
    end
  end

  describe "consumeitem/2" do
    # Red Potion (501) carries `on_use: "item_heal(ctx, hp: 45..65)"`, so consuming
    # it runs that heal through the same compiled item script the use path runs.
    test "runs the item's use script, applying its effect to the player" do
      healed = put_in(build_game_state().stats.current_state.hp, 150)
      ctx = %{build_ctx(hp: 100) | source: {:npc, __MODULE__}, session_pid: self()}

      expect(PlayerSession, :script_apply, fn _pid, {:item_heal, nil, hp, 0} when hp in 45..65 ->
        {:ok, healed}
      end)

      result = Dsl.consumeitem(ctx, 501)

      assert result.status == :ok
      assert result.game_state == healed
    end

    test "an item with no use script is a no-op returning the ctx unchanged" do
      ctx = build_ctx()
      assert Dsl.consumeitem(ctx, 0) == ctx
    end

    @tag :capture_log
    test "an item script that ends the script does not end or latch the calling script" do
      # Item 501's `item_heal` halts :no_player on a detached ctx, ending the
      # item's own script; the script that consumed it carries on.
      ctx = %{build_ctx() | game_state: nil, source: {:npc, __MODULE__}}

      assert Dsl.consumeitem(ctx, 501) == ctx
    end

    test "short-circuits on an already-halted ctx without running any script" do
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.consumeitem(ctx, 501) == ctx
    end
  end

  describe "killmonster/3" do
    test "kills mobs on the map by event label" do
      test_pid = self()

      expect(MobSupervisor, :kill_by_event, fn "moro_vol", "#f_boss_c::OnMobDead0" ->
        send(test_pid, :killed)
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.killmonster(ctx, "moro_vol", "#f_boss_c::OnMobDead0") == ctx
      assert_received :killed
    end

    test "the \"All\" label kills every script-summoned mob" do
      test_pid = self()

      expect(MobSupervisor, :kill_by_event, fn "prontera", :all ->
        send(test_pid, :killed_all)
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.killmonster(ctx, "prontera", "All") == ctx
      assert_received :killed_all
    end

    test "short-circuits on an already-halted ctx" do
      reject(&MobSupervisor.kill_by_event/2)
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.killmonster(ctx, "prontera", "All") == ctx
    end
  end

  describe "killmonsterall/2" do
    test "kills every mob on the map" do
      test_pid = self()

      expect(MobSupervisor, :kill_all, fn "job_wiz" ->
        send(test_pid, :killed_all)
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.killmonsterall(ctx, "job_wiz") == ctx
      assert_received :killed_all
    end

    test "short-circuits on an already-halted ctx" do
      reject(&MobSupervisor.kill_all/1)
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.killmonsterall(ctx, "job_wiz") == ctx
    end
  end

  describe "setcell/8" do
    test "delegates to ScriptCells and returns the ctx unchanged" do
      ctx = build_ctx()

      expect(ScriptCells, :set, fn "iz_ac02", {58, 142}, {63, 144}, :icewall, 1 -> :ok end)

      assert Dsl.setcell(ctx, "iz_ac02", 58, 142, 63, 144, :icewall, 1) == ctx
    end

    test "runs on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}

      expect(ScriptCells, :set, fn "iz_ac02", {58, 142}, {63, 144}, :icewall, 1 -> :ok end)

      assert Dsl.setcell(ctx, "iz_ac02", 58, 142, 63, 144, :icewall, 1) == ctx
    end

    test "is a passthrough on an already-halted ctx" do
      reject(&ScriptCells.set/5)

      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.setcell(ctx, "iz_ac02", 58, 142, 63, 144, :icewall, 1) == ctx
    end
  end

  describe "mobcount/3" do
    test "counts living mobs on the map by owner event" do
      stub(MapCache, :exists?, fn "moro_vol" -> true end)
      expect(MobSupervisor, :count_by_event, fn "moro_vol", "#f_boss_c::OnMobDead0" -> 2 end)

      assert Dsl.mobcount(build_ctx(), "moro_vol", "#f_boss_c::OnMobDead0") == 2
    end

    test "the \"all\" label counts every living mob" do
      stub(MapCache, :exists?, fn "prontera" -> true end)
      expect(MobSupervisor, :count_by_event, fn "prontera", :all -> 5 end)

      assert Dsl.mobcount(build_ctx(), "prontera", "all") == 5
    end

    test "\"this\" targets the attached player's map" do
      stub(MapCache, :exists?, fn "prontera" -> true end)
      expect(MobSupervisor, :count_by_event, fn "prontera", "E::OnDead" -> 1 end)

      assert Dsl.mobcount(build_ctx(), "this", "E::OnDead") == 1
    end

    test "returns -1 for an unknown map" do
      stub(MapCache, :exists?, fn "nope" -> false end)
      reject(&MobSupervisor.count_by_event/2)

      assert Dsl.mobcount(build_ctx(), "nope", "all") == -1
    end

    @tag :capture_log
    test "ends the script for \"this\" on a detached ctx" do
      reject(&MobSupervisor.count_by_event/2)
      ctx = %{build_ctx() | game_state: nil}

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.mobcount(ctx, "this", "all"))
    end
  end

  describe "sleep/2" do
    test "drops the player, pauses for the duration and resumes detached" do
      ctx = %{build_ctx() | npc_gid: 7, vars: %{".@step": 2}}
      started = System.monotonic_time(:millisecond)

      result = Dsl.sleep(ctx, 20)

      assert System.monotonic_time(:millisecond) - started >= 20
      refute Ctx.attached?(result)
      assert %{char_id: nil, connection_pid: nil, npc_gid: 7} = result
      assert result.vars == ctx.vars
      assert result.failures == []
    end

    test "releases the process awaiting the script before it pauses" do
      ctx = %{build_ctx() | awaiter: self()}

      task = Task.async(fn -> Dsl.sleep(ctx, 200) end)

      assert_receive {:script_suspended, pid}, 100
      assert pid == task.pid
      assert %Ctx{awaiter: nil} = Task.await(task)
    end

    @tag :capture_log
    test "a non-positive duration fails the command and keeps the player attached" do
      result = Dsl.sleep(build_ctx(), 0)

      assert Ctx.attached?(result)
      assert result.failures == [{:sleep, {:invalid_duration, 0}}]
    end

    @tag :capture_log
    test "an inline item script fails the command instead of blocking its session" do
      started = System.monotonic_time(:millisecond)

      result = Dsl.sleep(warp_ctx(), 50)

      assert result.failures == [{:sleep, :inline_script}]
      assert System.monotonic_time(:millisecond) - started < 50
    end
  end

  describe "sleep2/2" do
    test "pauses for the duration and returns the ctx unchanged" do
      ctx = build_ctx()
      started = System.monotonic_time(:millisecond)

      assert Dsl.sleep2(ctx, 20) == ctx
      assert System.monotonic_time(:millisecond) - started >= 20
    end

    @tag :capture_log
    test "ends the script with :no_player when the session died while sleeping" do
      pid = spawn(fn -> :ok end)
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}

      ctx = %{build_ctx() | session_pid: pid}
      assert {:script_end, %{status: {:error, :no_player}}} = catch_throw(Dsl.sleep2(ctx, 1))
    end

    @tag :capture_log
    test "fails the command and goes on without pausing on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}
      started = System.monotonic_time(:millisecond)

      result = Dsl.sleep2(ctx, 50)

      assert result.status == :ok
      assert result.failures == [{:sleep2, :no_player}]
      assert System.monotonic_time(:millisecond) - started < 50
    end

    test "a non-positive duration warns and skips the pause" do
      ctx = build_ctx()

      log = capture_log(fn -> assert Dsl.sleep2(ctx, 0) == ctx end)
      assert log =~ "sleep2: non-positive duration"
    end
  end

  describe "progressbar/3" do
    test "starts the bar through the player session and blocks until the client reports completion" do
      test_pid = self()
      npc_gid = 42

      expect(PlayerSession, :script_apply, fn ^test_pid, {:progressbar, ^npc_gid, 0xFFFF00, 5} ->
        send(
          test_pid,
          {:npc_interact, %NpcInteract{npc_id: npc_gid, response: {:progress, true}}}
        )

        {:ok, nil}
      end)

      ctx = %{build_ctx() | npc_gid: npc_gid, session_pid: test_pid}
      assert Dsl.progressbar(ctx, "ffff00", 5) == ctx
    end

    @tag :capture_log
    test "fails the command and goes on when the bar cannot start" do
      expect(PlayerSession, :script_apply, fn _pid, {:progressbar, _, _, _} ->
        {:error, :no_player}
      end)

      ctx = %{build_ctx() | npc_gid: 42, session_pid: self()}
      result = Dsl.progressbar(ctx, "ffff00", 5)

      assert result.status == :ok
      assert result.failures == [{:progressbar, :no_player}]
    end

    @tag :capture_log
    test "ends the script with :no_player on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.progressbar(ctx, "ffff00", 5))
    end

    test "a non-positive duration warns and skips" do
      ctx = build_ctx()

      log = capture_log(fn -> assert Dsl.progressbar(ctx, "ffff00", 0) == ctx end)
      assert log =~ "progressbar: non-positive duration"
    end

    test "short-circuits on an already-halted ctx" do
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.progressbar(ctx, "ffff00", 5) == ctx
    end
  end

  describe "navigateto/7" do
    test "starts navigation to a coordinate through the player session" do
      expect(PlayerSession, :start_navigation, fn pid, target, opts ->
        assert pid == self()
        assert target == {:coord, "einbroch", 267, 268}
        assert opts == [flag: 73, hide_window: true]
        :ok
      end)

      reject(&Broadcast.to_player/2)
      ctx = build_ctx()

      assert Dsl.navigateto(ctx, "einbroch", 267, 268, 73, true, 0) == ctx
    end

    test "gives a monster target precedence over coordinates" do
      ctx = %{build_ctx() | session_pid: self()}

      expect(PlayerSession, :start_navigation, fn pid, target, opts ->
        assert pid == ctx.session_pid
        assert target == {:monster, 1_234}
        assert opts == [flag: 83, hide_window: false]
        :ok
      end)

      reject(&Broadcast.to_player/2)

      assert Dsl.navigateto(ctx, "ignored", 91, 92, 83, false, 1_234) == ctx
    end

    test "uses a map-only target when both coordinates are zero" do
      ctx = %{build_ctx() | session_pid: self()}

      expect(PlayerSession, :start_navigation, fn pid, target, opts ->
        assert pid == ctx.session_pid
        assert target == {:map, "einbroch"}
        assert opts == [flag: 0, hide_window: false]
        :ok
      end)

      reject(&Broadcast.to_player/2)

      assert Dsl.navigateto(ctx, "einbroch", 0, 0, 0, false, 0) == ctx
    end

    test "is a no-op on a detached ctx (no player to send to)" do
      reject(&Broadcast.to_player/2)
      reject(&PlayerSession.start_navigation/3)
      ctx = %{build_ctx() | char_id: nil}
      assert Dsl.navigateto(ctx, "einbroch", 267, 268, 0, true, 0) == ctx
    end

    test "short-circuits on an already-halted ctx" do
      reject(&Broadcast.to_player/2)
      reject(&PlayerSession.start_navigation/3)
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.navigateto(ctx, "einbroch", 267, 268, 0, true, 0) == ctx
    end
  end

  test "getbrokenid skips a hatched egg" do
    ctx =
      build_ctx(
        inventory: %{
          3 => %InventoryItem{nameid: 1101, attribute: 1, card0: 256},
          7 => %InventoryItem{nameid: 2301, attribute: 1}
        }
      )

    assert Dsl.getbrokenid(ctx, 1) == 2301
    assert Dsl.getbrokenid(ctx, 2) == 0
  end

  describe "getbrokenid/2" do
    test "returns the nth broken item id in slot order" do
      inventory = %{
        0 => %InventoryItem{nameid: 1201, amount: 1, attribute: 0},
        1 => %InventoryItem{nameid: 1101, amount: 1, attribute: 1},
        3 => %InventoryItem{nameid: 2301, amount: 1, attribute: 1}
      }

      ctx = build_ctx(inventory: inventory)

      assert Dsl.getbrokenid(ctx, 1) == 1101
      assert Dsl.getbrokenid(ctx, 2) == 2301
      assert Dsl.getbrokenid(ctx, 3) == 0
    end

    test "returns 0 when nothing is broken and for a non-positive index" do
      ctx = build_ctx(inventory: %{0 => %InventoryItem{nameid: 1201, amount: 1, attribute: 0}})

      assert Dsl.getbrokenid(ctx, 1) == 0
      assert Dsl.getbrokenid(ctx, 0) == 0
      assert Dsl.getbrokenid(ctx, -1) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}

      assert {:script_end, %{status: {:error, :no_player}}} = catch_throw(Dsl.getbrokenid(ctx, 1))
    end
  end

  describe "getmapusers/2" do
    test "returns the connected-player count for a known map" do
      stub(MapCache, :exists?, fn "morocc" -> true end)
      expect(SpatialIndex, :count_players_on_map, fn "morocc" -> 12 end)

      assert Dsl.getmapusers(build_ctx(), "morocc") == 12
    end

    test "returns -1 for an unknown map" do
      stub(MapCache, :exists?, fn "nope" -> false end)
      reject(&SpatialIndex.count_players_on_map/1)

      assert Dsl.getmapusers(build_ctx(), "nope") == -1
    end
  end

  describe "getareausers/6" do
    test "counts the players inside the rectangle of a known map" do
      stub(MapCache, :exists?, fn "morocc" -> true end)
      expect(SpatialIndex, :get_players_in_area, fn "morocc", 10, 20, 30, 40 -> [1, 2, 3] end)

      assert Dsl.getareausers(build_ctx(), "morocc", 10, 20, 30, 40) == 3
    end

    test "returns -1 for an unknown map" do
      stub(MapCache, :exists?, fn "nope" -> false end)
      reject(&SpatialIndex.get_players_in_area/5)

      assert Dsl.getareausers(build_ctx(), "nope", 0, 0, 1, 1) == -1
    end
  end

  describe "party_leader?" do
    test "returns 1 when the player leads their own party" do
      ctx = build_ctx()

      stub(PartyManager, :get, fn 7 ->
        {:ok,
         %PartyState{
           party_id: 7,
           name: "p",
           leader_char_id: 1,
           exp_share: false,
           item_pickup_share: false
         }}
      end)

      assert Dsl.party_leader?(%{ctx | game_state: %{ctx.game_state | party_id: 7}}) == 1
    end

    test "returns 0 when the player is not the leader" do
      ctx = build_ctx()

      stub(PartyManager, :get, fn 7 ->
        {:ok,
         %PartyState{
           party_id: 7,
           name: "p",
           leader_char_id: 99,
           exp_share: false,
           item_pickup_share: false
         }}
      end)

      assert Dsl.party_leader?(%{ctx | game_state: %{ctx.game_state | party_id: 7}}) == 0
    end

    test "returns 0 for an unknown party id" do
      stub(PartyManager, :get, fn 999 -> {:error, :not_found} end)

      assert Dsl.party_leader?(build_ctx(), 999) == 0
    end

    test "returns 0 when the player has no party" do
      stub(PartyManager, :get, fn 0 -> {:error, :not_found} end)

      assert Dsl.party_leader?(build_ctx()) == 0
    end

    @tag :capture_log
    test "ends the script on a detached ctx" do
      ctx = %{build_ctx() | game_state: nil}

      assert {:script_end, %{status: {:error, :no_player}}} = catch_throw(Dsl.party_leader?(ctx))

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.party_leader?(ctx, 7))
    end
  end

  describe "getpartymember/2,3" do
    setup :setup_ets_tables

    setup do
      stub(PartyManager, :get, fn
        7 ->
          {:ok,
           %PartyState{
             party_id: 7,
             name: "p",
             leader_char_id: 1,
             exp_share: false,
             item_pickup_share: false,
             members: %{
               2 => PartyMember.new(2, "Bob", 12, false),
               1 => PartyMember.new(1, "Alice", 10, true)
             }
           }}

        other ->
          {:error, {:not_found, other}}
      end)

      :ok
    end

    test "publishes the member names and count and returns the count" do
      {ctx, count} = Dsl.getpartymember(build_ctx(), 7)

      assert count == 2
      assert Dsl.get_server_temp_var(ctx, "partymembercount") == 2
      assert Dsl.get_server_temp_var(ctx, "partymembername$") == ["Alice", "Bob"]
      assert Dsl.get_server_temp_var(ctx, "partymembercid", nil) == nil
    end

    test "type 1 publishes the character ids instead of the names" do
      {ctx, count} = Dsl.getpartymember(build_ctx(), 7, :char_id)

      assert count == 2
      assert Dsl.get_server_temp_var(ctx, "partymembercid") == [1, 2]
    end

    test "an unknown party sets the count to 0 and leaves the array untouched" do
      {ctx, _count} = Dsl.getpartymember(build_ctx(), 7)
      assert Dsl.get_server_temp_var(ctx, "partymembername$") == ["Alice", "Bob"]

      {ctx, count} = Dsl.getpartymember(ctx, 999)

      assert count == 0
      assert Dsl.get_server_temp_var(ctx, "partymembercount") == 0
      assert Dsl.get_server_temp_var(ctx, "partymembername$") == ["Alice", "Bob"]
    end
  end

  describe "getpartymember/4" do
    setup :setup_ets_tables

    setup do
      members = [
        build(:party_member, char_id: 2, account_id: 202, name: "Bob"),
        build(:party_member, char_id: 1, account_id: 201, name: "Alice")
      ]

      stub(PartyManager, :get, fn
        7 -> {:ok, build(:party_state, party_id: 7, members: members)}
        other -> {:error, {:not_found, other}}
      end)

      :ok
    end

    test "writes the account ids into the named array from element 0 and keeps later elements" do
      ctx = Dsl.set_local(build_ctx(), :aids, [9, 9, 9])

      {ctx, count} = Dsl.getpartymember(ctx, 7, :account_id, ".@aids")

      assert count == 2
      assert Dsl.get_local(ctx, :aids) == [201, 202, 9]
      assert Dsl.get_server_temp_var(ctx, "partymembercount") == 2
    end

    test "the self-array form also keeps the elements past the member count" do
      ctx = Dsl.set_server_temp_var(build_ctx(), "partymemberaid", [7, 8, 9])

      {ctx, 2} = Dsl.getpartymember(ctx, 7, :account_id)

      assert Dsl.get_server_temp_var(ctx, "partymemberaid") == [201, 202, 9]
    end

    test "names into a number array fail without writing or counting" do
      ctx = Dsl.set_server_temp_var(build_ctx(), "partymembercount", 5)

      {ctx, 0} =
        with_log(fn -> Dsl.getpartymember(ctx, 7, :name, ".@names") end) |> elem(0)

      assert [{:getpartymember, {:not_string_array, ".@names"}}] = ctx.failures
      assert Dsl.get_local(ctx, :names, nil) == nil
      assert Dsl.get_server_temp_var(ctx, "partymembercount") == 5
    end

    test "a player-scoped array with no player attached fails" do
      ctx = %{build_ctx() | game_state: nil}

      {ctx, 0} = with_log(fn -> Dsl.getpartymember(ctx, 7, :char_id, "@cids") end) |> elem(0)

      assert [{:getpartymember, {:no_player, "@cids"}}] = ctx.failures
    end

    test "an unknown party counts 0 without checking the array" do
      {ctx, 0} = Dsl.getpartymember(build_ctx(), 999, :name, ".@names")

      assert ctx.failures == []
      assert Dsl.get_local(ctx, :names, nil) == nil
      assert Dsl.get_server_temp_var(ctx, "partymembercount") == 0
    end
  end

  describe "convertpcinfo/3" do
    setup :setup_ets_tables

    setup do
      name = "Alice#{System.unique_integer([:positive])}"
      player = build(:player_state, character_name: name, account_id: 2_000_001)
      :ok = UnitRegistry.register_player(player, self())
      {:ok, _entry} = Directory.register(player)
      %{player: player}
    end

    test "finds an online player by name, ignoring case", %{player: player} do
      assert Dsl.convertpcinfo(build_ctx(), String.downcase(player.character_name), 1) ==
               player.character_id

      assert Dsl.convertpcinfo(build_ctx(), String.upcase(player.character_name), 2) ==
               player.account_id
    end

    test "finds an online player by account id or character id", %{player: player} do
      assert Dsl.convertpcinfo(build_ctx(), player.account_id, 0) == player.character_name
      assert Dsl.convertpcinfo(build_ctx(), player.character_id, 0) == player.character_name
    end

    test "an offline player gives an empty name or 0", %{player: player} do
      offline = player.account_id + 1

      assert Dsl.convertpcinfo(build_ctx(), offline, 0) == ""
      assert Dsl.convertpcinfo(build_ctx(), "Nobody", 1) == 0
      assert Dsl.convertpcinfo(build_ctx(), 0, 2) == 0
    end

    test "an identity its ended session left listed is offline by name, account id and character id" do
      id = 3_000_000 + System.unique_integer([:positive])
      account = id + 1_000_000_000

      gone =
        build(:player_state, character_id: id, account_id: account, character_name: "Gone#{id}")

      {:ok, _entry} = Directory.register(gone)
      assert {:ok, _identity} = Directory.by_name(gone.character_name)

      for lookup <- [gone.character_name, gone.account_id, gone.character_id] do
        assert Dsl.convertpcinfo(build_ctx(), lookup, 0) == ""
        assert Dsl.convertpcinfo(build_ctx(), lookup, 1) == 0
        assert Dsl.convertpcinfo(build_ctx(), lookup, 2) == 0
      end
    end

    test "an unknown type ends the script", %{player: player} do
      assert {:script_end, %Ctx{status: {:error, _}}} =
               catch_throw(Dsl.convertpcinfo(build_ctx(), player.account_id, 3))
    end
  end

  describe "getmapxy/2" do
    test "reads the attached player's map and coordinates" do
      ctx = build_ctx()
      ctx = %{ctx | game_state: %{ctx.game_state | map_name: "morocc", x: 12, y: 34}}

      assert Dsl.getmapxy(ctx, :player) == {"morocc", 12, 34}
    end

    test "reads the running NPC's map and coordinates" do
      stub(NpcRegistry, :current_for_unit, fn 7777 ->
        {:ok, {__MODULE__, %{map: "payg_cas01", x: 87, y: 35}}}
      end)

      assert Dsl.getmapxy(%{build_ctx() | npc_gid: 7777}, :npc) == {"payg_cas01", 87, 35}
    end

    test "reads a named NPC's position and returns :error when it does not resolve" do
      placement = %Aesir.ZoneServer.Npc.Placement{
        map: "prontera",
        x: 1,
        y: 2,
        unique_name: "Lospii#prt",
        sprite: 85,
        gid: 7778
      }

      stub(NpcRegistry, :current_for_unit, fn 7778 -> {:ok, {__MODULE__, placement}} end)

      stub(NpcRegistry, :by_name, fn
        "Lospii#prt" -> [{__MODULE__, placement}]
        _other -> []
      end)

      assert Dsl.getmapxy(build_ctx(), :npc, "Lospii#prt") == {"prontera", 1, 2}
      assert Dsl.getmapxy(build_ctx(), :npc, "Nobody") == :error
    end

    @tag :capture_log
    test "ends the script when the requested unit is not attached" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.getmapxy(build_ctx(), :npc))

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.getmapxy(%{build_ctx() | game_state: nil}, :player))
    end
  end

  describe "getnpcid/1" do
    test "returns the running NPC's gid" do
      ctx = %{build_ctx() | npc_gid: 7777}
      assert Dsl.getnpcid(ctx) == 7777
    end

    test "returns 0 when there is no npc_gid" do
      assert Dsl.getnpcid(build_ctx()) == 0
    end
  end

  describe "playerattached/1" do
    test "returns the attached player's account id" do
      assert Dsl.playerattached(build_ctx()) == 100
    end

    test "returns 0 on a detached ctx" do
      ctx = %{build_ctx() | account_id: nil}
      assert Dsl.playerattached(ctx) == 0
    end
  end

  describe "checkweight/2" do
    setup do
      stub(ItemManagement, :get_item_by_id, fn
        501 ->
          {:ok, struct(Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition, id: 501, weight: 0)}

        _ ->
          {:error, :item_not_found}
      end)

      :ok
    end

    @tag :capture_log
    test "fails the command and reads 0 for an unknown item or an amount below 1" do
      stub(Weight, :would_exceed?, fn _inv, _stats, _added -> false end)

      unknown = Dsl.checkweight(build_ctx(), [{999_999, 1}])
      assert unknown == 0

      assert 0 == Dsl.checkweight(build_ctx(), [{501, 0}])
    end

    test "returns 1 when the items fit under weight and there is a free slot" do
      stub(Weight, :would_exceed?, fn _inv, _stats, _added -> false end)

      assert Dsl.checkweight(build_ctx(), [{501, 5}]) == 1
    end

    test "returns 0 when the combined weight would exceed the limit" do
      stub(Weight, :would_exceed?, fn _inv, _stats, _added -> true end)

      assert Dsl.checkweight(build_ctx(), [{501, 5}]) == 0
    end

    test "returns 0 when there are not enough free inventory slots" do
      stub(Weight, :would_exceed?, fn _inv, _stats, _added -> false end)
      stub(Inventory, :capacity, fn -> 0 end)

      assert Dsl.checkweight(build_ctx(), [{501, 1}]) == 0
    end
  end

  describe "emotion/2" do
    test "shows the emote over the npc and returns ctx unchanged" do
      test_pid = self()

      expect(Emote, :show, fn {:npc, 42}, :money ->
        send(test_pid, :shown)
        :ok
      end)

      ctx = %{build_ctx() | npc_gid: 42}

      assert Dsl.emotion(ctx, :money) == ctx
      assert_received :shown
    end

    test "is a no-op when npc_gid is nil" do
      ctx = build_ctx()
      assert ctx.npc_gid == nil
      assert Dsl.emotion(ctx, :money) == ctx
    end

    test "is a no-op on an errored ctx" do
      ctx = %{build_ctx() | npc_gid: 42, status: {:error, :boom}}
      assert Dsl.emotion(ctx, :money) == ctx
    end

    @tag :capture_log
    test "a numeric id outside the reference's emotions fails the command and shows nothing" do
      reject(&Emote.show/2)
      ctx = %{build_ctx() | npc_gid: 42}

      assert %Ctx{failures: [{:emotion, {:unknown_emotion, 88}}]} = Dsl.emotion(ctx, 88)
      assert %Ctx{failures: [{:emotion, {:unknown_emotion, -1}}]} = Dsl.emotion(ctx, -1, 2_000)
    end
  end

  describe "emotion/3" do
    test "shows the emote over the unit that owns the target id" do
      test_pid = self()

      stub(UnitRegistry, :unit_type_for, fn 2_000 -> {:ok, :player} end)

      expect(Emote, :show, fn {:player, 2_000}, :delight ->
        send(test_pid, :shown)
        :ok
      end)

      ctx = build_ctx()

      assert Dsl.emotion(ctx, :delight, 2_000) == ctx
      assert_received :shown
    end

    test "treats an id that no registered unit owns as an NPC placement" do
      test_pid = self()

      stub(UnitRegistry, :unit_type_for, fn 4_000 -> {:error, :not_found} end)

      expect(Emote, :show, fn {:npc, 4_000}, :fret ->
        send(test_pid, :shown)
        :ok
      end)

      ctx = build_ctx()

      assert Dsl.emotion(ctx, :fret, 4_000) == ctx
      assert_received :shown
    end

    test "is a no-op on an errored ctx" do
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.emotion(ctx, :fret, 4_000) == ctx
    end
  end

  describe "sc_end/2" do
    test "removes the status and returns ctx unchanged" do
      test_pid = self()

      expect(StatusInterpreter, :remove_status_with_events, fn :player, 1, :sc_poison, [] ->
        send(test_pid, :removed)
        {:ok, [{:sc_poison, :removed}]}
      end)

      ctx = build_ctx()

      assert Dsl.sc_end(ctx, :sc_poison) == ctx
      assert_received :removed
    end
  end

  describe "cure/2" do
    test "removes the status and returns ctx unchanged" do
      test_pid = self()

      expect(StatusInterpreter, :remove_status_with_events, fn :player, 1, :sc_poison, [] ->
        send(test_pid, :removed)
        {:ok, [{:sc_poison, :removed}]}
      end)

      ctx = build_ctx()

      assert Dsl.cure(ctx, :sc_poison) == ctx
      assert_received :removed
    end
  end

  describe "warp/2" do
    test "relocates the player on success" do
      relocated = %{build_game_state() | map_name: "prontera", x: 150, y: 100}

      expect(WarpHandler, :warp, fn _session, "prontera", 150, 100 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warp(warp_ctx(), {"prontera", 150, 100})

      assert ctx.status == :ok
      assert Dsl.position(ctx) == {150, 100, "prontera"}
    end

    @tag :capture_log
    test "fails the command, goes on and leaves position unchanged when the warp fails" do
      stub(WarpHandler, :warp, fn session, _map, _x, _y -> {:error, :map_not_found, session} end)

      ctx = warp_ctx()
      result = Dsl.warp(ctx, {"prontera", 150, 100})

      assert result.status == :ok
      assert result.failures == [{:warp, :map_not_found}]
      assert Dsl.position(result) == Dsl.position(ctx)
    end
  end

  describe "warp/2 :random" do
    test "relocates the player to a random walkable cell on the current map" do
      relocated = %{build_game_state() | map_name: "prontera", x: 33, y: 44}

      expect(Cell, :random_traversable, fn "prontera" -> {:ok, {33, 44}} end)

      expect(WarpHandler, :warp, fn _session, "prontera", 33, 44 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warp(warp_ctx(), :random)

      assert ctx.status == :ok
      assert Dsl.position(ctx) == {33, 44, "prontera"}
    end

    @tag :capture_log
    test "fails the command and goes on when no walkable cell can be resolved" do
      stub(Cell, :random_traversable, fn _map -> {:error, :not_found} end)

      result = Dsl.warp(warp_ctx(), :random)

      assert result.status == :ok
      assert result.failures == [{:warp, :not_found}]
    end

    test "halts immediately when already in an error state" do
      ctx = %{build_ctx() | status: {:error, :boom}}

      assert Dsl.warp(ctx, :random) == ctx
    end
  end

  describe "warp/2 :save_point" do
    test "relocates the player to their save point" do
      game_state = %{build_game_state() | save_map: "izlude", save_x: 90, save_y: 105}
      relocated = %{game_state | map_name: "izlude", x: 90, y: 105}

      expect(WarpHandler, :warp, fn _session, "izlude", 90, 105 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warp(%{warp_ctx() | game_state: game_state}, :save_point)

      assert ctx.status == :ok
      assert Dsl.position(ctx) == {90, 105, "izlude"}
    end

    @tag :capture_log
    test "fails the command, goes on and leaves position unchanged when the warp fails" do
      stub(WarpHandler, :warp, fn session, _map, _x, _y -> {:error, :map_not_found, session} end)

      game_state = %{build_game_state() | save_map: "izlude", save_x: 90, save_y: 105}
      ctx = %{warp_ctx() | game_state: game_state}

      result = Dsl.warp(ctx, :save_point)

      assert result.status == :ok
      assert result.failures == [{:warp, :map_not_found}]
      assert Dsl.position(result) == Dsl.position(ctx)
    end

    test "halts immediately when already in an error state" do
      ctx = %{build_ctx() | status: {:error, :boom}}

      assert Dsl.warp(ctx, :save_point) == ctx
    end
  end

  describe "warp/4 runtime special targets" do
    test "a \"Random\" map name warps to a random cell, ignoring the coordinates" do
      relocated = %{build_game_state() | map_name: "prontera", x: 33, y: 44}

      expect(Cell, :random_traversable, fn "prontera" -> {:ok, {33, 44}} end)

      expect(WarpHandler, :warp, fn _session, "prontera", 33, 44 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warp(warp_ctx(), "Random", 85, 107)

      assert ctx.status == :ok
      assert Dsl.position(ctx) == {33, 44, "prontera"}
    end

    test "\"SavePoint\" and \"Save\" map names warp to the save point" do
      game_state = %{build_game_state() | save_map: "izlude", save_x: 90, save_y: 105}
      relocated = %{game_state | map_name: "izlude", x: 90, y: 105}

      stub(WarpHandler, :warp, fn _session, "izlude", 90, 105 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = %{warp_ctx() | game_state: game_state}

      for target <- ["SavePoint", "Save"] do
        assert Dsl.position(Dsl.warp(ctx, target, 85, 107)) == {90, 105, "izlude"}
      end
    end

    test "an ordinary runtime map name warps to the given cell" do
      relocated = %{build_game_state() | map_name: "int_land", x: 85, y: 107}

      expect(WarpHandler, :warp, fn _session, "int_land", 85, 107 ->
        {:ok, %{game_state: relocated}}
      end)

      assert Dsl.position(Dsl.warp(warp_ctx(), "int_land", 85, 107)) == {85, 107, "int_land"}
    end
  end

  describe "areawarp/9" do
    test "warps every online player in the rectangle to the destination point" do
      test_pid = self()

      expect(SpatialIndex, :get_players_in_area, fn "que_god02", 15, 125, 185, 131 ->
        [10_001, 10_002]
      end)

      stub(UnitRegistry, :get_player_pid, fn _ -> {:ok, test_pid} end)

      stub(PlayerSession, :warp, fn _pid, map, x, y ->
        send(test_pid, {:warped, map, x, y})
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.areawarp(ctx, "que_god02", 15, 125, 185, 131, "geffen", 120, 100) == ctx
      assert_received {:warped, "geffen", 120, 100}
      assert_received {:warped, "geffen", 120, 100}
    end

    test "skips players without a live session" do
      expect(SpatialIndex, :get_players_in_area, fn "m", 0, 0, 10, 10 -> [101] end)
      expect(UnitRegistry, :get_player_pid, fn 101 -> {:error, :not_found} end)
      reject(&PlayerSession.warp/4)

      ctx = build_ctx()
      assert Dsl.areawarp(ctx, "m", 0, 0, 10, 10, "geffen", 1, 1) == ctx
    end

    test "short-circuits on an already-halted ctx" do
      reject(&SpatialIndex.get_players_in_area/5)
      ctx = %{build_ctx() | status: {:error, :boom}}
      assert Dsl.areawarp(ctx, "m", 0, 0, 10, 10, "geffen", 1, 1) == ctx
    end
  end

  describe "areawarp/11" do
    test "relocates each player to a random cell in the destination rectangle" do
      test_pid = self()

      expect(SpatialIndex, :get_players_in_area, fn "m", 0, 0, 10, 10 -> [101] end)
      expect(UnitRegistry, :get_player_pid, fn _ -> {:ok, test_pid} end)

      expect(PlayerSession, :warp, fn _pid, map, x, y ->
        send(test_pid, {:warped, map, x, y})
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.areawarp(ctx, "m", 0, 0, 10, 10, "geffen", 5, 5, 8, 9) == ctx
      assert_received {:warped, "geffen", x, y}
      assert x in 5..8
      assert y in 5..9
    end
  end

  describe "mapwarp/5 and mapwarp/7" do
    test "warps every online player from the source map" do
      test_pid = self()

      expect(SpatialIndex, :get_players_on_map, fn "que_avan01" -> [101, 102] end)
      stub(UnitRegistry, :get_unit, fn :player, _ -> {:ok, {PlayerState, %{}, test_pid}} end)

      expect(PlayerSession, :warp, 2, fn pid, map, x, y ->
        send(test_pid, {:warped, pid, map, x, y})
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.mapwarp(ctx, "que_avan01", "eclage", 265, 275) == ctx
      assert_received {:warped, ^test_pid, "eclage", 265, 275}
      assert_received {:warped, ^test_pid, "eclage", 265, 275}
    end

    test "filters by guild when type is 1" do
      test_pid = self()

      expect(SpatialIndex, :get_players_on_map, fn "guild_map" -> [101, 102] end)

      stub(UnitRegistry, :get_unit, fn
        :player, 101 -> {:ok, {PlayerState, %{guild_id: 63}, test_pid}}
        :player, 102 -> {:ok, {PlayerState, %{guild_id: 64}, test_pid}}
      end)

      expect(PlayerSession, :warp, fn pid, "exit", 10, 20 ->
        send(test_pid, {:warped, pid})
        :ok
      end)

      assert %Ctx{} = Dsl.mapwarp(build_ctx(), "guild_map", "exit", 10, 20, 1, 63)
      assert_received {:warped, ^test_pid}
    end

    test "uses a random destination per player when coordinates are zero" do
      test_pid = self()

      expect(SpatialIndex, :get_players_on_map, fn "source" -> [101] end)
      expect(UnitRegistry, :get_unit, fn :player, 101 -> {:ok, {PlayerState, %{}, test_pid}} end)
      expect(Cell, :random_traversable, fn "destination" -> {:ok, {33, 44}} end)

      expect(PlayerSession, :warp, fn pid, "destination", 33, 44 ->
        send(test_pid, {:warped, pid})
        :ok
      end)

      assert %Ctx{} = Dsl.mapwarp(build_ctx(), "source", "destination", 0, 0)
      assert_received {:warped, ^test_pid}
    end
  end

  describe "warpchar/4" do
    test "three-arg form delegates to warp on the attached player" do
      relocated = %{build_game_state() | map_name: "prontera", x: 20, y: 145}

      expect(WarpHandler, :warp, fn _session, "in_moc_16", 20, 145 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warpchar(warp_ctx(), "in_moc_16", 20, 145)
      assert Dsl.position(ctx) == {20, 145, "prontera"}
    end

    test "four-arg form with the attached char id delegates to warp" do
      relocated = %{build_game_state() | map_name: "prontera", x: 20, y: 145}

      expect(WarpHandler, :warp, fn _session, "in_moc_16", 20, 145 ->
        {:ok, %{game_state: relocated}}
      end)

      ctx = Dsl.warpchar(warp_ctx(), "in_moc_16", 20, 145, 1)
      assert Dsl.position(ctx) == {20, 145, "prontera"}
    end

    test "four-arg form with another char id casts to that session" do
      test_pid = self()

      expect(UnitRegistry, :get_unit, fn :player, 999 ->
        {:ok, {PlayerState, build(:player_state, character_id: 999), test_pid}}
      end)

      expect(PlayerSession, :warp, fn pid, map, x, y ->
        send(test_pid, {:warped, pid, map, x, y})
        :ok
      end)

      ctx = build_ctx()
      assert Dsl.warpchar(ctx, "in_moc_16", 20, 145, 999) == ctx
      assert_received {:warped, ^test_pid, "in_moc_16", 20, 145}
    end

    test "offline target no-ops" do
      reject(&PlayerSession.warp/4)

      ctx = build_ctx()
      offline = System.unique_integer([:positive])
      assert Dsl.warpchar(ctx, "in_moc_16", 20, 145, offline) == ctx
    end
  end

  describe "produce/2" do
    test "an item script stages the production list for its session" do
      ctx = %{build_ctx() | session_pid: nil, source: {:item, 613}}

      assert Dsl.produce(ctx, 1).session_effects == [{:produce, 1}]
    end

    @tag :capture_log
    test "any other source fails the command and the script goes on" do
      result = Dsl.produce(%{build_ctx() | session_pid: self()}, 1)

      assert result.status == :ok
      assert result.failures == [{:produce, :unsupported_source}]
    end
  end

  describe "itemskill/3" do
    test "stages a skill by id and folds the owner's current state" do
      staged_state = %{build_game_state() | action_state: :moving}
      ctx = %{build_ctx() | session_pid: self()}

      expect(PlayerSession, :script_apply, fn pid, {:stage_item_skill, 14, 5, false} ->
        assert pid == self()
        {:ok, staged_state}
      end)

      result = Dsl.itemskill(ctx, 14, level: 5)
      assert result.status == :ok
      assert result.game_state == staged_state
    end

    @tag :capture_log
    test "fails the command and goes on when the owner rejects staging" do
      ctx = %{build_ctx() | session_pid: self()}

      stub(PlayerSession, :script_apply, fn _pid, {:stage_item_skill, 14, 1, false} ->
        {:error, :invalid_level}
      end)

      result = Dsl.itemskill(ctx, 14, [])

      assert result.status == :ok
      assert result.failures == [{:stage_item_skill, :invalid_level}]
    end

    test "the third itemskill argument retains the skill's requirement recipe" do
      ctx = %{build_ctx() | session_pid: self()}

      expect(PlayerSession, :script_apply, fn _pid, {:stage_item_skill, 14, 1, true} ->
        {:ok, ctx.game_state}
      end)

      assert %{status: :ok} = Dsl.itemskill(ctx, 14, keep_requirement: true)
    end

    test "staging does not execute a player or restricted cast" do
      ctx = %{build_ctx() | session_pid: self()}
      reject(&SkillInterpreter.cast/4)
      reject(&SkillInterpreter.item_cast/4)

      expect(PlayerSession, :script_apply, fn _pid, {:stage_item_skill, 14, 1, false} ->
        {:ok, ctx.game_state}
      end)

      assert %{status: :ok} = Dsl.itemskill(ctx, 14, [])
    end
  end

  describe "unitskilluseid/3" do
    test "an item script stages the cast for the item handler" do
      ctx = build_ctx()

      result = Dsl.unitskilluseid(ctx, 10_015, level: 2)

      assert result.status == :ok
      assert result.game_state == ctx.game_state
      assert result.session_effects == [{:unit_skill_use, 10_015, 2}]
    end

    test "a live script routes the cast through the session" do
      ctx = %{build_ctx() | session_pid: self()}
      started = %{ctx.game_state | action_state: :casting}

      expect(PlayerSession, :script_apply, fn pid, {:unitskilluseid, 10_015, 2} ->
        assert pid == self()
        {:ok, started}
      end)

      result = Dsl.unitskilluseid(ctx, 10_015, level: 2)

      assert result.status == :ok
      assert result.game_state == started
    end

    test "fails the command and goes on when the owner rejects the cast" do
      ctx = %{build_ctx() | session_pid: self()}

      stub(PlayerSession, :script_apply, fn _pid, {:unitskilluseid, 10_015, 1} ->
        {:error, :skill_not_learned}
      end)

      result = Dsl.unitskilluseid(ctx, 10_015, [])

      assert result.status == :ok
      assert result.failures == [{:unitskilluseid, :skill_not_learned}]
    end

    @tag :capture_log
    test "fails the command and goes on in a detached context" do
      assert Dsl.unitskilluseid(Ctx.detached(DetachedNpc, 1), 10_015, []).failures ==
               [{:unitskilluseid, :no_player}]
    end
  end

  describe "reads" do
    test "class/1 returns the job atom" do
      assert Dsl.class(build_ctx()) == :novice
    end

    test "hp/1, sp/1, max_hp/1 return current values" do
      ctx = build_ctx(hp: 123, sp: 45)

      assert Dsl.hp(ctx) == 123
      assert Dsl.sp(ctx) == 45
      assert Dsl.max_hp(ctx) == 500
    end

    test "base_level/1 and job_level/1 read progression" do
      ctx = build_ctx()

      assert Dsl.base_level(ctx) == 10
      assert Dsl.job_level(ctx) == 3
    end

    test "sex/1 returns rAthena's Sex: 1 male, 0 female" do
      assert Dsl.sex(build_ctx(sex: "M")) == 1
      assert Dsl.sex(build_ctx(sex: "F")) == 0
    end

    test "position/1 returns {x, y, map_name}" do
      assert Dsl.position(build_ctx()) == {50, 50, "prontera"}
    end

    test "is_equipped/2 returns 1 only for an equipped item id" do
      ctx = build_ctx(inventory: %{0 => %InventoryItem{nameid: 1201, equip: 2}})

      assert Dsl.is_equipped(ctx, 1201) == 1
      assert Dsl.is_equipped(ctx, 9999) == 0
    end

    test "is_equipped/2 returns 0 for a carried-but-not-equipped item" do
      ctx = build_ctx(inventory: %{0 => %InventoryItem{nameid: 1201, equip: 0}})

      assert Dsl.is_equipped(ctx, 1201) == 0
    end

    test "getequipid/2 returns the item id worn in the given EQI slot" do
      ctx =
        build_ctx(
          inventory: %{
            0 => %InventoryItem{nameid: 2301, equip: 0x10},
            1 => %InventoryItem{nameid: 5170, equip: 0x100},
            2 => %InventoryItem{nameid: 1201, equip: 0}
          }
        )

      assert Dsl.getequipid(ctx, 7) == 2301
      assert Dsl.getequipid(ctx, 6) == 5170
    end

    test "getequipid/2 returns -1 for an empty slot or an unknown slot index" do
      ctx = build_ctx(inventory: %{0 => %InventoryItem{nameid: 2301, equip: 0x10}})

      assert Dsl.getequipid(ctx, 6) == -1
      assert Dsl.getequipid(ctx, 99) == -1
    end

    test "getequipcardid/3 returns each card value from the equipped item" do
      ctx =
        build_ctx(
          inventory: %{
            0 => %InventoryItem{
              nameid: 2301,
              equip: 0x10,
              card0: 4001,
              card1: 255,
              card2: 254,
              card3: -255
            }
          }
        )

      assert Dsl.getequipcardid(ctx, 7, 0) == 4001
      assert Dsl.getequipcardid(ctx, 7, 1) == 255
      assert Dsl.getequipcardid(ctx, 7, 2) == 254
      assert Dsl.getequipcardid(ctx, 7, 3) == -255
    end

    test "getequipcardid/3 returns 0 for empty, unknown, or invalid slots" do
      ctx = build_ctx(inventory: %{0 => %InventoryItem{nameid: 2301, equip: 0x10, card0: 4001}})

      assert Dsl.getequipcardid(ctx, 6, 0) == 0
      assert Dsl.getequipcardid(ctx, 99, 0) == 0
      assert Dsl.getequipcardid(ctx, 7, -1) == 0
      assert Dsl.getequipcardid(ctx, 7, 4) == 0
    end

    test "num_suffix/2 appends the English ordinal suffix (matching rAthena)" do
      ctx = build_ctx()

      assert Dsl.num_suffix(ctx, 1) == "1st"
      assert Dsl.num_suffix(ctx, 2) == "2nd"
      assert Dsl.num_suffix(ctx, 3) == "3rd"
      assert Dsl.num_suffix(ctx, 4) == "4th"
      assert Dsl.num_suffix(ctx, 11) == "11th"
      assert Dsl.num_suffix(ctx, 12) == "12th"
      assert Dsl.num_suffix(ctx, 13) == "13th"
      assert Dsl.num_suffix(ctx, 21) == "21st"
      assert Dsl.num_suffix(ctx, 22) == "22nd"
      assert Dsl.num_suffix(ctx, 23) == "23rd"
    end

    test "insert_comma/2 groups digits in threes (matching rAthena F_InsertComma)" do
      ctx = build_ctx()

      assert Dsl.insert_comma(ctx, 1) == "1"
      assert Dsl.insert_comma(ctx, 100) == "100"
      assert Dsl.insert_comma(ctx, 1000) == "1,000"
      assert Dsl.insert_comma(ctx, 10_000) == "10,000"
      assert Dsl.insert_comma(ctx, 1_000_000) == "1,000,000"
      assert Dsl.insert_comma(ctx, 1_234_567) == "1,234,567"
      assert Dsl.insert_comma(ctx, -1000) == "-1,000"
    end
  end

  describe "summon_mob/2 with a negative id (a random group)" do
    test "draws every instance from the group `-1 - id`" do
      test_pid = self()

      stub(Coordinator, :summon_mob, fn _map, mob_id, _x, _y, _opts ->
        send(test_pid, {:summoned, mob_id})
        {:ok, 1}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: -1, amount: 3)

      assert ctx.status == :ok
      for _ <- 1..3, do: assert_received({:summoned, mob_id} when mob_id > 0)
      refute_received {:summoned, _}
    end

    test "an unknown group spawns nothing and the script goes on" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        flunk("an unknown group must not spawn")
      end)

      assert %{status: :ok} = Dsl.summon_mob(build_ctx(), mob_id: -99)
    end

    test "a group summon carries the Dead Branch mode while dead_branch_active is on" do
      test_pid = self()

      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, opts ->
        send(test_pid, {:aggressive, Keyword.get(opts, :aggressive)})
        {:ok, 1}
      end)

      Dsl.summon_mob(build_ctx(), mob_id: -1)
      assert_received {:aggressive, true}

      Dsl.summon_mob(build_ctx(), mob_id: @poring_id)
      assert_received {:aggressive, false}

      stub(Config, :dead_branch_active?, fn -> false end)
      Dsl.summon_mob(build_ctx(), mob_id: -1)
      assert_received {:aggressive, false}
    end
  end

  describe "summon_mob/2 at: :near" do
    test "rolls a free cell next to the player for every instance" do
      test_pid = self()

      expect(Cell, :random_traversable_near, 2, fn "prontera", {50, 50}, 1 -> {51, 49} end)

      expect(Coordinator, :summon_mob, 2, fn "prontera", _mob_id, x, y, _opts ->
        send(test_pid, {:summoned_at, {x, y}})
        {:ok, 1}
      end)

      Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: :near, amount: 2)

      assert_received {:summoned_at, {51, 49}}
      assert_received {:summoned_at, {51, 49}}
    end

    test "without an attached player it picks a random cell" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn "gef_dun00", _mob_id, x, y, _opts ->
        send(test_pid, {:summoned_at, {x, y}})
        {:ok, 1}
      end)

      ctx = Ctx.detached(DetachedNpc, nil)
      Dsl.summon_mob(ctx, mob_id: @poring_id, map: "gef_dun00", at: :near)

      assert_received {:summoned_at, {0, 0}}
    end
  end

  describe "summon_mob/2" do
    test "map: \"this\" spawns on the attached player's map" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn map, _mob_id, x, y, _opts ->
        send(test_pid, {:summoned, map, {x, y}})
        {:ok, 12_345}
      end)

      Dsl.summon_mob(build_ctx(), mob_id: @poring_id, map: "this", at: {150, 100})

      assert_received {:summoned, "prontera", {150, 100}}
    end

    test "map: \"this\" spawns nothing on a detached ctx" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts -> flunk("spawned") end)

      ctx = Dsl.summon_mob(Ctx.detached(DetachedNpc, nil), mob_id: @poring_id, map: "this")

      assert ctx.status == :ok
    end

    test "summons the requested mob on the player's map at the given coords" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn map, mob_id, x, y, _opts ->
        send(test_pid, {:summoned, map, mob_id, {x, y}})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: {150, 100})

      assert ctx.status == :ok
      assert_received {:summoned, "prontera", @poring_id, {150, 100}}
    end

    test "defaults the spawn coords to the player's position" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn _map, _mob_id, x, y, _opts ->
        send(test_pid, {:summoned_at, {x, y}})
        {:ok, 12_345}
      end)

      Dsl.summon_mob(build_ctx(), mob_id: @poring_id)

      assert_received {:summoned_at, {50, 50}}
    end

    test ":map overrides the player's map and defaults :at to :random" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn map, _mob_id, x, y, _opts ->
        send(test_pid, {:summoned, map, {x, y}})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, map: "gef_dun00")

      assert ctx.status == :ok
      assert_received {:summoned, "gef_dun00", {0, 0}}
    end

    test ":amount summons the mob once per count" do
      test_pid = self()

      expect(Coordinator, :summon_mob, 3, fn _map, mob_id, _x, _y, _opts ->
        send(test_pid, {:summoned, mob_id})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: {10, 10}, amount: 3)

      assert ctx.status == :ok
      assert_received {:summoned, @poring_id}
      assert_received {:summoned, @poring_id}
      assert_received {:summoned, @poring_id}
    end

    test "at: :random passes the random-cell sentinel coords" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn _map, _mob_id, x, y, _opts ->
        send(test_pid, {:summoned_at, {x, y}})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: :random)

      assert ctx.status == :ok
      assert_received {:summoned_at, {0, 0}}
    end

    test "spawns nothing and goes on when the target map has no coordinator" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:error, :map_not_found}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, map: "no_such_map")

      assert ctx.status == :ok
      assert ctx.failures == []
    end

    @tag :capture_log
    test "fails the command and goes on for an unknown mob id without summoning" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        flunk("summon_mob should not be called for an unknown mob")
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: 9_999_999, at: {10, 10})

      assert ctx.status == :ok
      assert ctx.failures == [{:monster, :mob_not_found}]
    end

    test "goes on when the spawn fails" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        {:error, :max_children}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: {10, 10})

      assert ctx.status == :ok
    end

    test "returns a halted ctx unchanged without summoning" do
      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        flunk("summon_mob should not be called on a halted ctx")
      end)

      ctx = %{build_ctx() | status: {:error, :already_dead}}

      assert Dsl.summon_mob(ctx, mob_id: @poring_id, at: {10, 10}) == ctx
    end

    test "threads a well-formed :event ref into the coordinator opts" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, opts ->
        send(test_pid, {:summon_opts, opts})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: {10, 10}, event: "Guard::OnDead")

      assert ctx.status == :ok
      assert_received {:summon_opts, opts}
      assert Keyword.get(opts, :event) == "Guard::OnDead"
    end

    test "a malformed :event ref logs a warning and spawns without it" do
      test_pid = self()

      expect(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, opts ->
        send(test_pid, {:summon_opts, opts})
        {:ok, 12_345}
      end)

      log =
        capture_log(fn ->
          ctx =
            Dsl.summon_mob(build_ctx(), mob_id: @poring_id, at: {10, 10}, event: "NoSeparator")

          assert ctx.status == :ok
        end)

      assert log =~ "malformed event ref"
      assert_received {:summon_opts, opts}
      refute Keyword.has_key?(opts, :event)
    end
  end

  describe "summon_mob_area/2" do
    test "summons the mob in the requested rectangle on the player's map" do
      test_pid = self()

      expect(Coordinator, :summon_mob_area, fn map, mob_id, area, _opts ->
        send(test_pid, {:summoned, map, mob_id, area})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob_area(build_ctx(), mob_id: @poring_id, area: {68, 105, 70, 107})

      assert ctx.status == :ok
      assert_received {:summoned, "prontera", @poring_id, {68, 105, 70, 107}}
    end

    test ":map overrides the player's map" do
      test_pid = self()

      expect(Coordinator, :summon_mob_area, fn map, _mob_id, _area, _opts ->
        send(test_pid, {:summoned, map})
        {:ok, 12_345}
      end)

      ctx =
        Dsl.summon_mob_area(build_ctx(), mob_id: @poring_id, map: "gef_dun00", area: {1, 2, 3, 4})

      assert ctx.status == :ok
      assert_received {:summoned, "gef_dun00"}
    end

    test ":amount summons the mob once per count" do
      test_pid = self()

      expect(Coordinator, :summon_mob_area, 3, fn _map, mob_id, _area, _opts ->
        send(test_pid, {:summoned, mob_id})
        {:ok, 12_345}
      end)

      ctx = Dsl.summon_mob_area(build_ctx(), mob_id: @poring_id, area: {1, 2, 3, 4}, amount: 3)

      assert ctx.status == :ok
      assert_received {:summoned, @poring_id}
      assert_received {:summoned, @poring_id}
      assert_received {:summoned, @poring_id}
    end

    test "spawns nothing and goes on when the target map has no coordinator" do
      stub(Coordinator, :summon_mob_area, fn _map, _mob_id, _area, _opts ->
        {:error, :map_not_found}
      end)

      ctx =
        Dsl.summon_mob_area(build_ctx(),
          mob_id: @poring_id,
          map: "no_such_map",
          area: {1, 2, 3, 4}
        )

      assert ctx.status == :ok
      assert ctx.failures == []
    end

    test "fails the command and goes on for an unknown mob id without summoning" do
      stub(Coordinator, :summon_mob_area, fn _map, _mob_id, _area, _opts ->
        flunk("summon_mob_area should not be called for an unknown mob")
      end)

      ctx = Dsl.summon_mob_area(build_ctx(), mob_id: 9_999_999, area: {1, 2, 3, 4})

      assert ctx.status == :ok
      assert ctx.failures == [{:areamonster, :mob_not_found}]
    end

    test "returns a halted ctx unchanged without summoning" do
      stub(Coordinator, :summon_mob_area, fn _map, _mob_id, _area, _opts ->
        flunk("summon_mob_area should not be called on a halted ctx")
      end)

      ctx = %{build_ctx() | status: {:error, :already_dead}}

      assert Dsl.summon_mob_area(ctx, mob_id: @poring_id, area: {1, 2, 3, 4}) == ctx
    end

    test "threads a well-formed :event ref into the coordinator opts" do
      test_pid = self()

      expect(Coordinator, :summon_mob_area, fn _map, _mob_id, _area, opts ->
        send(test_pid, {:summon_opts, opts})
        {:ok, 12_345}
      end)

      ctx =
        Dsl.summon_mob_area(build_ctx(),
          mob_id: @poring_id,
          area: {1, 2, 3, 4},
          event: "Guard::OnDead"
        )

      assert ctx.status == :ok
      assert_received {:summon_opts, opts}
      assert Keyword.get(opts, :event) == "Guard::OnDead"
    end
  end

  describe "summon_random_mob/2" do
    test "summons a valid catalog mob at the player's position" do
      test_pid = self()
      valid_ids = MobManagement.get_all_mobs() |> MapSet.new(& &1.id)

      expect(Coordinator, :summon_mob, fn map, mob_id, x, y, _opts ->
        send(test_pid, {:summoned, map, mob_id, {x, y}})
        {:ok, 12_345}
      end)

      ctx = build_ctx()
      {x, y, _map} = Dsl.position(ctx)
      result = Dsl.summon_random_mob(ctx, at: {x, y})

      assert result.status == :ok
      assert_received {:summoned, "prontera", mob_id, {50, 50}}
      assert MapSet.member?(valid_ids, mob_id)
    end

    @tag :capture_log
    test "fails the command and goes on when the catalog is empty" do
      stub(MobManagement, :get_all_mobs, fn -> [] end)

      stub(Coordinator, :summon_mob, fn _map, _mob_id, _x, _y, _opts ->
        flunk("summon_mob should not be called when the catalog is empty")
      end)

      ctx = Dsl.summon_random_mob(build_ctx(), at: {50, 50})

      assert ctx.status == :ok
      assert ctx.failures == [{:monster, :no_mobs}]
    end
  end

  describe "short-circuit" do
    test "a mutation on a halted ctx returns it unchanged" do
      ctx = %{build_ctx() | status: {:error, :already_dead}}

      assert Dsl.heal(ctx, hp: 100) == ctx
      assert Dsl.warp(ctx, {"prontera", 1, 1}) == ctx
      assert Dsl.set_local(ctx, :x, 1) == ctx
    end
  end

  describe "todo/3" do
    test "raises NotImplementedError naming the buildin" do
      assert_raise Aesir.ZoneServer.Script.NotImplementedError,
                   ~r/getpartymember/,
                   fn -> Dsl.todo(build_ctx(), :getpartymember, [0]) end
    end

    test "Todo.const!/1 raises naming the constant" do
      assert_raise Aesir.ZoneServer.Script.NotImplementedError,
                   ~r/SOME_CONST/,
                   fn -> Aesir.ZoneServer.Script.Todo.const!(:SOME_CONST) end
    end
  end

  describe "get_temp_var/3" do
    test "reads a session temp var from the snapshot, defaulting to 0" do
      ctx = build_ctx()
      gs = %{ctx.game_state | temp_vars: %{"quest_step" => 3}}

      assert Dsl.get_temp_var(%{ctx | game_state: gs}, :quest_step) == 3
      assert Dsl.get_temp_var(ctx, :missing) == 0
    end
  end

  describe "set_local/3 and get_local/3" do
    test "round-trips a value on the ctx" do
      ctx = Dsl.set_local(build_ctx(), :price, 500)

      assert Dsl.get_local(ctx, :price) == 500
    end

    test "defaults an unset var to 0, or to the given default" do
      ctx = build_ctx()

      assert Dsl.get_local(ctx, :missing) == 0
      assert Dsl.get_local(ctx, :missing, "") == ""
    end
  end

  describe "scoped_call/3" do
    test "the callee starts with no locals and the caller's come back unchanged" do
      ctx = Dsl.set_local(build_ctx(), :i, 3)

      {ctx, value} =
        Dsl.scoped_call(ctx, [10], fn callee, [n] ->
          seen = Dsl.get_local(callee, :i)
          {Dsl.set_local(callee, :i, 99), {seen, n}}
        end)

      assert value == {0, 10}
      assert Dsl.get_local(ctx, :i) == 3
    end

    test "other ctx changes made by the callee are kept" do
      {ctx, nil} =
        Dsl.scoped_call(build_ctx(), [], fn callee, [] -> {Dsl.mes(callee, "hi"), nil} end)

      assert ctx.page == ["hi"]
    end
  end

  describe "job-change reads" do
    setup :setup_ets_tables

    test "can_change_job?/1 requires learned NV_BASIC at level 9" do
      {:ok, %{id: nv_basic_id}} = Catalog.by_name(:nv_basic)

      refute Dsl.can_change_job?(build_ctx(learned_skills: %{nv_basic_id => 8}))
      assert Dsl.can_change_job?(build_ctx(learned_skills: %{nv_basic_id => 9}))
      refute Dsl.can_change_job?(build_ctx(learned_skills: %{}))
    end

    test "getskilllv/2 reads the learned level by id or catalog name, 0 when unlearned" do
      {:ok, %{id: nv_basic_id}} = Catalog.by_name(:nv_basic)
      ctx = build_ctx(learned_skills: %{nv_basic_id => 5})

      assert Dsl.getskilllv(ctx, nv_basic_id) == 5
      assert Dsl.getskilllv(ctx, :nv_basic) == 5
      assert Dsl.getskilllv(ctx, 9999) == 0
      assert Dsl.getskilllv(ctx, :unknown_skill_name) == 0
    end

    test "char_name/2 reads name, party, guild, and map from the attached player" do
      stub(PartyManager, :get, fn 7 -> {:ok, %{name: "Adventurers"}} end)
      stub(GuildManager, :get, fn 9 -> {:ok, %{name: "Knights"}} end)
      ctx = build_ctx(character_name: "Bob", party_id: 7, guild_id: 9)

      assert Dsl.char_name(ctx, 0) == "Bob"
      assert Dsl.char_name(ctx, 1) == "Adventurers"
      assert Dsl.char_name(ctx, 2) == "Knights"
      assert Dsl.char_name(ctx, 3) == "prontera"
      assert Dsl.char_name(ctx, 4) == ""
    end

    test "char_name/2 reads empty party and guild names when the character has none" do
      stub(PartyManager, :get, fn 0 -> {:error, :not_found} end)
      stub(GuildManager, :get, fn 0 -> {:error, :not_found} end)
      ctx = build_ctx()

      assert Dsl.char_name(ctx, 1) == ""
      assert Dsl.char_name(ctx, 2) == ""
    end

    @tag :capture_log
    test "char_name/2 ends the script on a detached ctx" do
      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.char_name(%{build_ctx() | game_state: nil}, 0))
    end

    test "char_name/3 reads self from the active ctx rather than the registry" do
      ctx = build_ctx(character_name: "Fresh")
      stale = build_game_state(character_name: "Stale")
      :ok = UnitRegistry.register_unit(:player, ctx.char_id, PlayerState, stale, self())

      assert Dsl.char_name(ctx, 0, ctx.char_id) == "Fresh"
    end

    test "char_name/3 reads another online player and returns empty when offline" do
      other = build_game_state(character_name: "Other")
      :ok = UnitRegistry.register_unit(:player, 2, PlayerState, other, self())

      assert Dsl.char_name(build_ctx(), 0, 2) == "Other"
      assert Dsl.char_name(build_ctx(), 3, 2) == "prontera"
      assert Dsl.char_name(build_ctx(), 99, 2) == ""
      assert Dsl.char_name(build_ctx(), 0, 999) == ""
    end

    test "job_name/2 humanizes a class atom and resolves a job id" do
      ctx = build_ctx(job_id: 6)

      assert Dsl.job_name(ctx, :thief) == "Thief"
      assert Dsl.job_name(ctx, :super_novice) == "Super Novice"
      assert Dsl.job_name(ctx, 6) == "Thief"
    end
  end

  describe "mapid job reads" do
    @tag :capture_log
    test "eaclass/1 reads the player's job mapid, ending the script when detached" do
      assert Dsl.eaclass(build_ctx(job_id: 4054)) == 0x1101

      assert {:script_end, %{status: {:error, :no_player}}} =
               catch_throw(Dsl.eaclass(%{build_ctx() | game_state: nil}))
    end

    test "eaclass/2 converts a job id or atom, -1 for unknown or mounted forms" do
      assert Dsl.eaclass(build_ctx(), 4054) == 0x1101
      assert Dsl.eaclass(build_ctx(), :rune_knight) == 0x1101
      assert Dsl.eaclass(build_ctx(), :lord_knight2) == -1
      assert Dsl.eaclass(build_ctx(), 99_999) == -1
    end

    test "roclass/2 resolves the mapid with the player's sex (male when detached)" do
      assert Dsl.roclass(build_ctx(sex: "M"), 0x203) == 19
      assert Dsl.roclass(build_ctx(sex: "F"), 0x203) == 20
      assert Dsl.roclass(%{build_ctx() | game_state: nil}, 0x203) == 19
    end

    test "roclass/3 uses the explicit sex, -1 for an unknown mapid" do
      assert Dsl.roclass(build_ctx(), 0x203, 1) == 19
      assert Dsl.roclass(build_ctx(), 0x203, 0) == 20
      assert Dsl.roclass(build_ctx(), 0x999_999, 1) == -1
    end

    test "equip_position_name/2 maps an equip_index ordinal to a display name" do
      ctx = build_ctx()

      assert Dsl.equip_position_name(ctx, 0) == "Accessory 1"
      assert Dsl.equip_position_name(ctx, 6) == "Head"
      assert Dsl.equip_position_name(ctx, 20) == "Shadow Accessory 1"
      assert Dsl.equip_position_name(ctx, 99) == "Unknown"
      assert Dsl.equip_position_name(%{ctx | game_state: nil}, 2) == "Shoes"
    end
  end

  defp setup_ets_tables(context), do: Aesir.TestEtsSetup.setup_ets_tables(context)

  defp build_ctx(opts \\ []) do
    build(:script_ctx, game_state: build_game_state(opts), source: {:item, 501})
  end

  # An item script runs inline on its session, which the warp moves.
  defp warp_ctx(opts \\ []) do
    ctx = build_ctx(opts)
    %{ctx | session_state: %SessionState{game_state: ctx.game_state, connection_pid: self()}}
  end

  defp build_game_state(opts \\ []) do
    stats = %Stats{
      base_stats: %{
        vit: Keyword.get(opts, :vit, 0),
        int: Keyword.get(opts, :int, 0)
      },
      current_state: %CurrentState{
        hp: Keyword.get(opts, :hp, 100),
        sp: Keyword.get(opts, :sp, 10)
      },
      derived_stats: %DerivedStats{max_hp: 500, max_sp: 200, aspd: 150},
      modifiers: %{
        equipment:
          Map.merge(
            %{item_heal_rate: Keyword.get(opts, :item_heal_rate, 0)},
            Keyword.get(opts, :equipment, %{})
          ),
        status_effects: %{},
        job_bonuses: %{},
        passive: %{}
      },
      progression: %PlayerProgression{
        base_level: 10,
        job_level: 3,
        job_id: Keyword.get(opts, :job_id, 0),
        learned_skills: Keyword.get(opts, :learned_skills, %{})
      }
    }

    %PlayerState{
      character_id: 1,
      account_id: 100,
      character_name: Keyword.get(opts, :character_name, "Alice"),
      party_id: Keyword.get(opts, :party_id, 0),
      guild_id: Keyword.get(opts, :guild_id, 0),
      sex: Keyword.get(opts, :sex, "M"),
      x: 50,
      y: 50,
      map_name: "prontera",
      stats: stats,
      inventory: Keyword.get(opts, :inventory, %{})
    }
  end
end
