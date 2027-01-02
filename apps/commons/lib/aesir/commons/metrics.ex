defmodule Aesir.Commons.Metrics do
  @moduledoc """
  Node-local OpenTelemetry instruments. Aesir emits telemetry events without
  knowing whether export is enabled or where the reader sends measurements.
  """

  @entry [:aesir, :entry]
  @network [:aesir, :network]
  @zone [:aesir, :zone, :measurement]
  @counters [
    :"aesir.input.deferred",
    :"aesir.map.events",
    :"aesir.npc.script.errors",
    :"aesir.npc.script.timeouts",
    :"aesir.npc.event_queue",
    :"aesir.combat.hits",
    :"aesir.combat.damage",
    :"aesir.mob.defeats",
    :"aesir.player.kills",
    :"aesir.player.deaths",
    :"aesir.player.revivals",
    :"aesir.player.experience",
    :"aesir.player.levels",
    :"aesir.player.jobs",
    :"aesir.party.events",
    :"aesir.party.invitations",
    :"aesir.guild.events",
    :"aesir.guild.invitations",
    :"aesir.guild.alliances",
    :"aesir.guild.levels",
    :"aesir.woe.sieges",
    :"aesir.woe.emperium_breaks",
    :"aesir.zeny.amount",
    :"aesir.zeny.operations",
    :"aesir.trade.outcomes",
    :"aesir.trade.zeny",
    :"aesir.vending.sales",
    :"aesir.vending.units",
    :"aesir.vending.zeny"
  ]
  @durations [
    :"aesir.input.queue",
    :"aesir.input.wait",
    :"aesir.input.handler",
    :"aesir.broadcast.duration",
    :"aesir.snapshot.initial.duration",
    :"aesir.snapshot.flush.duration",
    :"aesir.pathfinding.duration",
    :"aesir.mob.ai.duration",
    :"aesir.npc.script.duration",
    :"aesir.map.recovery",
    :"aesir.handoff.duration",
    :"aesir.save.duration",
    :"aesir.save.wait",
    :"aesir.timer.lateness"
  ]
  @counts [
    :"aesir.broadcast.recipients",
    :"aesir.visibility.entities",
    :"aesir.snapshot.flush.chunks"
  ]
  @histograms @counts ++ @durations ++ [:"aesir.snapshot.initial.bytes"]
  @query [:aesir, :repo, :query]
  @timings [queue_time: :"aesir.db.queue.duration", query_time: :"aesir.db.query.duration"]
  @seconds System.convert_time_unit(1, :second, :native)

  @doc "Registers shared observations before the repo starts."
  @spec setup() :: :ok
  def setup do
    if enabled?() do
      meter = :opentelemetry_experimental.get_meter()

      :otel_meter.create_counter(meter, :"aesir.entry.outcomes", %{})
      :otel_meter.create_counter(meter, :"aesir.network.connections", %{})
      :otel_meter.create_counter(meter, :"aesir.network.errors", %{})
      :otel_meter.create_counter(meter, :"aesir.network.messages", %{})
      :otel_meter.create_counter(meter, :"aesir.network.payload_bytes", %{unit: :By})

      for name <- @counters, do: :otel_meter.create_counter(meter, name, %{})

      for name <- @counts do
        :otel_meter.create_histogram(meter, name, %{
          advisory_params: %{
            explicit_bucket_boundaries: [0, 1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024]
          }
        })
      end

      :otel_meter.create_histogram(meter, :"aesir.snapshot.initial.bytes", %{
        unit: :By,
        advisory_params: %{
          explicit_bucket_boundaries: Enum.map(9..20, &Integer.pow(2, &1))
        }
      })

      for name <- Keyword.values(@timings) ++ @durations do
        :otel_meter.create_histogram(meter, name, %{
          unit: :s,
          advisory_params: %{
            explicit_bucket_boundaries: [
              0.0001,
              0.0005,
              0.001,
              0.005,
              0.01,
              0.05,
              0.1,
              0.5,
              1,
              5,
              10,
              30,
              60,
              120,
              300
            ]
          }
        })
      end

      gauge(:"aesir.node.heartbeat", fn -> System.system_time(:second) end, %{unit: :s})
      gauge(:"aesir.beam.memory", fn -> :erlang.memory(:total) end, %{unit: :By})
      gauge(:"aesir.beam.processes", fn -> :erlang.system_info(:process_count) end)
      gauge(:"aesir.beam.run_queue", fn -> :erlang.statistics(:run_queue) end)

      :telemetry.attach_many(
        __MODULE__,
        [@entry, @network, @query, @zone],
        &__MODULE__.handle_event/4,
        meter
      )
    end

    :ok
  end

  @doc """
  Observes the local sessions, including those still loading the map, and apart
  from them the relays of players that moved to another node. `census` counts
  both, or answers `nil` while there is nothing to count.
  """
  @spec observe_sessions((-> %{sessions: non_neg_integer(), relays: non_neg_integer()} | nil)) ::
          :ok
  def observe_sessions(census) do
    if enabled?() do
      gauge(:"aesir.player.sessions", fn -> census.()[:sessions] end)
      gauge(:"aesir.player.relays", fn -> census.()[:relays] end)
    end

    :ok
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

  def handle_event(@network, %{bytes: bytes}, attrs, meter) do
    :otel_counter.add(%{}, meter, :"aesir.network.messages", 1, attrs)
    :otel_counter.add(%{}, meter, :"aesir.network.payload_bytes", bytes, attrs)
  end

  def handle_event(@network, %{connections: count}, attrs, meter) do
    :otel_counter.add(%{}, meter, :"aesir.network.connections", count, attrs)
  end

  def handle_event(@network, %{errors: count}, attrs, meter) do
    :otel_counter.add(%{}, meter, :"aesir.network.errors", count, attrs)
  end

  def handle_event(@query, measurements, _metadata, meter) do
    for {key, name} <- @timings, value = measurements[key], is_integer(value) do
      :otel_histogram.record(%{}, meter, name, value / @seconds, %{})
    end
  end

  def handle_event(@zone, %{name: name, value: value}, attrs, meter) when name in @histograms do
    :otel_histogram.record(%{}, meter, name, value, attrs)
  end

  def handle_event(@zone, %{name: name, value: value}, attrs, meter) when name in @counters do
    :otel_counter.add(%{}, meter, name, value, attrs)
  end

  @doc "Emits a bounded zone measurement. Durations are in seconds."
  @spec record(atom(), number(), map()) :: :ok
  def record(name, value, attrs \\ %{}) when name in @histograms or name in @counters do
    :telemetry.execute(@zone, %{name: name, value: value}, attrs)
  end

  @doc "Records elapsed time since a native monotonic timestamp."
  @spec elapsed(atom(), integer(), map()) :: :ok
  def elapsed(name, start, attrs \\ %{}) do
    record(name, (System.monotonic_time() - start) / @seconds, attrs)
  end

  @doc "Measures only time past a monotonic millisecond deadline."
  @spec timer(String.t(), integer()) :: :ok
  def timer(kind, due) do
    late = max(System.monotonic_time(:millisecond) - due, 0)
    record(:"aesir.timer.lateness", late / 1000, %{kind: kind})
  end

  @doc "Times a mob AI pass, recording lateness only for scheduled work."
  @spec mob_ai(String.t(), integer() | nil, (-> result)) :: result when result: var
  def mob_ai(kind, due \\ nil, run) do
    if enabled?() do
      if due, do: timer(kind, due)
      start = System.monotonic_time()
      result = run.()
      elapsed(:"aesir.mob.ai.duration", start, %{kind: kind})
      result
    else
      run.()
    end
  end

  @doc "Whether this VM has an export reader."
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:opentelemetry_experimental, :readers, []) != []

  @typep observation :: number() | [{number(), map()}] | nil

  @doc "Samples a local value or several labeled values together, skipping missing observations."
  @spec gauge(atom(), (-> observation()), map()) :: term()
  def gauge(name, measure, opts \\ %{}) do
    :otel_meter.create_observable_gauge(
      :opentelemetry_experimental.get_meter(),
      name,
      &__MODULE__.observe/1,
      measure,
      opts
    )
  end

  @doc false
  @spec observe((-> observation())) :: [{number(), map()}]
  def observe(measure) do
    case measure.() do
      nil -> []
      values when is_list(values) -> values
      value -> [{value, %{}}]
    end
  end
end
