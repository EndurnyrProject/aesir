defmodule Aesir.ZoneServer.SaveMetrics do
  @moduledoc """
  Tracks active saves without polling players. Writers only send notifications;
  monitors remove interrupted saves even when a task is killed.
  """
  use GenServer

  alias Aesir.Commons.Metrics

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts) do
    if Metrics.enabled?(),
      do: GenServer.start_link(__MODULE__, nil, name: __MODULE__),
      else: :ignore
  end

  @impl true
  def init(_) do
    Metrics.gauge(:"aesir.save.pending", fn -> snapshot(:count) end)
    Metrics.gauge(:"aesir.save.oldest", fn -> snapshot(:oldest) end, %{unit: :s})
    {:ok, %{}}
  end

  @doc "Tracks a write from request until its result, including any previous writer wait."
  @spec track(integer(), (-> result)) :: result when result: term()
  def track(start, write) do
    GenServer.cast(__MODULE__, {:begin, self(), start})

    try do
      result = write.()
      outcome = if match?({:ok, _}, result), do: "success", else: "error"
      finish(start, outcome)
      result
    catch
      kind, reason ->
        finish(start, "interrupted")
        :erlang.raise(kind, reason, __STACKTRACE__)
    end
  end

  defp finish(start, outcome) do
    GenServer.cast(__MODULE__, {:done, self()})
    Metrics.elapsed(:"aesir.save.duration", start, %{outcome: outcome})
  end

  @impl true
  def handle_cast({:begin, pid, start}, pending) do
    {:noreply, Map.put(pending, pid, {Process.monitor(pid), start})}
  end

  def handle_cast({:done, pid}, pending) do
    if entry = pending[pid], do: Process.demonitor(elem(entry, 0), [:flush])
    {:noreply, Map.delete(pending, pid)}
  end

  @impl true
  def handle_info({:DOWN, ref, :process, pid, _}, pending) do
    case pending[pid] do
      {^ref, start} ->
        Metrics.elapsed(:"aesir.save.duration", start, %{outcome: "interrupted"})
        {:noreply, Map.delete(pending, pid)}

      _ ->
        {:noreply, pending}
    end
  end

  defp snapshot(key) do
    GenServer.call(__MODULE__, key, 100)
  catch
    :exit, _ -> nil
  end

  @impl true
  def handle_call(:count, _from, pending), do: {:reply, map_size(pending), pending}

  def handle_call(:oldest, _from, pending) do
    now = System.monotonic_time()
    start = Enum.reduce(pending, now, fn {_, {_, at}}, oldest -> min(at, oldest) end)
    {:reply, (now - start) / System.convert_time_unit(1, :second, :native), pending}
  end
end
