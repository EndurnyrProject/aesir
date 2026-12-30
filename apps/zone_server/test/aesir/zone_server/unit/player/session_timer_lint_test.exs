defmodule Aesir.ZoneServer.Unit.Player.SessionTimerLintTest do
  use Credo.Test.Case

  alias Aesir.Credo.Check.NoRawSessionTimers
  alias Credo.Check.Params
  alias Credo.Sources

  @umbrella_root Path.expand("../../../../../../..", __DIR__)

  setup_all do
    {:ok, _started} = Application.ensure_all_started(:credo)
    Code.require_file("credo/checks/no_raw_session_timers.ex", @umbrella_root)
    :ok
  end

  test "each native timer operation is reported, called or captured" do
    """
    defmodule Session do
      def arm, do: Process.send_after(self(), :tick, 1)
      def arm_at(at), do: Process.send_after(self(), :tick, at, abs: true)
      def start, do: :erlang.start_timer(1, self(), :tick)
      def cancel(ref), do: ref |> Process.cancel_timer()
      def reader, do: &Process.read_timer/1
    end
    """
    |> to_source_file()
    |> run_check(NoRawSessionTimers)
    |> assert_issues(fn issues ->
      assert issues |> Enum.map(&{&1.line_no, &1.trigger}) |> Enum.sort() == [
               {2, "Process.send_after"},
               {3, "Process.send_after"},
               {4, ":erlang.start_timer"},
               {5, "Process.cancel_timer"},
               {6, "Process.read_timer"}
             ]
    end)
  end

  test "session timers and other process calls are not reported" do
    """
    defmodule Session do
      def arm, do: SessionTimers.send_after(:tick, 1)
      def start, do: SessionTimers.start_timer(1, :tick)
      def cancel(ref), do: SessionTimers.cancel(ref)
      def reader, do: &SessionTimers.read/1
      def watch(pid), do: Process.monitor(pid)
    end
    """
    |> to_source_file()
    |> run_check(NoRawSessionTimers)
    |> refute_issues()
  end

  test "covers the code a player session runs and leaves other processes alone" do
    checked = checked_files()

    for file <- ~w(
          unit/player/player_session.ex unit/player/player_state.ex
          unit/player/handlers/movement_handler.ex unit/homunculus/clock.ex unit/pet/clock.ex
          unit/hit_stop.ex mmo/skill.ex mmo/skill/taekwon_combo.ex mmo/skills/monk/combo.ex
          mmo/combat/delayed_hit.ex
        ),
        do: assert(file in checked)

    for file <- ~w(
          unit/player/session_timers.ex unit/mob/mob_session.ex npc/session.ex map/coordinator.ex
          mmo/skill/unit/manager.ex mmo/status_tick_manager.ex mmo/woe/server.ex
        ),
        do: refute(file in checked)
  end

  defp checked_files do
    source_root = Path.join(@umbrella_root, "apps/zone_server/lib/aesir/zone_server")
    included = Params.files_included([], NoRawSessionTimers, [])
    excluded = Params.files_excluded([], NoRawSessionTimers)

    @umbrella_root
    |> Sources.find_in_dir(included, excluded)
    |> Enum.map(&Path.relative_to(&1, source_root))
  end
end
