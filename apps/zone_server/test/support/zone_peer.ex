defmodule Aesir.ZoneServer.ZonePeer do
  @moduledoc "Boots a lightweight zone with real placement on a test peer."
  import Aesir.TestWait
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Aesir.ZoneServer.StandInZone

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

  @doc "Records the effect only after the caller has timed out."
  @spec late_effect(pid(), atom()) :: atom()
  def late_effect(caller, effect) do
    Process.sleep(250)
    send(caller, effect)
  end
end
