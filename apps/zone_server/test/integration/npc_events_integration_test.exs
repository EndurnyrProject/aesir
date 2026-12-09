defmodule Aesir.ZoneServer.NpcEventsIntegrationTest do
  @moduledoc """
  End-to-end coverage for the "NPC On Events" feature: each scenario chains
  several event mechanisms together the way real rAthena content does,
  rather than exercising one primitive in isolation (already covered by
  `on_touch_test.exs`, `on_my_mob_dead_test.exs`, `on_init_test.exs`,
  `npc_visibility_test.exs`, `dsl_events_test.exs`, `dsl_npctalk_test.exs`,
  `session_test.exs`, `events_test.exs` and `clock_scheduler_test.exs`).

  1. A touch-area warper with no `OnTouch` label falls back to `on_talk/1`,
     which warps the player away; the warp resets touch hysteresis
     (`inside_npc_areas`), so walking back into the same rect fires again.
  2. `OnInit` arms the NPC's own timer (`initnpctimer`); its `OnTimer` label
     `npctalk`s to a nearby player and self-stops (`stopnpctimer`) before a
     later label would otherwise fire.
  3. `donpcevent` choreography: NPC A dispatches NPC B, which `enablenpc`s a
     disabled NPC C; a standing in-range player sees C's spawn packet.
  4. A detached handler `summon_mob`s a mob tagged `event:
     "Self::OnMyMobDead"` at its own placement; a real player's kill runs the
     owner event attached to the killer's own session, mutating a char var.
  5. `OnInit` composed with `disablenpc`: the NPC is disabled before any
     player ever sees it.
  """

  use Aesir.ZoneServer.IntegrationCase

  import Aesir.ZoneServer.Factory

  @moduletag :capture_log

  alias Aesir.Commons.Models.Character
  alias Aesir.Net.ChatLine
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.MoveRequest
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.MobManagement
  alias Aesir.ZoneServer.Mmo.MobManagement.MobSpawn
  alias Aesir.ZoneServer.Npc.Events
  alias Aesir.ZoneServer.Npc.Registry, as: NpcRegistry
  alias Aesir.ZoneServer.Npc.Session, as: NpcSession
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  defmodule TouchWarperNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 120, y: 60, sprite: 45, name: "Warper", trigger: {1, 1}}]

    @impl true
    def on_talk(ctx) do
      send(:npc_events_integration_probe, :warped)
      warp(ctx, {"prontera", 150, 150})
    end
  end

  defmodule SelfStoppingTimerNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 130, y: 60, sprite: 58, name: "TimerTalker"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnInit", ctx), do: initnpctimer(ctx)

    def on_event("OnTimer50", ctx) do
      ctx
      |> npctalk("Tick!")
      |> stopnpctimer()
    end

    def on_event("OnTimer250", ctx) do
      send(:npc_events_integration_probe, :should_not_fire)
      ctx
    end
  end

  defmodule ChoreoNpcA do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 140, y: 60, sprite: 58, name: "ChoreoA"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnStart", ctx), do: donpcevent(ctx, "ChoreoB::OnStart")
  end

  defmodule ChoreoNpcB do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 141, y: 60, sprite: 58, name: "ChoreoB"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnStart", ctx), do: enablenpc(ctx, "ChoreoC")
  end

  defmodule ChoreoNpcC do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 142, y: 60, sprite: 58, name: "ChoreoC"}]

    @impl true
    def on_talk(ctx), do: ctx
  end

  defmodule SummonerNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 160, y: 60, sprite: 58, name: "Summoner"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnSummon", ctx) do
      summon_mob(ctx, mob_id: 1002, map: "prontera", event: "Summoner::OnMyMobDead")
    end

    def on_event("OnMyMobDead", ctx) do
      ctx = set_char_var(ctx, :last_kill_owner, ctx.char_id)
      send(:npc_events_integration_probe, {:owner_event_done, ctx.char_id})
      ctx
    end
  end

  defmodule SelfDisablingNpc do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 150, y: 70, sprite: 58, name: "SelfDisabling"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnInit", ctx), do: disablenpc(ctx)
  end

  setup :set_mimic_from_context

  setup do
    Aesir.TestProbe.register!(:npc_events_integration_probe)
    :ok
  end

  describe "touch-area warper: OnTouch-less fallback warps and resets hysteresis" do
    # IntegrationCase already boots a per-test seeded ETS world, so this
    # describe is naturally isolated from the boot `nil`-seeded Coordinator;
    # no extra `TestEtsSetup` isolation is needed (double-seeding would race
    # the freshly-created tables).
    setup do
      NpcRegistry.reload([TouchWarperNpc])
      gid = gid_for(TouchWarperNpc)

      on_exit(fn ->
        :persistent_term.erase(NpcRegistry)
        :ets.delete(:npc_session_flags, gid)
      end)

      stub(Warps, :for_map, fn _ -> :error end)

      {:ok, gid: gid}
    end

    test "walking into the rect warps via on_talk; walking back after the warp fires again", %{
      gid: gid
    } do
      player = start_toucher()

      simulate_incoming_message(player.pid, %MoveRequest{dest_x: 121, dest_y: 60})

      assert_receive :warped, 1_000

      # The session itself — the single writer of map/coordinates — must be the
      # one that moved; an interaction relocating only its own read snapshot
      # would leave the player pathing from the origin cell on its next step.
      assert_eventually(fn ->
        match?(%{map_name: "prontera", x: 150, y: 150}, get_player_state(player.pid))
      end)

      warped_gs = get_player_state(player.pid)
      assert warped_gs.pending_map_load == :warp
      refute MapSet.member?(warped_gs.inside_npc_areas, gid)

      simulate_incoming_message(player.pid, %MapLoaded{})
      walk_back_to_origin(player)

      simulate_incoming_message(player.pid, %MoveRequest{dest_x: 121, dest_y: 60})

      assert_receive :warped, 1_000

      assert_eventually(fn ->
        match?(%{x: 150, y: 150}, get_player_state(player.pid))
      end)
    end

    defp start_toucher do
      player =
        start_player_session(
          id: System.unique_integer([:positive]),
          name: "Toucher",
          position: {117, 60}
        )

      on_exit(fn -> end_player_session(player) end)
      player
    end

    defp walk_back_to_origin(player) do
      PlayerSession.warp(player.pid, "prontera", 117, 60)

      assert_eventually(fn ->
        match?(%{x: 117, y: 60}, get_player_state(player.pid))
      end)

      simulate_incoming_message(player.pid, %MapLoaded{})
    end
  end

  describe "self-stopping OnInit timer that npctalks" do
    setup do
      NpcRegistry.reload([SelfStoppingTimerNpc])
      gid = gid_for(SelfStoppingTimerNpc)

      on_exit(fn ->
        :persistent_term.erase(NpcRegistry)
        :ets.delete(:npc_session_flags, gid)
      end)

      {:ok, gid: gid}
    end

    test "OnInit arms its own timer; OnTimer50 npctalks then stops itself before OnTimer250", %{
      gid: gid
    } do
      register_observer(9201, 132, 60)

      assert :ok = Events.run_on_init()

      assert_receive {:"$gen_cast",
                      {:send_packet,
                       %ChatLine{sender_gid: ^gid, sender_name: "TimerTalker", text: "Tick!"}}},
                     400

      refute_receive :should_not_fire, 400

      frozen = NpcSession.get_timer(gid)
      refute_eventually(fn -> NpcSession.get_timer(gid) != frozen end, 30)
      assert NpcSession.get_timer(gid) == frozen
    end
  end

  describe "donpcevent choreography enables a disabled NPC" do
    setup do
      NpcRegistry.reload([ChoreoNpcA, ChoreoNpcB, ChoreoNpcC])
      gids = Enum.map([ChoreoNpcA, ChoreoNpcB, ChoreoNpcC], &gid_for/1)

      on_exit(fn ->
        :persistent_term.erase(NpcRegistry)
        Enum.each(gids, &:ets.delete(:npc_session_flags, &1))
      end)

      {:ok, gid_c: gid_for(ChoreoNpcC)}
    end

    test "A donpcevents B, which enablenpcs C; an in-range player sees C spawn", %{gid_c: gid_c} do
      NpcSession.set_enabled(gid_c, false)
      register_observer(9301, 142, 62)

      assert :ok = Events.trigger("ChoreoA::OnStart")

      assert_receive {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid_c, name: "ChoreoC"}}},
                     500
    end
  end

  describe "OnMyMobDead quest flow: detached summon reaches the real killer's char vars" do
    setup do
      NpcRegistry.reload([SummonerNpc])
      gid = gid_for(SummonerNpc)

      on_exit(fn ->
        :persistent_term.erase(NpcRegistry)
        :ets.delete(:npc_session_flags, gid)
      end)

      :ok
    end

    test "a detached summon tags an owner event; a real player's kill runs it attached" do
      test_pid = self()

      stub(Coordinator, :summon_mob, fn map_name, mob_id, x, y, opts ->
        {:ok, mob_data} = MobManagement.get_mob_by_id(mob_id)
        instance_id = System.unique_integer([:positive])

        spawn_ref = %MobSpawn{
          mob: mob_id,
          amount: 1,
          respawn_time: 5_000,
          spawn_area: %MobSpawn.SpawnArea{x: x, y: y}
        }

        mob_state =
          instance_id
          |> MobState.new(mob_data, spawn_ref, map_name, x, y)
          |> MobState.set_owner_event(Keyword.get(opts, :event))
          |> Map.put(:hp, 1)
          |> then(&%{&1 | calculated: %{&1.calculated | max_hp: 1}})

        {:ok, pid} = MobSession.start_link(%{state: mob_state, awake: false})
        UnitRegistry.register_unit(:mob, instance_id, MobState, mob_state, pid)
        SpatialIndex.add_unit(:mob, instance_id, x, y, map_name)

        send(test_pid, {:mob_summoned, instance_id, pid})
        {:ok, instance_id}
      end)

      # Real MobSession death calls Coordinator.mob_died/3, a GenServer.cast to
      # the live "prontera" Coordinator process; stubbing only replaces that
      # mailbox hop (to avoid racing the shared, permanently-running boot-time
      # coordinator, same reasoning as isolate_world_state/1 above) by running
      # its own handle_cast/2 inline on a throwaway struct. Everything past
      # that dispatch -- dispatch_owner_event, PlayerSession.run_attached_event,
      # the attached Interaction, set_char_var -- is the real, unstubbed path.
      stub(Coordinator, :mob_died, fn map_name, instance_id, killer_char_id ->
        Coordinator.handle_cast(
          {:mob_died, instance_id, killer_char_id},
          build(:coordinator_state, map_name: map_name)
        )

        :ok
      end)

      killer = start_player_session(id: 9501)

      assert :ok = Events.trigger("Summoner::OnSummon")
      assert_receive {:mob_summoned, _instance_id, mob_pid}, 500

      MobSession.apply_damage(mob_pid, 999, killer.character.id)

      assert_receive {:owner_event_done, char_id}, 500
      assert char_id == killer.character.id

      assert get_player_state(killer.pid).vars["last_kill_owner"] == killer.character.id
    end
  end

  describe "OnInit composes with disablenpc: never visible from the very first tick" do
    setup do
      NpcRegistry.reload([SelfDisablingNpc])
      gid = gid_for(SelfDisablingNpc)

      on_exit(fn ->
        :persistent_term.erase(NpcRegistry)
        :ets.delete(:npc_session_flags, gid)
      end)

      stub(SpatialIndex, :get_players_in_range, fn _, _, _, _ -> [] end)
      stub(SpatialIndex, :get_units_in_range, fn _, _, _, _, _ -> [] end)
      stub(SpatialIndex, :update_visibility, fn _, _, _ -> :ok end)
      stub(Broadcast, :to_players, fn _, _, _ -> :ok end)

      {:ok, gid: gid}
    end

    test "a player walking into range never sees the NPC", %{gid: gid} do
      assert :ok = Events.run_on_init()
      refute NpcSession.visible?(gid)

      game_state = %{PlayerState.new(character(9401)) | x: 150, y: 70, map_name: "prontera"}
      UnitRegistry.register_unit(:player, 9401, PlayerState, game_state, self())

      new_state = MovementHandler.handle_visibility_update(game_state)

      refute_received {:"$gen_cast", {:send_packet, %UnitSpawn{gid: ^gid}}}
      refute MapSet.member?(new_state.visible_npcs, gid)
    end
  end

  defp gid_for(module) do
    {^module, placement} = Enum.find(NpcRegistry.entries(), fn {mod, _} -> mod == module end)
    NpcRegistry.entity_id(placement)
  end

  defp register_observer(char_id, x, y) do
    game_state = %{PlayerState.new(character(char_id)) | x: x, y: y, map_name: "prontera"}
    UnitRegistry.register_unit(:player, char_id, PlayerState, game_state, self())
    SpatialIndex.add_player(char_id, x, y, "prontera")
    :ok
  end

  defp character(char_id) do
    %Character{
      id: char_id,
      account_id: 100 + char_id,
      name: "Char#{char_id}",
      last_map: "prontera",
      last_x: 50,
      last_y: 50,
      sex: "M",
      hair: 1,
      hair_color: 0,
      clothes_color: 0,
      head_mid: 0,
      head_bottom: 0,
      robe: 0,
      str: 1,
      agi: 1,
      vit: 1,
      int: 1,
      dex: 1,
      luk: 1,
      base_level: 1,
      job_level: 1,
      class: 0
    }
  end
end
