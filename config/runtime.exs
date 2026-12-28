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
