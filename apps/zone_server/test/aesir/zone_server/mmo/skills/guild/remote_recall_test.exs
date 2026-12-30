defmodule Aesir.ZoneServer.Mmo.Skills.Guild.RemoteRecallTest do
  use ExUnit.Case, async: false
  use Mimic

  import Aesir.TestWait
  import ExUnit.CaptureLog

  alias Aesir.Commons.Cluster
  alias Aesir.Commons.Cluster.Entry
  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Config.ServerInfo
  alias Aesir.ZoneServer.Guild.Manager, as: GuildManager
  alias Aesir.ZoneServer.Guild.Member
  alias Aesir.ZoneServer.Guild.State, as: GuildState
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Skills.Guild.GdEmergencycall
  alias Aesir.ZoneServer.Mmo.Skills.Guild.Recall
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Aesir.ZoneServer.ZonePeer

  @moduletag :distributed
  @map "prontera"
  # Maps no placement table knows, so each node answers for its own members on them.
  @field "recall_field"
  @closed "recall_closed"

  setup_all do
    zones = %{"a" => ["recall_a"], "b" => ["recall_b"], "caster" => [@map]}

    [a, b] =
      for zone <- ["a", "b"] do
        peer =
          ZonePeer.start(
            cluster_id: ServerInfo.cluster_id(),
            zone: zone,
            zones: zones,
            maps: ["recall_a", "recall_b", @map]
          )

        :ok = :erpc.call(peer, MapFlags, :reload, [])
        :ok = :erpc.call(peer, MapFlags, :set_runtime, [@closed, :nowarp, true])
        peer
      end

    %{a: a, b: b}
  end

  setup :set_mimic_from_context

  setup do
    stub(MapData, :walkable?, fn _map, _x, _y -> true end)

    caster = %PlayerState{
      character_id: System.unique_integer([:positive]),
      guild_id: 5,
      map_name: @map,
      x: 100,
      y: 100
    }

    :ok = UnitRegistry.register_player(caster, self())
    :ok = SpatialIndex.add_unit(:player, caster.character_id, 100, 100, @map)

    on_exit(fn ->
      SpatialIndex.remove_player(caster.character_id)
      UnitRegistry.unregister_player(caster.character_id)
    end)

    %{caster: caster}
  end

  test "members of every node are called in slot order, whichever node answers first", ctx do
    %{a: a, b: b} = ctx

    slots = [
      member(a),
      local_member(),
      member(b),
      offline_member(),
      member(b, action_state: :dead),
      member(a, map_name: @closed),
      moved_member(a, b),
      member(a)
    ]

    paused = suspend(a)
    late = later(fn -> resume(paused) end)

    assert summon(ctx.caster, slots, :all) == [{1, 0}, {0, 1}, {0, -1}, {1, 1}, {0, 0}]
    Task.await(late)
  end

  test "a member that leaves this node while the others answer is followed to its new one", ctx do
    %{a: a, b: b} = ctx
    leaver = player([])
    id = leaver.character_id
    list_at(leaver, node())
    slots = [member(a), local_member(leaver), member(b)]
    successor = Node.spawn(b, Process, :sleep, [:infinity])
    on_exit(fn -> UnitRegistry.clear_moved(id, successor) end)

    paused = suspend(a)
    session = self()

    late =
      later(fn ->
        view_at(leaver, b, session: session)
        :ok = UnitRegistry.mark_moved(id, successor)
        :ok = UnitRegistry.unregister_player(id)
        resume(paused)
      end)

    assert summon(ctx.caster, slots, :all) == [{1, 0}, {0, 1}, {0, -1}]
    Task.await(late)
  end

  test "a node that fails to judge its members costs only them", %{a: a, b: b} = ctx do
    slots = [member(a), member(b), moved_member(b, a), local_member(), member(b)]
    [listed, _, moved, _, _] = slots

    # With the guard on, reading a map that does not run on the node raises.
    :ok = :erpc.call(a, Owner, :set_guard, [true])
    on_exit(fn -> :erpc.call(a, Owner, :set_guard, [false]) end)

    log =
      capture_log(fn ->
        assert summon(ctx.caster, slots, :all) == [{0, 1}, {-1, 1}, {1, -1}]
      end)

    assert log =~ "members #{listed}:"
    assert log =~ "members #{moved}:"
  end

  test "the cap counts the warps sent, whether or not the member then moves", ctx do
    gone = spawn(fn -> :ok end)
    slots = [member(ctx.a, session: gone), member(ctx.b), member(ctx.a)]

    assert summon(ctx.caster, slots, 2) == [{0, 1}]
  end

  test "a node that does not answer costs one timeout and only its own members", ctx do
    %{a: a, b: b} = ctx
    slots = [member(a), moved_member(b, a), member(b), local_member(), member(a)]
    paused = suspend(a)

    {elapsed, cells} = :timer.tc(fn -> summon(ctx.caster, slots, :all) end, :millisecond)

    assert cells == [{0, -1}, {-1, 1}]
    assert elapsed in 1_000..1_800

    assert_received {:"$gen_cast", {:send_packet, _skill_effect}}
    resume(paused)
    refute_receive _late_answer, 300
  end

  # One test for both modes: `--include distributed` overrides a `game_mode` tag.
  test "a member's job is judged by the flags the caster's map has at the call", %{a: a} = ctx do
    :ok = :erpc.call(a, MapCache, :init, [])
    owner = [key: Owner.cluster_key(@map), value: %{node: node(), zone: nil}, anchor: self()]
    {:ok, _entry} = DynamicSupervisor.start_child(Cluster.owner_supervisor(), {Entry, owner})
    assert_eventually(fn -> :erpc.call(a, Owner, :lookup, [@map]) == {:remote, node()} end)

    # Training Edition ground bars a Rune Knight; pre-renewal bars no job at all.
    {job_id, on_te_ground} =
      case GameMode.mode() do
        :renewal -> {4054, [{0, 1}]}
        :pre_renewal -> {4008, [{1, 0}, {0, 1}]}
      end

    stats = %Stats{progression: %PlayerProgression{job_id: job_id}}
    slots = [member(a, stats: stats), member(a)]
    assert summon(ctx.caster, slots, :all) == [{1, 0}, {0, 1}]

    :ok = MapFlags.set_runtime(@map, :gvg_te, true)
    on_exit(fn -> MapFlags.clear_runtime(@map, :gvg_te) end)
    assert summon(ctx.caster, slots, :all) == on_te_ground
  end

  # Members take slots 1, 2, 3, ... The answer is the ring cells called, in order.
  defp summon(caster, char_ids, max_calls) do
    members =
      for {id, slot} <- Enum.with_index(char_ids, 1), into: %{} do
        {id, %{Member.new(id, "m#{id}", 50, true, 19) | slot: slot}}
      end

    guild = %GuildState{
      guild_id: caster.guild_id,
      name: "G",
      master_char_id: caster.character_id,
      members: members
    }

    stub(GuildManager, :get, fn 5 -> {:ok, guild} end)
    :ok = Recall.summon_members(caster, 1, GdEmergencycall.definition(), max_calls)
    warps()
  end

  defp warps do
    receive do
      {:"$gen_cast", {:movement, {:warp, @map, x, y}}} -> [{x - 100, y - 100} | warps()]
    after
      0 -> []
    end
  end

  defp member(peer, opts \\ []) do
    player = player(opts)
    list_at(player, peer)
    view_at(player, peer, opts)
  end

  defp moved_member(from, to) do
    player = player([])
    list_at(player, from)
    target = Node.spawn(to, Process, :sleep, [:infinity])
    :ok = :erpc.call(from, UnitRegistry, :mark_moved, [player.character_id, target])
    view_at(player, to, [])
  end

  defp local_member(player \\ player([])) do
    on_exit(fn -> UnitRegistry.unregister_player(player.character_id) end)
    view_at(player, node(), [])
  end

  defp offline_member, do: System.unique_integer([:positive])

  defp player(opts) do
    id = System.unique_integer([:positive])
    player = %PlayerState{character_id: id, character_name: "Member#{id}", map_name: @field}
    struct!(player, Keyword.delete(opts, :session))
  end

  defp list_at(player, peer) do
    session = Node.spawn(peer, Process, :sleep, [:infinity])
    {:ok, entry} = Directory.register(player)
    {:ok, identity} = Directory.whereis(player.character_id)
    :ok = Entry.rebind(entry, %{identity | pid: session}, session)
    listed = {:ok, %{identity | pid: session}}
    assert_eventually(fn -> Directory.whereis(player.character_id) == listed end)
  end

  # The view carries the test process as its session, so the warps of every
  # node arrive in one mailbox in the order they were sent.
  defp view_at(player, peer, opts) do
    session = Keyword.get(opts, :session, self())
    :ok = :erpc.call(peer, UnitRegistry, :register_player, [player, session])
    player.character_id
  end

  # A stopped process keeps its connections but answers nothing, like a node
  # that hangs.
  defp suspend(peer) do
    os_pid = :erpc.call(peer, System, :pid, [])
    on_exit(fn -> resume(os_pid) end)
    {_, 0} = System.cmd("kill", ["-STOP", os_pid])
    os_pid
  end

  # Runs `fun` once the nodes that answer at once have done so.
  defp later(fun) do
    Task.async(fn ->
      Process.send_after(self(), :due, 300)
      assert_receive :due, 1_000
      fun.()
    end)
  end

  defp resume(os_pid), do: System.cmd("kill", ["-CONT", os_pid])
end
