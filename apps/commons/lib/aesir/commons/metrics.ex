defmodule Aesir.Commons.Metrics do
  @moduledoc """
  Node-local OpenTelemetry instruments. Aesir emits telemetry events without
  knowing whether export is enabled or where the reader sends measurements.
  """

  @entry [:aesir, :entry]
  @network [:aesir, :network]
  @zone [:aesir, :zone, :measurement]

  @input [family: ~w(movement action skill other)]
  @context ~w(pve pvp woe)
  @damage [context: @context, target: ~w(player mob homunculus)]
  @zeny [
    reason: ~w(npc_shop script admin refine death vending_tax skill),
    direction: ~w(source sink)
  ]
  @scripts ~w(attached detached)
  @counters %{
    "aesir.input.deferred": @input,
    "aesir.map.events": [event: ~w(down retry prepare_failed start_failed)],
    "aesir.npc.script.errors": [kind: @scripts, reason: ~w(halt crash)],
    "aesir.npc.script.timeouts": [kind: ~w(hold dialog_idle awaited_event)],
    "aesir.npc.event_queue": [event: ~w(first_slot last_slot dropped released)],
    "aesir.combat.hits": @damage,
    "aesir.combat.damage": @damage,
    "aesir.mob.defeats": [context: @context, kind: ~w(mvp regular)],
    "aesir.player.kills": [context: @context, target: ~w(player mob)],
    "aesir.player.deaths": [context: @context, cause: ~w(self player mob homunculus other)],
    "aesir.player.revivals": [kind: ~w(resurrection respawn)],
    "aesir.player.experience": [track: ~w(base job), direction: ~w(gain loss)],
    "aesir.player.levels": [track: ~w(base job)],
    "aesir.player.jobs": [],
    "aesir.party.events": [event: ~w(created disbanded joined left kicked leader_changed)],
    "aesir.party.invitations": [
      event: ~w(delivered mismatched cleared declined accepted join_failed)
    ],
    "aesir.guild.events": [event: ~w(created disbanded joined left expelled)],
    "aesir.guild.invitations": [event: ~w(delivered cleared declined accepted join_failed)],
    "aesir.guild.alliances": [event: ~w(requested declined formed broken)],
    "aesir.guild.levels": [],
    "aesir.woe.sieges": [event: ~w(started ended)],
    "aesir.woe.emperium_breaks": [outcome: ~w(captured retained)],
    "aesir.zeny.amount": @zeny,
    "aesir.zeny.operations": @zeny,
    "aesir.trade.outcomes": [outcome: ~w(completed failed cancelled)],
    "aesir.trade.zeny": [],
    "aesir.vending.sales": [],
    "aesir.vending.units": [],
    "aesir.vending.zeny": []
  }
  @durations %{
    "aesir.input.queue": @input,
    "aesir.input.wait": @input,
    "aesir.input.handler": @input,
    "aesir.broadcast.duration": [],
    "aesir.snapshot.initial.duration": [],
    "aesir.snapshot.flush.duration": [],
    "aesir.pathfinding.duration": [
      outcome: ~w(success invalid_start invalid_goal goal_not_walkable no_path)
    ],
    "aesir.mob.ai.duration": [kind: ~w(mob_dispatch mob_lazy mob_hard)],
    "aesir.npc.script.duration": [kind: @scripts],
    "aesir.map.recovery": [],
    "aesir.handoff.duration": [outcome: ~w(confirmed deadline kicked taken_over failed)],
    "aesir.save.duration": [outcome: ~w(success error interrupted)],
    "aesir.save.wait": [],
    "aesir.timer.lateness": [kind: ~w(movement combat mob_dispatch mob_lazy)]
  }
  @transport ~w(quic webtransport)
  @shared_labels %{
    "aesir.entry.outcomes": [
      stage: ~w(login character_select zone_auth world_entry),
      outcome: ~w(success rejected error)
    ],
    "aesir.network.messages": [transport: @transport, direction: ~w(in out)],
    "aesir.network.connections": [
      transport: @transport,
      event: ~w(started stopped),
      reason: ~w(
                handler_error protocol_error closed transport_error connection_down
                session_down redirect_timeout kicked other
              )
    ],
    "aesir.network.errors": [
      transport: @transport,
      reason: ~w(
                unsupported_datagram empty_datagram frame_too_large invalid_frame unknown_channel
                empty_envelope invalid_envelope stream_open client_id_open datagram_send stream_send
                client_id_send send_queue_full
              )
    ],
    "aesir.woe.participants": [kind: ~w(accounts guilds)]
  }
  @labels @shared_labels |> Map.merge(@counters) |> Map.merge(@durations)
  @counts [
    :"aesir.broadcast.recipients",
    :"aesir.visibility.entities",
    :"aesir.snapshot.flush.chunks"
  ]
  @histograms @counts ++ Map.keys(@durations) ++ [:"aesir.snapshot.initial.bytes"]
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

      for name <- Map.keys(@counters), do: :otel_meter.create_counter(meter, name, %{})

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

      for name <- Keyword.values(@timings) ++ Map.keys(@durations) do
        :otel_meter.create_histogram(meter, name, %{
          unit: :s,
          advisory_params: %{explicit_bucket_boundaries: duration_bounds(name)}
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

  defp duration_bounds(name) when name in [:"aesir.npc.script.duration", :"aesir.map.recovery"],
    do: [0.001, 0.01, 0.1, 0.5, 1, 5, 10, 30, 120, 300]

  defp duration_bounds(name)
       when name in [
              :"aesir.handoff.duration",
              :"aesir.save.duration",
              :"aesir.save.wait",
              :"aesir.snapshot.initial.duration",
              :"aesir.db.queue.duration",
              :"aesir.db.query.duration"
            ],
       do: [0.0005, 0.001, 0.005, 0.01, 0.05, 0.1, 0.5, 1, 5, 30]

  defp duration_bounds(_name),
    do: [0.0001, 0.0005, 0.001, 0.005, 0.01, 0.05, 0.1, 0.5, 1, 5]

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
  def handle_event(@entry, %{count: count}, attrs, meter) do
    add(meter, :"aesir.entry.outcomes", count, attrs)
  end

  def handle_event(@network, %{bytes: bytes}, attrs, meter) do
    attrs = labels(:"aesir.network.messages", attrs)
    :otel_counter.add(%{}, meter, :"aesir.network.messages", 1, attrs)
    :otel_counter.add(%{}, meter, :"aesir.network.payload_bytes", bytes, attrs)
  end

  def handle_event(@network, %{connections: count}, attrs, meter) do
    add(meter, :"aesir.network.connections", count, attrs)
  end

  def handle_event(@network, %{errors: count}, attrs, meter) do
    add(meter, :"aesir.network.errors", count, attrs)
  end

  def handle_event(@query, measurements, _metadata, meter) do
    for {key, name} <- @timings, value = measurements[key], is_integer(value) do
      :otel_histogram.record(%{}, meter, name, value / @seconds, %{})
    end
  end

  def handle_event(@zone, %{name: name, value: value}, attrs, meter) when name in @histograms do
    :otel_histogram.record(%{}, meter, name, value, labels(name, attrs))
  end

  def handle_event(@zone, %{name: name, value: value}, attrs, meter)
      when is_map_key(@counters, name) do
    add(meter, name, value, attrs)
  end

  defp add(meter, name, value, attrs) do
    :otel_counter.add(%{}, meter, name, value, labels(name, attrs))
  end

  # Bound the series before the SDK allocates cumulative state for each attribute set.
  defp labels(name, attrs) do
    for {key, allowed} <- Map.get(@labels, name, []), is_map_key(attrs, key), into: %{} do
      value = Map.fetch!(attrs, key)
      value = if is_atom(value), do: Atom.to_string(value), else: value
      {key, if(value in allowed, do: value, else: "other")}
    end
  end

  @doc "Emits a bounded zone measurement. Durations are in seconds."
  @spec record(atom(), number(), map()) :: :ok
  def record(name, value, attrs \\ %{}) when name in @histograms or is_map_key(@counters, name) do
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
      {name, measure},
      opts
    )
  end

  @doc false
  @spec observe({atom(), (-> observation())}) :: [{number(), map()}]
  def observe({name, measure}) do
    case measure.() do
      nil ->
        []

      values when is_list(values) ->
        for {value, attrs} <- values, do: {value, labels(name, attrs)}

      value ->
        [{value, %{}}]
    end
  end
end
