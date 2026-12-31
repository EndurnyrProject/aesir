defmodule Aesir.ZoneServer.ZonePeer do
  @moduledoc "Boots a lightweight zone with real placement on a test peer."
  import Aesir.TestWait
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Aesir.Repo
  alias Aesir.ZoneServer.StandInZone
  alias Aesir.ZoneServer.Unit.Player.Directory
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.SessionState
  alias Aesir.ZoneServer.Unit.Player.SessionTimers
  alias Aesir.ZoneServer.Unit.UnitRegistry
  alias Ecto.Adapters.SQL.Sandbox

  @doc "Starts an isolated zone and waits for its boot batch."
  @spec start(keyword()) :: node()
  def start(opts) do
    :ok = LocalCluster.start()
    {:ok, cluster} = LocalCluster.start_link(1, applications: [:commons])
    on_exit(fn -> if Process.alive?(cluster), do: LocalCluster.stop(cluster) end)
    {:ok, [peer]} = LocalCluster.nodes(cluster)
    :ok = :erpc.call(peer, StandInZone, :register, [opts])
    :ok = :erpc.call(peer, StandInZone, :start, [])
    assert_eventually(fn -> :erpc.call(peer, StandInZone, :booted?, []) end, 20_000)
    peer
  end

  @doc """
  Gives every process of `peer` one database transaction, rolled back after the
  test. Rows this node's test inserted are not visible in it.
  """
  @spec use_database(node()) :: :ok
  def use_database(peer) do
    owner = :erpc.call(peer, Sandbox, :start_owner!, [Repo, [shared: true]])
    on_exit(fn -> :erpc.call(peer, Sandbox, :stop_owner, [owner]) end)
  end

  @doc """
  Runs a player session on `peer` from `state`: the real message handling and
  registrations, without the character load a login does.
  """
  @spec start_session(node(), SessionState.t()) :: pid()
  def start_session(peer, state),
    do: :erpc.call(peer, :proc_lib, :spawn, [__MODULE__, :run_session, [state]])

  @doc false
  @spec run_session(SessionState.t()) :: no_return()
  def run_session(state) do
    :ok = SessionTimers.init()
    :ok = UnitRegistry.register_player(state.game_state, self())
    {:ok, _entry} = Directory.register(state.game_state)
    :gen_server.enter_loop(PlayerSession, [], state)
  end

  @doc "Runs a function on this node while one of its shared tables is gone, as at its shutdown."
  @spec without_table(atom(), {module(), atom(), list()}) :: term()
  def without_table(table, {module, function, args}) do
    :ets.rename(table, __MODULE__)
    apply(module, function, args)
  after
    :ets.rename(__MODULE__, table)
  end

  @doc "Sends `test` a `{tag, message}` for each message the process receives."
  @spec report(pid(), atom()) :: no_return()
  def report(test, tag) do
    receive do
      message -> send(test, {tag, message})
    end

    report(test, tag)
  end

  @doc "Records the effect only after the caller has timed out."
  @spec late_effect(pid(), atom()) :: atom()
  def late_effect(caller, effect) do
    Process.sleep(250)
    send(caller, effect)
  end
end
