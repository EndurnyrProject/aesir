defmodule Aesir.Commons.Metrics do
  @moduledoc """
  Node-local OpenTelemetry instruments. Game code emits entry events without
  knowing whether export is enabled or where the reader sends measurements.
  """

  @entry [:aesir, :entry]
  @query [:aesir, :repo, :query]
  @timings [queue_time: :"aesir.db.queue.duration", query_time: :"aesir.db.query.duration"]
  @seconds System.convert_time_unit(1, :second, :native)

  @doc "Registers shared observations before the repo starts."
  @spec setup() :: :ok
  def setup do
    if enabled?() do
      meter = :opentelemetry_experimental.get_meter()

      :otel_meter.create_counter(meter, :"aesir.entry.outcomes", %{})

      for {_key, name} <- @timings do
        :otel_meter.create_histogram(meter, name, %{
          unit: :s,
          advisory_params: %{
            explicit_bucket_boundaries: [0.0001, 0.0005, 0.001, 0.005, 0.01, 0.05, 0.1, 0.5, 1, 5]
          }
        })
      end

      gauge(:"aesir.node.heartbeat", fn -> System.system_time(:second) end, %{unit: :s})
      gauge(:"aesir.beam.memory", fn -> :erlang.memory(:total) end, %{unit: :By})
      gauge(:"aesir.beam.processes", fn -> :erlang.system_info(:process_count) end)
      gauge(:"aesir.beam.run_queue", fn -> :erlang.statistics(:run_queue) end)

      :telemetry.attach_many(__MODULE__, [@entry, @query], &__MODULE__.handle_event/4, meter)
    end

    :ok
  end

  @doc "Counts local sessions, including those still loading the map."
  @spec observe_sessions(module()) :: :ok
  def observe_sessions(supervisor) do
    if enabled?() do
      gauge(:"aesir.player.sessions", fn -> session_count(supervisor) end)
    end

    :ok
  end

  defp session_count(supervisor) do
    if pid = Process.whereis(supervisor), do: DynamicSupervisor.count_children(pid).active
  end

  @doc "Emits the final result of one entry stage, never player or error details."
  @spec entry(
          :login | :character_select | :zone_auth | :world_entry,
          :success | :rejected | :error
        ) :: :ok
  def entry(stage, outcome) do
    :telemetry.execute(@entry, %{count: 1}, %{stage: stage, outcome: outcome})
  end

  @doc false
  @spec handle_event([atom()], map(), map(), :otel_meter.t()) :: term()
  def handle_event(@entry, %{count: count}, %{stage: stage, outcome: outcome}, meter) do
    :otel_counter.add(%{}, meter, :"aesir.entry.outcomes", count, %{
      stage: Atom.to_string(stage),
      outcome: Atom.to_string(outcome)
    })
  end

  def handle_event(@query, measurements, _metadata, meter) do
    for {key, name} <- @timings, value = measurements[key], is_integer(value) do
      :otel_histogram.record(%{}, meter, name, value / @seconds, %{})
    end
  end

  defp enabled?, do: Application.get_env(:opentelemetry_experimental, :readers, []) != []

  defp gauge(name, measure, opts \\ %{}) do
    :otel_meter.create_observable_gauge(
      :opentelemetry_experimental.get_meter(),
      name,
      &__MODULE__.observe/1,
      measure,
      opts
    )
  end

  @doc false
  @spec observe((-> number() | nil)) :: [{number(), map()}]
  def observe(measure) do
    case measure.() do
      nil -> []
      value -> [{value, %{}}]
    end
  end
end
