import Config

default_cert = if config_env() == :prod, do: "/etc/aesir/fullchain.pem"
default_key = if config_env() == :prod, do: "/etc/aesir/privkey.pem"

cert = System.get_env("AESIR_QUIC_CERT_FILE", default_cert)
key = System.get_env("AESIR_QUIC_KEY_FILE", default_key)

if config_env() in [:dev, :test] and is_nil(cert) and is_nil(key) do
  config :commons, :quic_credentials, :development
else
  config :commons, :quic_credentials, {cert, key}
end

# A server listens for browsers only when its own port is set. Path and origins have no default.
for {app, role} <- [account_server: "ACCOUNT", char_server: "CHAR", zone_server: "ZONE"],
    port = System.get_env("#{role}_WEBTRANSPORT_PORT") do
  {:ok, ip} =
    "AESIR_WEBTRANSPORT_BIND_IP"
    |> System.get_env("127.0.0.1")
    |> String.to_charlist()
    |> :inet.parse_strict_address()

  config app, :webtransport,
    port: String.to_integer(port),
    ip: ip,
    path: System.fetch_env!("AESIR_WEBTRANSPORT_PATH"),
    origins:
      "AESIR_WEBTRANSPORT_ORIGINS"
      |> System.fetch_env!()
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
end

case System.get_env("AESIR_DB_MODE") do
  nil ->
    :ok

  "renewal" ->
    config :commons, game_mode: :renewal

  "pre_renewal" ->
    config :commons, game_mode: :pre_renewal

  value ->
    raise ArgumentError,
          "invalid AESIR_DB_MODE #{inspect(value)}; expected \"renewal\" or \"pre_renewal\""
end

# No reader means no implicit export to the SDK's localhost default.
endpoint = System.get_env("OTEL_EXPORTER_OTLP_ENDPOINT", "")

readers =
  case URI.new(endpoint) do
    {:ok, %URI{scheme: scheme, host: host, port: port, userinfo: nil, query: nil, fragment: nil}}
    when scheme in ["http", "https"] and host not in [nil, ""] and port in 1..65_535 ->
      interval =
        case Integer.parse(System.get_env("OTEL_METRIC_EXPORT_INTERVAL", "15000")) do
          {ms, ""} when ms in 1..4_294_967_295 -> ms
          _ -> 15_000
        end

      [
        %{
          module: :otel_metric_reader,
          config: %{
            export_interval_ms: interval,
            exporter: {:otel_exporter_metrics_otlp, %{}},
            # Prometheus computes rates from cumulative samples.
            default_temporality_mapping: %{
              counter: :temporality_cumulative,
              histogram: :temporality_cumulative
            }
          }
        }
      ]

    _ ->
      if String.trim(endpoint) != "" do
        IO.warn("Invalid OTEL_EXPORTER_OTLP_ENDPOINT; metrics disabled")
      end

      []
  end

role = System.get_env("AESIR_SERVER_ROLE", "combined")

config :opentelemetry,
  processors: [],
  traces_exporter: :none,
  resource_detectors: [:otel_resource_app_env, :otel_resource_env_var],
  resource: %{
    "service.name" => "aesir",
    "service.instance.id" =>
      if(Node.alive?(),
        do: Atom.to_string(node()),
        else: "#{role}@#{:inet.gethostname() |> elem(1)}"
      ),
    "aesir.role" => role,
    "aesir.cluster" => System.get_env("CLUSTER_ID", "default"),
    "aesir.game_mode" => System.get_env("AESIR_DB_MODE", "pre_renewal")
  }

config :opentelemetry_experimental, readers: readers
